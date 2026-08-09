import Foundation
import SwiftSyntax

/// Reports catch clauses that discard an error without visible recovery or rationale.
public final class SwallowedErrorRule: Rule {
    public static let version = "1.1.0"

    public let id = "swallowed-error"
    public let name = "Swallowed Error"
    public let description =
        "Reports unexplained empty and logging-only catch blocks for control-flow review"
    public let category = RuleCategory.safety
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else { return [] }

        let visitor = SwallowedErrorVisitor(
            sourceFile: sourceFile,
            severity: configuration.severity
        )
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private final class SwallowedErrorVisitor: SyntaxVisitor {
    private static let directLoggingFunctions: Set<String> = [
        "NSLog", "debugPrint", "os_log", "print",
    ]
    private static let loggingMemberNames: Set<String> = [
        "critical", "debug", "error", "fault", "info", "log", "notice", "trace", "warning",
    ]
    private static let rationaleMarkers = [
        "best-effort", "expected", "ignore", "ignored", "intentional", "safe to discard",
        "safe to ignore",
    ]

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        let statements = node.body.statements
        if statements.isEmpty {
            guard node.catchItems.isEmpty, explanatoryRationale(in: node) == nil else {
                return .visitChildren
            }
            violations.append(makeViolation(
                for: node,
                catchKind: "empty",
                statementCount: 0,
                message: "Unexplained empty catch block discards the caught error",
                suggestion: "Handle or rethrow the error, or document why discarding this specific failure is safe"
            ))
            return .visitChildren
        }

        guard explanatoryRationale(in: node) == nil,
              statements.allSatisfy(isLoggingStatement) else {
            return .visitChildren
        }
        violations.append(makeViolation(
            for: node,
            catchKind: "logging-only",
            statementCount: statements.count,
            message: "Catch block only logs the error; subsequent control flow is not visibly resolved",
            suggestion: "Verify continuation is safe, then recover, return, rethrow, or document the intentional boundary"
        ))
        return .visitChildren
    }

    private func makeViolation(
        for node: CatchClauseSyntax,
        catchKind: String,
        statementCount: Int,
        message: String,
        suggestion: String
    ) -> Violation {
        ViolationBuilder(
            ruleId: "swallowed-error",
            category: .safety,
            location: sourceFile.location(of: node)
        )
        .message(message)
        .suggestFix(suggestion)
        .severity(severity)
        .matchedConstruct(node.trimmedDescription)
        .addSupportingContext(key: "catchKind", value: catchKind)
        .addSupportingContext(key: "statementCount", value: String(statementCount))
        .addSupportingContext(key: "errorDisposition", value: "unproven")
        .addSupportingContext(key: "transformationAuthority", value: "control-flow-specific-review")
        .build()
    }

    private func isLoggingStatement(_ statement: CodeBlockItemSyntax) -> Bool {
        let expression = statement.item.as(ExprSyntax.self)
            ?? statement.item.as(ExpressionStmtSyntax.self)?.expression
        guard let call = expression?.as(FunctionCallExprSyntax.self) else {
            return false
        }

        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            return Self.directLoggingFunctions.contains(reference.baseName.text)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
            return Self.loggingMemberNames.contains(member.declName.baseName.text)
        }
        return false
    }

    private func explanatoryRationale(in node: CatchClauseSyntax) -> String? {
        for token in node.body.tokens(viewMode: .sourceAccurate) {
            for piece in token.leadingTrivia + token.trailingTrivia {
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
                if Self.rationaleMarkers.contains(where: comment.contains) {
                    return comment
                }
            }
        }
        return nil
    }
}
