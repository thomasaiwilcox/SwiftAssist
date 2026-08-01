import Foundation

/// SARIF 2.1.0 formatted reporter for GitHub Code Scanning and other SARIF-compatible tools
/// See: https://docs.oasis-open.org/sarif/sarif/v2.1.0/sarif-v2.1.0.html
public struct SARIFReporter: Reporter {
    private let pretty: Bool
    private let includeRules: Bool
    
    public init(pretty: Bool = true, includeRules: Bool = true) {
        self.pretty = pretty
        self.includeRules = includeRules
    }
    
    public func generateReport(_ violations: [Violation]) throws -> String {
        return try generateReport(violations, metadata: nil, analysisWarnings: [])
    }
    
    public func generateReport(_ violations: [Violation], metadata: AnalysisMetadata?) throws -> String {
        return try generateReport(violations, metadata: metadata, analysisWarnings: [])
    }
    
    public func generateReport(_ violations: [Violation], metadata: AnalysisMetadata?, analysisWarnings: [String]) throws -> String {
        let violations = ReportingOrder.findings(violations)
        let rules = makeRules(for: violations)
        let results = violations.map { makeResult(for: $0, rules: rules) }
        let run = makeRun(
            rules: rules,
            results: results,
            metadata: metadata,
            analysisWarnings: analysisWarnings
        )
        return try encode(SARIFLog(
            schema: "https://raw.githubusercontent.com/oasis-tcs/sarif-spec/master/Schemata/sarif-schema-2.1.0.json",
            version: "2.1.0",
            runs: [run]
        ))
    }

    private func makeRules(for violations: [Violation]) -> [SARIFRule]? {
        guard includeRules else { return nil }
        return Set(violations.map(\.ruleId)).sorted().map { ruleId in
            let category = violations.first(where: { $0.ruleId == ruleId })?.category ?? .safety
            return SARIFRule(
                id: ruleId,
                name: ruleId.replacingOccurrences(of: "_", with: " ").capitalized,
                shortDescription: SARIFMessage(text: "StrictSwift rule: \(ruleId)"),
                fullDescription: nil,
                helpUri: "https://github.com/thomasaiwilcox/StrictSwift#\(ruleId)",
                properties: SARIFRuleProperties(
                    category: category.rawValue,
                    tags: [category.rawValue, "swift"]
                )
            )
        }
    }

    private func makeResult(for violation: Violation, rules: [SARIFRule]?) -> SARIFResult {
        SARIFResult(
            ruleId: violation.ruleId,
            ruleIndex: rules?.firstIndex(where: { $0.id == violation.ruleId }),
            level: sarifLevel(from: violation),
            message: SARIFMessage(text: violation.message),
            locations: [sarifLocation(from: violation.location)],
            relatedLocations: relatedLocations(for: violation),
            fixes: fixes(for: violation),
            fingerprints: ["stableId": violation.stableId],
            properties: SARIFResultProperties(
                additionalContext: violation.context,
                evidence: violation.evidence.rawValue,
                provenance: violation.provenance.rawValue,
                gateable: violation.gateable,
                matchedConstruct: violation.matchedConstruct,
                supportingContext: violation.supportingContext,
                sourceRole: (violation.sourceRole ?? .production).rawValue,
                targetName: violation.targetName
            )
        )
    }

    private func relatedLocations(for violation: Violation) -> [SARIFRelatedLocation]? {
        guard !violation.relatedLocations.isEmpty else { return nil }
        return violation.relatedLocations.enumerated().map { index, location in
            SARIFRelatedLocation(
                id: index,
                physicalLocation: sarifPhysicalLocation(from: location),
                message: nil
            )
        }
    }

