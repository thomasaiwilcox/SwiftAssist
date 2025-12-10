import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects excessive optional chaining depth
///
/// Flags patterns like `a?.b?.c?.d?.e` that hurt readability.
/// Default threshold is 4 levels.
public final class OptionalChainingDepthRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "optional-chaining-depth" }
    public var name: String { "Optional Chaining Depth" }
    public var description: String { "Flags excessive optional chaining that hurts readability; suggests refactoring with early returns or guard-let" }
    public var category: RuleCategory { .complexity }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        // Get threshold from configuration (default 4)
        let threshold: Int
        if case let .integerValue(value) = ruleConfig.parameters["maxDepth"] {
            threshold = value
        } else {
            threshold = 4
        }
        
        let analyzer = OptionalChainingAnalyzer(
            sourceFile: sourceFile, 
            severity: ruleConfig.severity,
            threshold: threshold
        )
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes optional chaining depth
private class OptionalChainingAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let threshold: Int
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity, threshold: Int) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.threshold = threshold
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        // Count optional chaining depth starting from this node
        let depth = countOptionalChainingDepth(node)
        
        if depth > threshold {
            let location = sourceFile.location(of: node)
            
            let violation = ViolationBuilder(
                ruleId: "optional-chaining-depth",
                category: .complexity,
                location: location
            )
            .message("Optional chaining depth of \(depth) exceeds threshold of \(threshold); reduces readability")
            .suggestFix("Refactor with guard-let, if-let, or early returns to flatten the chain")
            .severity(severity)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    private func countOptionalChainingDepth(_ node: MemberAccessExprSyntax) -> Int {
        var depth = 0
        var current: ExprSyntax? = ExprSyntax(node)
        
        // Walk up the tree counting optional chaining operators
        while let currentNode = current {
            if let memberAccess = currentNode.as(MemberAccessExprSyntax.self) {
                // Check if this member access uses optional chaining
                if memberAccess.period.tokenKind == .period {
                    // Check if the base expression ends with ? (optional chaining)
                    let baseText = memberAccess.base?.description.trimmingCharacters(in: .whitespaces) ?? ""
                    if baseText.hasSuffix("?") {
                        depth += 1
                    }
                }
                current = memberAccess.base
            } else if let optionalChain = currentNode.as(OptionalChainingExprSyntax.self) {
                depth += 1
                current = optionalChain.expression
            } else if let postfixUnary = currentNode.as(PostfixOperatorExprSyntax.self),
                      postfixUnary.operator.tokenKind == .postfixQuestionMark {
                depth += 1
                current = postfixUnary.expression
            } else {
                // Not a chaining expression, stop
                break
            }
        }
        
        // Alternative approach: count "?." in the full expression
        let fullText = node.description
        let questionMarkCount = fullText.components(separatedBy: "?.").count - 1
        
        // Use the higher of the two counts (more accurate)
        return max(depth, questionMarkCount)
    }
}
