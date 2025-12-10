import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects closures capturing self without [weak self] in escaping contexts
///
/// Escaping closures should use [weak self] to avoid retain cycles, especially in
/// UI code, network callbacks, and stored closures.
public final class WeakSelfCaptureRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "weak-self-capture" }
    public var name: String { "Weak Self Capture" }
    public var description: String { "Detects closures that capture self without [weak self] in escaping contexts; prevents retain cycles" }
    public var category: RuleCategory { .memory }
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
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = WeakSelfCaptureAnalyzer(sourceFile: sourceFile, severity: ruleConfig.severity, confidence: confidence)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes closure capture patterns
private class WeakSelfCaptureAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let confidence: FixConfidence
    var violations: [Violation] = []
    
    // Track if we're inside a class (only classes have retain cycles)
    private var isInClass = false
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity, confidence: FixConfidence) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.confidence = confidence
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        isInClass = true
        return .visitChildren
    }
    
    override func visitPost(_ node: ClassDeclSyntax) {
        isInClass = false
    }
    
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        guard isInClass else { return .visitChildren }
        
        // Check if closure has [weak self] already
        if hasWeakSelfCapture(node) {
            return .visitChildren
        }
        
        // Check if closure references self
        if !referencesSelf(node) {
            return .visitChildren
        }
        
        // Check if this appears to be an escaping context
        if isLikelyEscaping(node) {
            let location = sourceFile.location(of: node)
            
            var builder = ViolationBuilder(
                ruleId: "weak-self-capture",
                category: .memory,
                location: location
            )
            .message("Closure captures self in escaping context without [weak self]; may cause retain cycle")
            .suggestFix("Use [weak self] and guard let self = self else { return } for safety")
            .severity(severity)
            
            // Add structured fix to insert [weak self] capture list
            if let fix = createWeakSelfFix(for: node) {
                builder = builder.addStructuredFix(fix)
            }
            
            violations.append(builder.build())
        }
        
        return .visitChildren
    }
    
    private func hasWeakSelfCapture(_ node: ClosureExprSyntax) -> Bool {
        guard let captureList = node.signature?.capture else { return false }
        
        for item in captureList.items {
            if let specifier = item.specifier,
               specifier.specifier.text == "weak" {
                // Check if the expression contains "self"
                let exprText = item.expression.description.trimmingCharacters(in: .whitespaces)
                if exprText == "self" {
                    return true
                }
            }
        }
        
        return false
    }
    
    private func referencesSelf(_ node: ClosureExprSyntax) -> Bool {
        let closureText = node.description
        // Look for self. or self[ patterns
        return closureText.contains("self.") || closureText.contains("self[")
    }
    
    private func isLikelyEscaping(_ node: ClosureExprSyntax) -> Bool {
        // Check parent context to determine if likely escaping
        guard let parent = node.parent else { return false }
        
        // 1. Closure stored in a property via pattern binding (let x = { })
        if parent.is(PatternBindingSyntax.self) {
            return true
        }
        
        // 2. Closure in assignment expression (self.handler = { })
        // Walk up to find if we're in an assignment to a property
        var ancestor: Syntax? = parent
        for _ in 0..<5 {
            if let sequence = ancestor?.as(SequenceExprSyntax.self) {
                // Check if this is an assignment (contains "=")
                let sequenceText = sequence.description
                if sequenceText.contains("=") {
                    return true
                }
            }
            if let assignment = ancestor?.as(AssignmentExprSyntax.self) {
                return true
            }
            ancestor = ancestor?.parent
        }
        
        // 3. Closure in Task {} block
        if let funcCall = findParentFunctionCall(node) {
            let callee = funcCall.calledExpression.trimmedDescription
            if callee.contains("Task") {
                return true
            }
        }
        
        // 4. Closure passed to parameter with "completion", "handler", "callback" in name
        if let labeledExpr = parent.as(LabeledExprSyntax.self) {
            if let label = labeledExpr.label?.text {
                let labelLower = label.lowercased()
                if labelLower.contains("completion") ||
                   labelLower.contains("handler") ||
                   labelLower.contains("callback") {
                    return true
                }
            }
        }
        
        // 5. Check if it's passed to a function call (might be escaping)
        if let funcCall = findParentFunctionCall(node) {
            let callee = funcCall.calledExpression.trimmedDescription.lowercased()
            // Non-escaping higher-order functions
            let nonEscaping = ["map", "filter", "foreach", "flatmap", "compactmap", "reduce"]
            if nonEscaping.contains(where: { callee.contains($0) }) {
                return false
            }
            // Likely escaping if not in the non-escaping list
            return true
        }
        
        return false
    }
    
    private func findParentFunctionCall(_ node: SyntaxProtocol) -> FunctionCallExprSyntax? {
        var current = node.parent
        while let parent = current {
            if let funcCall = parent.as(FunctionCallExprSyntax.self) {
                return funcCall
            }
            current = parent.parent
        }
        return nil
    }
    
    /// Create a structured fix to add [weak self] capture list
    private func createWeakSelfFix(for closure: ClosureExprSyntax) -> StructuredFix? {
        // Determine insertion point for [weak self]
        if let existingCapture = closure.signature?.capture {
            // Closure has existing capture list - insert "weak self, " after [
            let startLocation = sourceFile.location(for: existingCapture.leftSquare.endPositionBeforeTrailingTrivia)
            let endLocation = startLocation
            let range = SourceRange(start: startLocation, end: endLocation)
            
            return StructuredFix(
                title: "Add weak self to capture list",
                kind: .replace,  // Use replace with empty range for insertion
                edits: [TextEdit(range: range, newText: "weak self, ")],
                isPreferred: true,
                confidence: confidence,
                description: "Add [weak self] to existing capture list",
                ruleId: "weak-self-capture"
            )
        } else {
            // No capture list - insert [weak self] before closure body
            // Find the opening brace
            let startLocation = sourceFile.location(for: closure.leftBrace.positionAfterSkippingLeadingTrivia)
            let endLocation = startLocation
            let range = SourceRange(start: startLocation, end: endLocation)
            
            return StructuredFix(
                title: "Add [weak self] capture list",
                kind: .replace,  // Use replace with empty range for insertion
                edits: [TextEdit(range: range, newText: "[weak self] ")],
                isPreferred: true,
                confidence: confidence,
                description: "Add [weak self] capture list to closure",
                ruleId: "weak-self-capture"
            )
        }
    }
}
