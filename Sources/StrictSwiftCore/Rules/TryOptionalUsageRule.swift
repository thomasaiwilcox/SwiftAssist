import Foundation
import SwiftSyntax
import SwiftParser

/// Detects unused or immediately discarded `try?` results
public final class TryOptionalUsageRule: Rule {
    public static let version = "1.0.0"
    public var id: String { "try-optional-usage" }
    public var name: String { "Try Optional Usage" }
    public var description: String { "Warns when try? results are unused or immediately discarded, suggesting proper error handling" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = TryOptionalAnalyzer(sourceFile: sourceFile)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes try? usage patterns
private class TryOptionalAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if this is try? (optional try)
        guard node.questionOrExclamationMark?.text == "?" else {
            return .visitChildren
        }
        
        // Check if the result is used
        if isResultDiscarded(node) {
            let location = sourceFile.location(of: node)
            let violation = ViolationBuilder(
                ruleId: "try-optional-usage",
                category: .safety,
                location: location
            )
            .message("Result of try? is unused or immediately discarded; use do/catch or propagate error with throws")
            .suggestFix("Replace with do/catch block or use try with throws function signature")
            .severity(.warning)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    /// Check if the try? result is discarded
    private func isResultDiscarded(_ tryExpr: TryExprSyntax) -> Bool {
        // Walk up the syntax tree to find the parent context
        guard let parent = tryExpr.parent else { return false }
        
        // Check if it's a standalone expression statement (result not assigned)
        if parent.is(CodeBlockItemSyntax.self) {
            return true
        }
        
        // Check if it's discarded with _ =
        if let variableDecl = parent.as(InitializerClauseSyntax.self)?.parent?.parent?.as(VariableDeclSyntax.self) {
            if let pattern = variableDecl.bindings.first?.pattern.as(IdentifierPatternSyntax.self) {
                return pattern.identifier.text == "_"
            }
        }
        
        return false
    }
}
