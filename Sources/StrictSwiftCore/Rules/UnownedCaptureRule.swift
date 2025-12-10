import Foundation
import SwiftSyntax
import SwiftParser

/// Flags [unowned self] in escaping closures unless justified
public final class UnownedCaptureRule: Rule {
    public static let version = "1.0.0"
    public var id: String { "unowned-capture" }
    public var name: String { "Unowned Capture" }
    public var description: String { "Flags [unowned self] in escaping closures as potentially unsafe; prefer [weak self]" }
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
        
        let analyzer = UnownedCaptureAnalyzer(sourceFile: sourceFile)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes unowned captures in closures
private class UnownedCaptureAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if closure has capture list
        guard let captureList = node.signature?.capture else {
            return .visitChildren
        }
        
        // Check each captured item for unowned
        for item in captureList.items {
            if let specifier = item.specifier, specifier.specifier.text == "unowned" {
                // Check if there's a justifying comment
                let hasJustification = hasJustifyingComment(node)
                
                if !hasJustification {
                    let location = sourceFile.location(of: item)
                    let violation = ViolationBuilder(
                        ruleId: "unowned-capture",
                        category: .safety,
                        location: location
                    )
                    .message("[unowned self] in closure is potentially unsafe; prefer [weak self] with guard unwrapping")
                    .suggestFix("Use [weak self] and guard let self = self else { return } for safety")
                    .severity(.warning)
                    .build()
                    
                    violations.append(violation)
                }
            }
        }
        
        return .visitChildren
    }
    
    /// Check for justifying comments like "unowned safe", "timer", "short-lived"
    private func hasJustifyingComment(_ node: ClosureExprSyntax) -> Bool {
        // Check leading trivia of closure
        var triviaText = node.leadingTrivia.description.lowercased()
        
        // Also check parent nodes (like assignment or function call)
        var currentNode: Syntax? = Syntax(node)
        for _ in 0..<3 {  // Check up to 3 levels
            guard let parent = currentNode?.parent else { break }
            triviaText += parent.leadingTrivia.description.lowercased()
            currentNode = parent
        }
        
        let keywords = ["unowned safe", "timer", "short-lived", "justified", "safe here"]
        return keywords.contains { triviaText.contains($0) }
    }
}
