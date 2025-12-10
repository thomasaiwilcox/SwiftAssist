import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that discourages Task.detached usage unless explicitly documented
public final class TaskDetachedRule: Rule, @unchecked Sendable {
    public var id: String { "task-detached" }
    public var name: String { "Task Detached" }
    public var description: String { "Discourages Task.detached unless explicitly documented; prefer structured concurrency" }
    public var category: RuleCategory { .concurrency }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = TaskDetachedAnalyzer(sourceFile: sourceFile, source: source)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes Task.detached usage
private class TaskDetachedAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let source: String
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile, source: String) {
        self.sourceFile = sourceFile
        self.source = source
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for Task.detached calls
        if isTaskDetachedCall(node) {
            // Check if there's a documentation comment explaining why
            if !hasJustifyingComment(near: node) {
                let location = sourceFile.location(of: node)
                
                let violation = ViolationBuilder(
                    ruleId: "task-detached",
                    category: .concurrency,
                    location: location
                )
                .message("Task.detached breaks structured concurrency and can lead to resource leaks; prefer Task or TaskGroup with proper cancellation handling, or document why detached is necessary")
                .severity(.warning)
                .addContext(key: "call_type", value: "Task.detached")
                .build()
                
                violations.append(violation)
            }
        }
        
        return .visitChildren
    }
    
    // MARK: - Helper Methods
    
    private func isTaskDetachedCall(_ node: FunctionCallExprSyntax) -> Bool {
        // Check for Task.detached
        if let memberAccess = node.calledExpression.as(MemberAccessExprSyntax.self) {
            // Check if base is "Task" and member is "detached"
            if memberAccess.declName.baseName.text == "detached" {
                if let baseIdent = memberAccess.base?.as(DeclReferenceExprSyntax.self) {
                    return baseIdent.baseName.text == "Task"
                }
            }
        }
        
        return false
    }
    
    private func hasJustifyingComment(near node: FunctionCallExprSyntax) -> Bool {
        // Check leading trivia for comments that justify the usage
        let triviaText = node.leadingTrivia.description.lowercased()
        
        // Look for justification keywords
        let justificationKeywords = ["detached", "unstructured", "necessary", "required", "intentional"]
        for keyword in justificationKeywords {
            if triviaText.contains(keyword) {
                return true
            }
        }
        
        // Also check if there's a comment within a few lines before
        let nodeDescription = node.description
        if let nodeRange = source.range(of: nodeDescription) {
            let precedingText = String(source[..<nodeRange.lowerBound])
            let lines = precedingText.split(separator: "\n")
            
            // Check last 3 lines for comments
            let recentLines = lines.suffix(3).joined(separator: "\n").lowercased()
            for keyword in justificationKeywords {
                if recentLines.contains(keyword) && recentLines.contains("//") {
                    return true
                }
            }
        }
        
        return false
    }
}
