import Foundation

/// Configuration options for agent reporter
public struct AgentReporterOptions: Sendable {
    /// Number of context lines to include around violations (0 = none)
    public let contextLines: Int
    /// Whether to include full structured fixes
    public let includeFixes: Bool
    /// Minimum severity to include
    public let minSeverity: DiagnosticSeverity?
    
    public init(
        contextLines: Int = 0,
        includeFixes: Bool = true,
        minSeverity: DiagnosticSeverity? = nil
    ) {
        self.contextLines = contextLines
        self.includeFixes = includeFixes
        self.minSeverity = minSeverity
    }
    
    public static let `default` = AgentReporterOptions()
}

/// Compact JSON reporter optimized for AI coding agents
///
/// Outputs machine-readable JSON with:
/// - Compact violation format with unique IDs
/// - Full structured fixes with TextEdit ranges
/// - Typed repeated-code decision packets with all related source ranges
/// - Optional source context lines
/// - Fixable count in summary
public struct AgentReporter: Reporter {
    private let options: AgentReporterOptions
    
    public init(options: AgentReporterOptions = .default) {
        self.options = options
    }
    
    public func generateReport(_ violations: [Violation]) throws -> String {
        try generateReport(violations, metadata: nil)
    }

    public func generateReport(_ violations: [Violation], metadata: AnalysisMetadata?) throws -> String {
        // Filter by severity if specified
        var filtered = ReportingOrder.findings(violations)
        if let minSeverity = options.minSeverity {
            filtered = filtered.filter { severityRank($0.severity) >= severityRank(minSeverity) }
        }
        
        // Load file contents for context (if needed)
        var fileContents: [String: [String]] = [:]
        if options.contextLines > 0 {
            for violation in filtered {
                let path = violation.location.file.path
                if fileContents[path] == nil {
                    if let content = try? String(contentsOfFile: path, encoding: .utf8) {
                        fileContents[path] = content.components(separatedBy: .newlines)
                    }
                }
            }
        }
        
        let report = AgentReport(
            schemaVersion: 5,
            format: "agent",
            profile: metadata?.profile.rawValue ?? Profile.standard.rawValue,
            analysisScope: metadata?.analysisScope.rawValue ?? AnalysisScope.production.rawValue,
            sourceCounts: Dictionary(
                uniqueKeysWithValues: (metadata?.sourceCounts ?? [:]).map {
                    ($0.key.rawValue, $0.value)
                }
            ),
            capabilities: metadata?.capabilities.map(\.rawValue).sorted() ?? [],
            skippedRules: ReportingOrder.skippedRules(metadata?.skippedRules ?? []),
            classificationWarnings: metadata?.classificationWarnings ?? [],
            summary: AgentSummary(
                total: filtered.count,
                fixable: filtered.filter { violation in
                    violation.structuredFixes.contains(where: AutomaticFixPolicy.canApply)
                }.count,
                errors: filtered.filter { $0.severity == .error }.count,
                gateableErrors: filtered.filter { $0.gateable && $0.severity == .error }.count,
                advisory: filtered.filter { $0.evidence == .advisory }.count,
                warnings: filtered.filter { $0.severity == .warning }.count,
                info: filtered.filter { $0.severity == .info }.count
            ),
            groups: makeGroups(filtered, metadata: metadata),
            violations: filtered.map { violation in
                agentViolation(from: violation, id: violation.stableId, fileContents: fileContents)
            }
        )
        
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(report)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func makeGroups(
        _ violations: [Violation],
        metadata: AnalysisMetadata?
    ) -> [String: AgentResultGroup] {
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
                AgentResultGroup(
                    sourceCount: metadata?.sourceCounts[role] ?? 0,
                    summary: AgentSummary(
                        total: findings.count,
                        fixable: findings.filter {
                            $0.structuredFixes.contains(where: AutomaticFixPolicy.canApply)
                        }.count,
                        errors: findings.filter { $0.severity == .error }.count,
                        gateableErrors: findings.filter {
                            $0.gateable && $0.severity == .error
                        }.count,
                        advisory: findings.filter { $0.evidence == .advisory }.count,
                        warnings: findings.filter { $0.severity == .warning }.count,
                        info: findings.filter { $0.severity == .info }.count
                    ),
                    findingIds: findings.map(\.stableId)
                )
            )
        })
    }
    
    private func severityRank(_ severity: DiagnosticSeverity) -> Int {
        switch severity {
        case .error: return 4
        case .warning: return 3
        case .info: return 2
        case .hint: return 1
        }
    }
    
    private func agentViolation(
        from violation: Violation,
        id: String,
        fileContents: [String: [String]]
    ) -> AgentViolation {
        // Extract context lines if available
        var context: [String]? = nil
        if options.contextLines > 0,
           let lines = fileContents[violation.location.file.path] {
            let lineIndex = violation.location.line - 1
            let start = max(0, lineIndex - options.contextLines)
            let end = min(lines.count - 1, lineIndex + options.contextLines)
            if start <= end && lineIndex < lines.count {
                context = (start...end).map { lines[$0] }
            }
        }
        
        // Convert structured fixes to agent format
        var fixes: [AgentFix]? = nil
        if options.includeFixes && !violation.structuredFixes.isEmpty {
            fixes = violation.structuredFixes.map { fix in
                AgentFix(
                    title: fix.title,
                    kind: fix.kind.rawValue,
                    safety: fix.safety.rawValue,
                    isPreferred: fix.isPreferred,
                    edits: fix.edits.map { edit in
                        AgentEdit(
                            file: edit.range.file,
                            startLine: edit.range.startLine,
                            startColumn: edit.range.startColumn,
                            endLine: edit.range.endLine,
                            endColumn: edit.range.endColumn,
                            newText: edit.newText
                        )
                    }
                )
            }
        }
        
        return AgentViolation(
            id: id,
            rule: violation.ruleId,
            category: violation.category.rawValue,
            severity: violation.severity.rawValue,
            message: violation.message,
            file: violation.location.file.path,
            line: violation.location.line,
            column: violation.location.column,
            relatedLocations: violation.relatedLocations.map {
                AgentLocation(file: $0.file.path, line: $0.line, column: $0.column)
            },
            context: context,
            fixes: fixes,
            evidence: violation.evidence.rawValue,
            provenance: violation.provenance.rawValue,
            gateable: violation.gateable,
            matchedConstruct: violation.matchedConstruct,
            supportingContext: violation.supportingContext,
            decisionPacket: violation.duplication,
            recompositionPacket: violation.recomposition,
            sourceRole: (violation.sourceRole ?? .production).rawValue,
            targetName: violation.targetName
        )
    }
    
    // MARK: - JSON Structures (Compact)
    
    private struct AgentReport: Codable {
        let schemaVersion: Int
        let format: String
        let profile: String
        let analysisScope: String
        let sourceCounts: [String: Int]
        let capabilities: [String]
        let skippedRules: [SkippedRule]
        let classificationWarnings: [String]
        let summary: AgentSummary
        let groups: [String: AgentResultGroup]
        let violations: [AgentViolation]
    }

    private struct AgentResultGroup: Codable {
        let sourceCount: Int
        let summary: AgentSummary
        let findingIds: [String]
    }
    
    private struct AgentSummary: Codable {
        let total: Int
        let fixable: Int
        let errors: Int
        let gateableErrors: Int
        let advisory: Int
        let warnings: Int
        let info: Int
    }
    
    private struct AgentViolation: Codable {
        let id: String
        let rule: String
        let category: String
        let severity: String
        let message: String
        let file: String
        let line: Int
        let column: Int
        let relatedLocations: [AgentLocation]
        let context: [String]?
        let fixes: [AgentFix]?
        let evidence: String
        let provenance: String
        let gateable: Bool
        let matchedConstruct: String?
        let supportingContext: [String: String]
        let decisionPacket: DuplicationDecisionPacket?
        let recompositionPacket: RecompositionDecisionPacket?
        let sourceRole: String
        let targetName: String?
    }

    private struct AgentLocation: Codable {
        let file: String
        let line: Int
        let column: Int
    }
    
    private struct AgentFix: Codable {
        let title: String
        let kind: String
        let safety: String
        let isPreferred: Bool
        let edits: [AgentEdit]
    }
    
    private struct AgentEdit: Codable {
        let file: String
        let startLine: Int
        let startColumn: Int
        let endLine: Int
        let endColumn: Int
        let newText: String
    }
}

