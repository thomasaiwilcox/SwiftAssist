import Foundation
import SwiftSyntax

/// Reports task creations whose handle is immediately discarded.
///
/// Without the handle, callers cannot observe completion or failure, propagate
/// cancellation, or impose ordering. Deliberate background work can document
/// that lifetime decision with a `fire-and-forget: <reason>` comment.
public final class FireAndForgetTaskRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "2.0.0"
    
    public var id: String { "fire-and-forget-task" }
    public var name: String { "Fire And Forget Task" }
    public var description: String { "Reports Task handles that are immediately discarded, preventing cancellation and result observation" }
    public var category: RuleCategory { .concurrency }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let analyzer = FireAndForgetTaskAnalyzer(sourceFile: sourceFile, severity: ruleConfig.severity)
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
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard isTaskCreation(node), isHandleDiscarded(node) else {
            return .visitChildren
        }

        if hasJustifyingComment(node) {
            return .visitChildren
        }

        let location = sourceFile.location(of: node)
        let taskCallText = node.trimmedDescription

        let builder = ViolationBuilder(
            ruleId: "fire-and-forget-task",
            category: .concurrency,
            location: location
        )
        .message("Task handle is immediately discarded; completion, failure, and cancellation cannot be observed")
        .suggestFix("Store the handle at an owner boundary, await its value when ordering matters, or add a fire-and-forget comment with a reason")
        .severity(severity)
        .matchedConstruct(taskCallText)
        
        violations.append(builder.build())
        
        return .visitChildren
    }
    
    private func isTaskCreation(_ node: FunctionCallExprSyntax) -> Bool {
        if let reference = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text == "Task"
        }

        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              let base = member.base?.as(DeclReferenceExprSyntax.self),
              base.baseName.text == "Task" else {
            return false
        }
        return member.declName.baseName.text == "init" ||
            member.declName.baseName.text == "detached"
    }

    /// A task is unowned only when the task-producing expression itself is a
    /// statement, or when syntax explicitly throws it away with `_`.
    private func isHandleDiscarded(_ node: FunctionCallExprSyntax) -> Bool {
        var current: Syntax? = Syntax(node)
        while let parent = current?.parent {
            if let binding = parent.as(PatternBindingSyntax.self),
               binding.initializer?.value.id == node.id,
               binding.pattern.is(WildcardPatternSyntax.self) {
                return true
            }

            if let item = parent.as(CodeBlockItemSyntax.self) {
                guard let expression = expression(in: item.item) else { return false }
                if expression.id == node.id {
                    return true
                }
                return isExplicitDiscard(of: node, in: expression)
            }
            current = parent
        }
        return false
    }

    private func expression(in item: CodeBlockItemSyntax.Item) -> ExprSyntax? {
        item.as(ExprSyntax.self) ?? item.as(ExpressionStmtSyntax.self)?.expression
    }

    private func isExplicitDiscard(
        of node: FunctionCallExprSyntax,
        in expression: ExprSyntax
    ) -> Bool {
        if let assignment = expression.as(InfixOperatorExprSyntax.self),
           assignment.operator.as(AssignmentExprSyntax.self) != nil,
           assignment.rightOperand.id == node.id {
            return assignment.leftOperand.trimmedDescription == "_"
        }

        guard let sequence = expression.as(SequenceExprSyntax.self) else { return false }
        let elements = Array(sequence.elements)
        guard elements.last?.id == node.id,
              let assignmentIndex = elements.firstIndex(where: {
                  $0.as(AssignmentExprSyntax.self) != nil
              }),
              assignmentIndex > elements.startIndex else {
            return false
        }
        return elements[elements.index(before: assignmentIndex)].trimmedDescription == "_"
    }
    
    private func hasJustifyingComment(_ node: FunctionCallExprSyntax) -> Bool {
        for piece in node.leadingTrivia {
            let comment: String
            switch piece {
            case .lineComment(let text),
                 .docLineComment(let text),
                 .blockComment(let text),
                 .docBlockComment(let text):
                comment = text.lowercased()
            default:
                continue
            }

            guard let marker = comment.range(of: "fire-and-forget"),
                  let colon = comment[marker.upperBound...].firstIndex(of: ":") else {
                continue
            }
            let reason = comment[comment.index(after: colon)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "*/"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !reason.isEmpty {
                return true
            }
        }
        return false
    }
}
