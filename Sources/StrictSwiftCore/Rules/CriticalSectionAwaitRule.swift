import Foundation

/// Reports compiler-proven suspension while a known critical section is held.
/// `RuleEngine` serves this rule exclusively from validated compiler evidence;
/// direct rule invocation deliberately abstains instead of guessing from names.
public final class CriticalSectionAwaitRule: Rule {
    public let id = "critical-section-await"
    public let name = "Critical Section Await"
    public let description = "Reports await expressions proven to execute while a resolved lock is held"
    public let category: RuleCategory = .concurrency
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = true

    public init() {}

    public func analyze(
        _ sourceFile: SourceFile,
        in context: AnalysisContext
    ) async -> [Violation] {
        []
    }
}