// MARK: - Agent Fix Reporter

/// Reporter for fix command results in agent mode
public struct AgentFixReporter: Sendable {
    
    public init() {}
    
    /// Generate agent-friendly JSON output for fix results
    public func generateReport(_ results: [FixApplicationResult]) throws -> String {
        let applied = results.filter { $0.hasChanges }.map { result in
            AgentFixResult(
                file: result.file.path,
                fixes: result.appliedFixes.map { fix in
                    AgentAppliedFix(
                        rule: fix.ruleId,
                        title: fix.title,
                        kind: fix.kind.rawValue,
                        safety: fix.safety.rawValue
                    )
                },
                diff: result.generateDiff()
            )
        }
        
        let skipped = results.flatMap { result in
            result.skippedFixes.map { (fix, reason) in
                AgentSkippedFix(
                    file: result.file.path,
                    rule: fix.ruleId,
                    title: fix.title,
                    reason: reason
                )
            }
        }
        
        let report = AgentFixReport(
            schemaVersion: 2,
            format: "agent-fix",
            summary: AgentFixSummary(
                applied: results.reduce(0) { $0 + $1.appliedCount },
                skipped: results.reduce(0) { $0 + $1.skippedCount },
                filesModified: results.filter { $0.hasChanges }.count,
                filesTotal: results.count
            ),
            applied: applied,
            skipped: skipped.isEmpty ? nil : skipped
        )
        
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(report)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
    
    // MARK: - JSON Structures
    
    private struct AgentFixReport: Codable {
        let schemaVersion: Int
        let format: String
        let summary: AgentFixSummary
        let applied: [AgentFixResult]
        let skipped: [AgentSkippedFix]?
    }
    
    private struct AgentFixSummary: Codable {
        let applied: Int
        let skipped: Int
        let filesModified: Int
        let filesTotal: Int
    }
    
    private struct AgentFixResult: Codable {
        let file: String
        let fixes: [AgentAppliedFix]
        let diff: String
    }
    
    private struct AgentAppliedFix: Codable {
        let rule: String
        let title: String
        let kind: String
        let safety: String
    }
    
    private struct AgentSkippedFix: Codable {
        let file: String
        let rule: String
        let title: String
        let reason: String
    }
}
