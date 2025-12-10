import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects force casts (as!) which can crash at runtime
///
/// Force casts should be avoided except in tests or when justified with comments.
/// Use conditional casting (as?) with proper error handling instead.
public final class ForceCastRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "force-cast" }
    public var name: String { "Force Cast" }
    public var description: String { "Detects force casts (as!) that can crash at runtime; use conditional casting (as?) or guard let instead" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        // Get autofix confidence from configuration (default: safe)
        let autofixConfidence = ruleConfig.parameter("autofixConfidence", defaultValue: "safe")
        let confidence: FixConfidence = autofixConfidence == "suggested" ? .suggested : .safe
        
        // Skip test files
        let path = sourceFile.url.path
        if path.contains("/Tests/") || path.contains("/Test/") {
            return []
        }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = ForceCastAnalyzer(sourceFile: sourceFile, confidence: confidence)
        analyzer.walk(tree)
        
        var violations: [Violation] = []
        for (cast, fix) in analyzer.forceCasts {
            // Check for justifying comment
            if hasJustifyingComment(cast) {
                continue
            }
            
            let location = sourceFile.location(of: cast)
            
            var builder = ViolationBuilder(
                ruleId: id,
                category: category,
                location: location
            )
            .message("Force cast (as!) can crash at runtime")
            .suggestFix("Use conditional cast with `if let result = value as? Type` or `guard let result = value as? Type else { return }`")
            .severity(ruleConfig.severity)
            
            if let structuredFix = fix {
                builder = builder.addStructuredFix(structuredFix)
            }
            
            violations.append(builder.build())
        }
        
        return violations
    }
    
    /// Check if the cast has a justifying comment nearby
    private func hasJustifyingComment(_ node: SyntaxProtocol) -> Bool {
        var triviaText = node.leadingTrivia.description.lowercased()
        
        // Check parent nodes for comments (up to 5 levels to reach statement level)
        var currentNode = node
        for _ in 0..<5 {
            guard let parent = currentNode.parent else { break }
            triviaText += parent.leadingTrivia.description.lowercased()
            currentNode = parent
        }
        
        // Keywords that justify force casts
        let keywords = [
            "safe here",
            "guaranteed",
            "justified",
            "known type",
            "design invariant",
            "force cast ok"
        ]
        
        return keywords.contains { triviaText.contains($0) }
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes force cast usage
private class ForceCastAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let confidence: FixConfidence
    var forceCasts: [(SyntaxProtocol, StructuredFix?)] = []
    
    init(sourceFile: SourceFile, confidence: FixConfidence) {
        self.sourceFile = sourceFile
        self.confidence = confidence
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        // Check AsExprSyntax nodes for as! operator
        if let mark = node.questionOrExclamationMark,
           mark.tokenKind == .exclamationMark {
            
            // Extract expression and type for autofix
            let expression = node.expression.trimmedDescription
            let type = node.type.trimmedDescription
            
            // Calculate source range
            let startLocation = sourceFile.location(for: node.position)
            let endLocation = sourceFile.location(for: node.endPosition)
            let range = SourceRange(start: startLocation, end: endLocation)
            
            // Create structured fix: as! → as? ?? <#default#>
            let fix = StructuredFix(
                title: "Replace with conditional cast and nil-coalescing",
                kind: .replace,
                edits: [TextEdit(range: range, newText: "\(expression) as? \(type) ?? <#default#>")],
                isPreferred: true,
                confidence: confidence,
                description: "Replace force cast with conditional cast using nil-coalescing operator",
                ruleId: "force-cast"
            )
            
            forceCasts.append((node, fix))
        }
        return .visitChildren
    }
    
    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for as! in sequence expressions where AsExprSyntax wasn't caught
        let exprText = node.description
        if exprText.contains("as!") && !forceCasts.contains(where: { $0.0.position == node.position }) {
            // Can't create detailed fix for sequence expressions, so no autofix
            forceCasts.append((node, nil))
        }
        return .visitChildren
    }
}