    private func fixes(for violation: Violation) -> [SARIFFix]? {
        let automaticFixes = violation.structuredFixes.filter(AutomaticFixPolicy.canApply)
        guard !automaticFixes.isEmpty else { return nil }
        return automaticFixes.map { fix in
            SARIFFix(
                description: SARIFMessage(text: fix.title),
                artifactChanges: fix.edits.map { edit in
                    SARIFArtifactChange(
                        artifactLocation: SARIFArtifactLocation(
                            uri: edit.range.file,
                            uriBaseId: "%SRCROOT%"
                        ),
                        replacements: [
                            SARIFReplacement(
                                deletedRegion: SARIFRegion(
                                    startLine: edit.range.startLine,
                                    startColumn: edit.range.startColumn,
                                    endLine: edit.range.endLine,
                                    endColumn: edit.range.endColumn
                                ),
                                insertedContent: SARIFArtifactContent(text: edit.newText)
                            )
                        ]
                    )
                }
            )
        }
    }

    private func makeRun(
        rules: [SARIFRule]?,
        results: [SARIFResult],
        metadata: AnalysisMetadata?,
        analysisWarnings: [String]
    ) -> SARIFRun {
        let properties = SARIFInvocationProperties(
            strictSwiftSchemaVersion: 2,
            analysisMode: metadata?.semanticMode.rawValue,
            modeSource: metadata?.modeSource,
            capabilities: metadata?.capabilities.map(\.rawValue).sorted() ?? [],
            skippedRules: ReportingOrder.skippedRules(metadata?.skippedRules ?? [])
            ,
            analysisScope: metadata?.analysisScope.rawValue ?? AnalysisScope.production.rawValue,
            sourceCounts: Dictionary(uniqueKeysWithValues: (metadata?.sourceCounts ?? [:]).map {
                ($0.key.rawValue, $0.value)
            })
        )
        let allWarnings = Array(Set(
            analysisWarnings + (metadata?.classificationWarnings ?? [])
        )).sorted()
        let notifications = allWarnings.isEmpty ? nil : allWarnings.map {
            SARIFNotification(level: "warning", message: SARIFMessage(text: $0))
        }
        return SARIFRun(
            tool: SARIFTool(
                driver: SARIFToolComponent(
                    name: "SwiftAssist",
                    informationUri: "https://github.com/thomasaiwilcox/SwiftAssist",
                    version: SwiftAssistVersion.current,
                    semanticVersion: SwiftAssistVersion.current,
                    rules: rules
                )
            ),
            results: results,
            invocations: [
                SARIFInvocation(
                    executionSuccessful: true,
                    endTimeUtc: nil,
                    toolExecutionNotifications: notifications,
                    properties: properties
                )
            ]
        )
    }

    private func encode(_ sarif: SARIFLog) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.keyEncodingStrategy = .custom { codingPath in
            let key = codingPath.last?.stringValue ?? ""
            return SARIFCodingKey(key == "schema" ? "$schema" : key)
        }
        if pretty {
            encoder.outputFormatting.insert(.prettyPrinted)
        }
        let data = try encoder.encode(sarif)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
    
    // MARK: - Helpers
    
    private func sarifLevel(from violation: Violation) -> String {
        // SARIF consumers often use result level as their build gate. Preserve
        // configured severity for deterministic findings, but never emit an
        // advisory review lead as a SARIF error.
        if !violation.gateable, violation.severity == .error {
            return "warning"
        }
        switch violation.severity {
        case .error:
            return "error"
        case .warning:
            return "warning"
        case .info, .hint:
            return "note"
        }
    }
    
    private func sarifLocation(from location: Location) -> SARIFLocation {
        SARIFLocation(
            physicalLocation: sarifPhysicalLocation(from: location)
        )
    }
    
    private func sarifPhysicalLocation(from location: Location) -> SARIFPhysicalLocation {
        SARIFPhysicalLocation(
            artifactLocation: SARIFArtifactLocation(
                uri: location.file.path,
                uriBaseId: "%SRCROOT%"
            ),
            region: SARIFRegion(
                startLine: location.line,
                startColumn: location.column,
                endLine: location.line,
                endColumn: location.column
            )
        )
    }
    
