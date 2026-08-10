import Foundation

/// Metadata about the analysis run
public struct AnalysisMetadata: Sendable {
    /// The analysis policy profile used for this run.
    public let profile: Profile
    public let semanticStatus: SemanticExecutionStatus
    public let semanticStatuses: [SourceRole: SemanticExecutionStatus]

    /// The semantic analysis mode that was used
    public let semanticMode: SemanticMode

    /// Where the mode was configured from
    public let modeSource: String

    /// Whether the mode was degraded from a higher request
    public let degradedFrom: SemanticMode?

    /// Reason for degradation if any
    public let degradationReason: String?
    public let capabilities: Set<AnalysisCapability>
    public let skippedRules: [SkippedRule]
    public let analysisScope: AnalysisScope
    public let sourceCounts: [SourceRole: Int]
    public let classificationWarnings: [String]

    public init(
        profile: Profile = .standard,
        semanticMode: SemanticMode,
        modeSource: String,
        degradedFrom: SemanticMode? = nil,
        degradationReason: String? = nil,
        capabilities: Set<AnalysisCapability> = [.syntax, .projectGraph],
        skippedRules: [SkippedRule] = [],
        analysisScope: AnalysisScope = .production,
        sourceCounts: [SourceRole: Int] = [:],
        classificationWarnings: [String] = [],
        semanticStatuses: [SourceRole: SemanticExecutionStatus] = [:]
    ) {
        self.profile = profile
        self.semanticStatus = SemanticExecutionStatus(
            requestedMode: degradedFrom ?? semanticMode,
            effectiveMode: semanticMode,
            configurationSource: modeSource,
            degradationReason: degradationReason
        )
        self.semanticStatuses = semanticStatuses
        self.semanticMode = semanticMode
        self.modeSource = modeSource
        self.degradedFrom = degradedFrom
        self.degradationReason = degradationReason
        self.capabilities = capabilities
        self.skippedRules = skippedRules
        self.analysisScope = analysisScope
        self.sourceCounts = sourceCounts
        self.classificationWarnings = classificationWarnings
    }

    /// Create metadata from the runtime result rather than echoing static
    /// configuration.
    public init(
        profile: Profile = .standard,
        semanticStatus: SemanticExecutionStatus,
        semanticStatuses: [SourceRole: SemanticExecutionStatus] = [:],
        capabilities: Set<AnalysisCapability> = [.syntax, .projectGraph],
        skippedRules: [SkippedRule] = [],
        analysisScope: AnalysisScope = .production,
        sourceCounts: [SourceRole: Int] = [:],
        classificationWarnings: [String] = []
    ) {
        self.profile = profile
        self.semanticStatus = semanticStatus
        self.semanticStatuses = semanticStatuses
        self.semanticMode = semanticStatus.effectiveMode
        self.modeSource = semanticStatus.configurationSource
        self.degradedFrom = semanticStatus.degradedFrom
        self.degradationReason = semanticStatus.degradationReason
        self.capabilities = capabilities
        self.skippedRules = skippedRules
        self.analysisScope = analysisScope
        self.sourceCounts = sourceCounts
        self.classificationWarnings = classificationWarnings
    }

    /// Create from SemanticModeResolver.ResolvedConfiguration
    public init(from resolved: SemanticModeResolver.ResolvedConfiguration) {
        self.profile = .standard
        self.semanticStatus = SemanticExecutionStatus(
            requestedMode: resolved.requestedMode,
            effectiveMode: resolved.effectiveMode,
            configurationSource: resolved.modeSource.rawValue,
            degradationReason: resolved.degradation?.reason
        )
        self.semanticStatuses = [:]
        self.semanticMode = resolved.effectiveMode
        self.modeSource = resolved.modeSource.rawValue
        self.degradedFrom = resolved.degradation?.requestedMode
        self.degradationReason = resolved.degradation?.reason
        self.capabilities = resolved.effectiveMode == .full
            ? [.syntax, .semantic, .index, .projectGraph]
            : (resolved.hasSemantic ? [.syntax, .semantic, .projectGraph] : [.syntax, .projectGraph])
        self.skippedRules = []
        self.analysisScope = .production
        self.sourceCounts = [:]
        self.classificationWarnings = []
    }

    /// Default metadata when semantic analysis is not configured
    public static let `default` = AnalysisMetadata(
        semanticMode: .off,
        modeSource: "Default"
    )
}

/// Protocol for formatting and outputting analysis results
public protocol Reporter: Sendable {
    /// Generate report for violations
    func generateReport(_ violations: [Violation]) throws -> String

    /// Generate report for violations with analysis metadata
    func generateReport(_ violations: [Violation], metadata: AnalysisMetadata?) throws -> String
}

/// Default implementation for backward compatibility
extension Reporter {
    public func generateReport(_ violations: [Violation], metadata: AnalysisMetadata?) throws -> String {
        // Default: ignore metadata, just call the basic method
        return try generateReport(violations)
    }
}

/// Canonical ordering at the serialization boundary. Reporters remain stable
/// even when called directly with findings produced by concurrent clients.
enum ReportingOrder {
    static func findings(_ findings: [Violation]) -> [Violation] {
        findings.sorted { lhs, rhs in
            let left = (
                lhs.location.file.path, lhs.location.line, lhs.location.column,
                lhs.ruleId, lhs.message, lhs.stableId
            )
            let right = (
                rhs.location.file.path, rhs.location.line, rhs.location.column,
                rhs.ruleId, rhs.message, rhs.stableId
            )
            return left < right
        }
    }

    static func skippedRules(_ rules: [SkippedRule]) -> [SkippedRule] {
        rules.sorted { lhs, rhs in
            if lhs.ruleId != rhs.ruleId { return lhs.ruleId < rhs.ruleId }
            return lhs.reason < rhs.reason
        }
    }
}
