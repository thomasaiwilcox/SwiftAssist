import Foundation

/// Detects project-wide repeated and behaviorally similar implementation regions.
public final class CodeDuplicationRule: Rule {
    public let id = "code-duplication"
    public let name = "Code Duplication"
    public let description = "Finds repeated implementation regions that may benefit from a shared abstraction"
    public let category: RuleCategory = .duplication
    public let defaultSeverity: DiagnosticSeverity = .warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        guard sourceFile.url == context.canonicalSourceFile?.url else { return [] }
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard configuration.enabled else { return [] }
        let analyzer = DuplicationAnalyzer(
            settings: DuplicationAnalyzer.Settings(configuration),
            context: context
        )
        return await analyzer.analyze(files: context.allSourceFiles, context: context)
    }
}