    // MARK: - SARIF 2.1.0 Data Structures
    
    private struct SARIFCodingKey: CodingKey {
        var stringValue: String
        var intValue: Int?

        init(_ stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init?(stringValue: String) {
            self.init(stringValue)
        }

        init?(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }
    
    private struct SARIFLog: Codable {
        let schema: String
        let version: String
        let runs: [SARIFRun]
        
        enum CodingKeys: String, CodingKey {
            case schema = "$schema"
            case version
            case runs
        }
    }
    
    private struct SARIFRun: Codable {
        let tool: SARIFTool
        let results: [SARIFResult]
        let invocations: [SARIFInvocation]?
    }
    
    private struct SARIFTool: Codable {
        let driver: SARIFToolComponent
    }
    
    private struct SARIFToolComponent: Codable {
        let name: String
        let informationUri: String?
        let version: String?
        let semanticVersion: String?
        let rules: [SARIFRule]?
    }
    
    private struct SARIFRule: Codable {
        let id: String
        let name: String
        let shortDescription: SARIFMessage?
        let fullDescription: SARIFMessage?
        let helpUri: String?
        let properties: SARIFRuleProperties?
    }
    
    private struct SARIFRuleProperties: Codable {
        let category: String
        let tags: [String]
    }
    
    private struct SARIFResult: Codable {
        let ruleId: String
        let ruleIndex: Int?
        let level: String
        let message: SARIFMessage
        let locations: [SARIFLocation]
        let relatedLocations: [SARIFRelatedLocation]?
        let fixes: [SARIFFix]?
        let fingerprints: [String: String]?
        let properties: SARIFResultProperties?
    }
    
    private struct SARIFResultProperties: Codable {
        let additionalContext: [String: String]
        let evidence: String
        let provenance: String
        let gateable: Bool
        let matchedConstruct: String?
        let supportingContext: [String: String]
        let sourceRole: String
        let targetName: String?
    }
    
    private struct SARIFMessage: Codable {
        let text: String
    }
    
    private struct SARIFLocation: Codable {
        let physicalLocation: SARIFPhysicalLocation
    }
    
    private struct SARIFRelatedLocation: Codable {
        let id: Int
        let physicalLocation: SARIFPhysicalLocation
        let message: SARIFMessage?
    }
    
    private struct SARIFPhysicalLocation: Codable {
        let artifactLocation: SARIFArtifactLocation
        let region: SARIFRegion
    }
    
    private struct SARIFArtifactLocation: Codable {
        let uri: String
        let uriBaseId: String?
    }
    
    private struct SARIFRegion: Codable {
        let startLine: Int
        let startColumn: Int
        let endLine: Int
        let endColumn: Int
    }
    
    private struct SARIFFix: Codable {
        let description: SARIFMessage
        let artifactChanges: [SARIFArtifactChange]
    }
    
    private struct SARIFArtifactChange: Codable {
        let artifactLocation: SARIFArtifactLocation
        let replacements: [SARIFReplacement]
    }
    
    private struct SARIFReplacement: Codable {
        let deletedRegion: SARIFRegion
        let insertedContent: SARIFArtifactContent
    }
    
    private struct SARIFArtifactContent: Codable {
        let text: String
    }
    
    private struct SARIFInvocation: Codable {
        let executionSuccessful: Bool
        let endTimeUtc: String?
        let toolExecutionNotifications: [SARIFNotification]?
        let properties: SARIFInvocationProperties?
    }
    
    private struct SARIFNotification: Codable {
        let level: String
        let message: SARIFMessage
    }
    
    private struct SARIFInvocationProperties: Codable {
        let strictSwiftSchemaVersion: Int
        let analysisMode: String?
        let modeSource: String?
        let capabilities: [String]
        let skippedRules: [SkippedRule]
        let analysisScope: String
        let sourceCounts: [String: Int]
    }
}
