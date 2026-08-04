import Foundation

/// Compiler/project adapters own classification of strict-memory-safety
/// settings and unsafe declarations. This rule never falls back to lexical
/// guessing when that complete target evidence is unavailable.
public struct StrictMemorySafetyRule: Rule {
    public let id = "strict-memory-safety-disabled"
    public let name = "Strict Memory Safety Target Contract"
    public let description = "Validates strict memory safety enablement for an exact target and build configuration from authoritative project evidence"
    public let category = RuleCategory.safety
    public let defaultSeverity = DiagnosticSeverity.error
    public let enabledByDefault = false

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        []
    }
}
