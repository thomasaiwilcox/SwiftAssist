import Foundation
import SwiftSyntax

/// Rule that detects fire-and-forget Task {} expressions
///
/// Unhandled Task {} expressions can silently fail and leak resources.
/// Tasks should be stored, awaited, or explicitly justified.
public final class FireAndForgetTaskRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "fire-and-forget-task" }
    public var name: String { "Fire And Forget Task" }
    public var description: String { "Detects unhandled Task {} expressions that may fail silently; tasks should be stored or awaited" }
    public var category: RuleCategory { .concurrency }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let analyzer = FireAndForgetTaskAnalyzer(sourceFile: sourceFile, severity: ruleConfig.severity, confidence: .reviewRequired)
        analyzer.walk(sourceFile.tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes Task {} usage patterns
private class FireAndForgetTaskAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let confidence: FixSafety
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity, confidence: FixSafety) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.confidence = confidence
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if this is a Task {} or Task.detached {} call
        let callee = node.calledExpression.trimmedDescription
        
        guard callee == "Task" || callee == "Task.init" || callee.contains("Task.detached") else {
            return .visitChildren
        }
        
        // Check if the Task call is handled (assigned, awaited, or used)
        if isTaskHandled(node) {
            return .visitChildren
        }
        
        // Check for justification comment
        if hasJustifyingComment(node) {
            return .visitChildren
        }
        
        // Check if this is SwiftUI .task modifier (which is okay)
        if isSwiftUITaskModifier(node) {
            return .visitChildren
        }
        
        let location = sourceFile.location(of: node)
        
        // Calculate source range for the Task call
        let startLocation = sourceFile.location(for: node.position)
        let endLocation = sourceFile.location(for: node.endPosition)
        let range = SourceRange(start: startLocation, end: endLocation)
        
        // Create structured fix: Task {} → let _ = Task {}
        let taskCallText = node.trimmedDescription
        let fix = StructuredFix(
            title: "Store task handle with let _ = ",
            kind: .replace,
            edits: [TextEdit(range: range, newText: "let _ = \(taskCallText)")],
            isPreferred: true,
            safety: confidence,
            description: "Store task handle to acknowledge intentional fire-and-forget",
            ruleId: "fire-and-forget-task"
        )
        
        let builder = ViolationBuilder(
            ruleId: "fire-and-forget-task",
            category: .concurrency,
            location: location
        )
        .message("Task {} is not stored or awaited; may fail silently or leak resources")
        .suggestFix("Store the task handle (let task = Task {}), await it, or add a justification comment")
        .severity(severity)
        .addStructuredFix(fix)
        .matchedConstruct(taskCallText)
        
        violations.append(builder.build())
        
        return .visitChildren
    }
    
    private func isTaskHandled(_ node: FunctionCallExprSyntax) -> Bool {
        guard let parent = node.parent else { return false }

        // SwiftSyntax 600 can represent a direct property assignment without
        // the sequence shape older releases exposed. The immediately
        // preceding source-accurate token is stable for `value = Task {}` and
        // cannot confuse the single assignment token with `==`.
        if node.previousToken(viewMode: .sourceAccurate)?.text == "=" {
            return true
        }
        
        // Check if it's assigned to a variable via pattern binding
        // Pattern: let task = Task {}
        if parent.is(InitializerClauseSyntax.self) {
            return true
        }
        
        if parent.is(PatternBindingSyntax.self) {
            return true
        }
        
        // Check if it's awaited
        if parent.is(AwaitExprSyntax.self) {
            return true
        }
        
        // Check for member access (like Task {}.value)
        if parent.is(MemberAccessExprSyntax.self) {
            return true
        }
        
        // Check if it's on the right side of an assignment expression
        // Walk up the tree looking for assignment patterns
        var ancestor: Syntax? = Syntax(node)
        var depth = 0
        while let current = ancestor, depth < 15 {
            // Check for InfixOperatorExprSyntax with "=" operator (SwiftSyntax 509+)
            if let infixExpr = current.as(InfixOperatorExprSyntax.self) {
                let operatorText = infixExpr.operator.trimmedDescription
                if operatorText == "=" {
                    return true
                }
            }
            
            // Check for SequenceExprSyntax containing AssignmentExprSyntax
            if let sequence = current.as(SequenceExprSyntax.self) {
                // Look for "=" pattern in the sequence by checking children
                let hasAssignment = sequence.children(viewMode: .all).contains { child in
                    child.is(AssignmentExprSyntax.self) ||
                    (child.as(BinaryOperatorExprSyntax.self)?.operator.text == "=")
                }
                
                if hasAssignment {
                    return true
                }
                
                // Also check text-based as fallback for property assignments
                // Pattern: task = Task { }
                let sequenceText = sequence.trimmedDescription
                if sequenceText.contains("=") && sequenceText.contains("Task") {
                    // Verify Task comes after = sign
                    if let equalIndex = sequenceText.firstIndex(of: "="),
                       let taskRange = sequenceText.range(of: "Task") {
                        if taskRange.lowerBound > equalIndex {
                            return true
                        }
                    }
                }
            }
            
            // Stop at statement boundaries
            if current.is(CodeBlockItemSyntax.self) {
                break
            }
            
            ancestor = current.parent
            depth += 1
        }
        
        return false
    }
    
    private func hasJustifyingComment(_ node: FunctionCallExprSyntax) -> Bool {
        var triviaText = node.leadingTrivia.description.lowercased()
        
        // Check parent nodes for comments
        var currentNode = node.parent
        for _ in 0..<3 {
            guard let parent = currentNode else { break }
            triviaText += parent.leadingTrivia.description.lowercased()
            currentNode = parent.parent
        }
        
        let keywords = ["fire-and-forget", "intentional", "task-ok", "background task", "no await needed"]
        return keywords.contains { triviaText.contains($0) }
    }
    
    private func isSwiftUITaskModifier(_ node: FunctionCallExprSyntax) -> Bool {
        // Check if this is a .task modifier in SwiftUI
        // Pattern: .task { ... }
        if let memberAccess = node.calledExpression.as(MemberAccessExprSyntax.self) {
            return memberAccess.declName.baseName.text == "task"
        }
        return false
    }
}
