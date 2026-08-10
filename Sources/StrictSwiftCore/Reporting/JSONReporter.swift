import Foundation

/// JSON formatted reporter for CI/automation
public struct JSONReporter: Reporter {
    private let pretty: Bool

    public init(pretty: Bool = false) {
        self.pretty = pretty
    }

    public func generateReport(_ violations: [Violation]) throws -> String {
        return try generateReport(violations, metadata: nil, analysisWarnings: [])
    }
    
    public func generateReport(_ violations: [Violation], metadata: AnalysisMetadata?) throws -> String {
        return try generateReport(violations, metadata: metadata, analysisWarnings: [])
    }
    
    public func generateReport(_ violations: [Violation], metadata: AnalysisMetadata?, analysisWarnings: [String]) throws -> String {
        let violations = ReportingOrder.findings(violations)
        let report = JSONReport(
            schemaVersion: 3,
            format: "strictswift-json",
            profile: metadata?.profile.rawValue ?? Profile.standard.rawValue,
            analysisScope: metadata?.analysisScope.rawValue ?? AnalysisScope.production.rawValue,
            sourceCounts: sourceCounts(from: metadata),
            analysisMode: metadata.map { JSONAnalysisMode(from: $0) },
            capabilities: metadata?.capabilities.map(\.rawValue).sorted() ?? [],
            skippedRules: ReportingOrder.skippedRules(metadata?.skippedRules ?? []),
            classificationWarnings: metadata?.classificationWarnings.sorted() ?? [],
            analysisWarnings: {
                let warnings = analysisWarnings + (metadata?.classificationWarnings ?? [])
                return warnings.isEmpty ? nil : Array(Set(warnings)).sorted()
            }(),
            summary: Summary(
                total: violations.count,
                errors: violations.filter { $0.severity == .error }.count,
                gateableErrors: violations.filter { $0.gateable && $0.severity == .error }.count,
                advisory: violations.filter { $0.evidence == .advisory }.count,
                warnings: violations.filter { $0.severity == .warning }.count,
                info: violations.filter { $0.severity == .info }.count,
                hints: violations.filter { $0.severity == .hint }.count
            ),
            groups: makeGroups(violations: violations, metadata: metadata),
            violations: violations.map { jsonViolation(from: $0) }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if pretty {
            encoder.outputFormatting.insert(.prettyPrinted)
        }
        let data = try encoder.encode(report)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func jsonViolation(from violation: Violation) -> JSONViolation {
        return JSONViolation(
            id: violation.stableId,
            ruleId: violation.ruleId,
            category: violation.category.rawValue,
            severity: violation.severity.rawValue,
            message: violation.message,
            location: JSONLocation(
                file: violation.location.file.path,
                line: violation.location.line,
                column: violation.location.column
            ),
            relatedLocations: violation.relatedLocations.map { location in
                JSONLocation(
                    file: location.file.path,
                    line: location.line,
                    column: location.column
                )
            },
            suggestedFixes: violation.suggestedFixes,
            context: violation.context,
            evidence: violation.evidence.rawValue,
            provenance: violation.provenance.rawValue,
            gateable: violation.gateable,
            matchedConstruct: violation.matchedConstruct,
            supportingContext: violation.supportingContext,
            sourceRole: (violation.sourceRole ?? .production).rawValue,
            targetName: violation.targetName
        )
    }

    private func makeGroups(
        violations: [Violation],
        metadata: AnalysisMetadata?
    ) -> [String: ResultGroup] {
        let roles: [SourceRole]
        switch metadata?.analysisScope ?? .production {
        case .production: roles = [.production]
        case .tests: roles = [.test]
        case .all: roles = [.production, .test]
        }
        return Dictionary(uniqueKeysWithValues: roles.map { role in
            let findings = violations.filter { ($0.sourceRole ?? .production) == role }
            return (
                role == .test ? "tests" : "production",
                ResultGroup(
                    sourceCount: metadata?.sourceCounts[role] ?? 0,
                    summary: Summary(
                        total: findings.count,
                        errors: findings.filter { $0.severity == .error }.count,
                        gateableErrors: findings.filter { $0.gateable && $0.severity == .error }.count,
                        advisory: findings.filter { $0.evidence == .advisory }.count,
                        warnings: findings.filter { $0.severity == .warning }.count,
                        info: findings.filter { $0.severity == .info }.count,
                        hints: findings.filter { $0.severity == .hint }.count
                    ),
                    findingIds: findings.map(\.stableId)
                )
            )
        })
    }

    private func sourceCounts(from metadata: AnalysisMetadata?) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: (metadata?.sourceCounts ?? [:]).map {
            ($0.key.rawValue, $0.value)
        })
    }

    // MARK: - JSON Structures

    private struct JSONReport: Codable {
        let schemaVersion: Int
        let format: String
        let profile: String
        let analysisScope: String
        let sourceCounts: [String: Int]
        let analysisMode: JSONAnalysisMode?
        let capabilities: [String]
        let skippedRules: [SkippedRule]
        let classificationWarnings: [String]
        let analysisWarnings: [String]?
        let summary: Summary
        let groups: [String: ResultGroup]
        let violations: [JSONViolation]
    }

    private struct ResultGroup: Codable {
        let sourceCount: Int
        let summary: Summary
        let findingIds: [String]
    }
    
    private struct JSONAnalysisMode: Codable {
        let mode: String
        let source: String
        let degradedFrom: String?
        let degradationReason: String?
        
        init(from metadata: AnalysisMetadata) {
            self.mode = metadata.semanticMode.rawValue
            self.source = metadata.modeSource
            self.degradedFrom = metadata.degradedFrom?.rawValue
            self.degradationReason = metadata.degradationReason
        }
    }

    private struct Summary: Codable {
        let total: Int
        let errors: Int
        let gateableErrors: Int
        let advisory: Int
        let warnings: Int
        let info: Int
        let hints: Int
    }

    private struct JSONViolation: Codable {
        let id: String
        let ruleId: String
        let category: String
        let severity: String
        let message: String
        let location: JSONLocation
        let relatedLocations: [JSONLocation]
        let suggestedFixes: [String]
        let context: [String: String]
        let evidence: String
        let provenance: String
        let gateable: Bool
        let matchedConstruct: String?
        let supportingContext: [String: String]
        let sourceRole: String
        let targetName: String?
    }

    private struct JSONLocation: Codable {
        let file: String
        let line: Int
        let column: Int
    }
}
