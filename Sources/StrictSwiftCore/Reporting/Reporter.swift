import Foundation

/// Metadata about the analysis run
public struct AnalysisMetadata: Sendable {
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
        semanticStatus: SemanticExecutionStatus,
        semanticStatuses: [SourceRole: SemanticExecutionStatus] = [:],
        capabilities: Set<AnalysisCapability> = [.syntax, .projectGraph],
        skippedRules: [SkippedRule] = [],
        analysisScope: AnalysisScope = .production,
        sourceCounts: [SourceRole: Int] = [:],
        classificationWarnings: [String] = []
    ) {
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
            if left.0 != right.0 { return left.0 < right.0 }
            if left.1 != right.1 { return left.1 < right.1 }
            if left.2 != right.2 { return left.2 < right.2 }
            if left.3 != right.3 { return left.3 < right.3 }
            if left.4 != right.4 { return left.4 < right.4 }
            return left.5 < right.5
        }
    }

    static func skippedRules(_ rules: [SkippedRule]) -> [SkippedRule] {
        rules.sorted { lhs, rhs in
            if lhs.ruleId != rhs.ruleId { return lhs.ruleId < rhs.ruleId }
            return lhs.reason < rhs.reason
        }
    }
}
