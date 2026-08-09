import Foundation

/// Reports compiler-proven mutation of captured local state in concurrently
/// executing code. RuleEngine serves this rule exclusively from validated
/// compiler evidence; direct invocation deliberately abstains because syntax
/// cannot prove closure sendability or concurrent execution.
public final class DataRaceRule: Rule {
    public static let version = "2.0.0"

    public let id = "data-race"
    public let name = "Data Race"
    public let description =
        "Reports compiler-diagnosed mutation of captured local state in concurrently executing code"
    public let category: RuleCategory = .concurrency
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = true

    public init() {}

    public func analyze(
        _: SourceFile,
        in _: AnalysisContext
    ) async -> [Violation] {
        []
    }
}
