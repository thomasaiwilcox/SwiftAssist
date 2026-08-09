import Foundation

/// Reports violations of Swift's exclusive-access law from validated compiler
/// evidence. RuleEngine serves this rule exclusively from that evidence;
/// direct invocation deliberately abstains because syntax cannot prove access
/// overlap, storage identity, or dynamic access duration.
public final class ExclusiveAccessRule: Rule {
    public static let version = "2.0.0"

    public let id = "exclusive-access"
    public let name = "Exclusive Access"
    public let description =
        "Reports compiler-diagnosed overlapping accesses that violate Swift's exclusivity law"
    public let category: RuleCategory = .memory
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
