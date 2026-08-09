import Foundation
import SwiftSyntax

/// Reports discarded `try?` errors without an explicit best-effort contract.
public final class TryOptionalUsageRule: Rule {
    public static let version = "1.2.0"
    public var id: String { "try-optional-usage" }
    public var name: String { "Try Optional Usage" }
    public var description: String {
        "Reports discarded try? errors unless cleanup is proven or a best-effort reason is documented"
    }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let analyzer = TryOptionalAnalyzer(
            sourceFile: sourceFile,
            severity: ruleConfig.severity,
            temporaryPaths: TemporaryPathEvidence(
                tree: sourceFile.tree,
                projectEvidence: context.temporaryPathEvidence(),
                module: sourceFile.moduleName
            )
        )
        analyzer.walk(sourceFile.tree)

        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes try? usage patterns
private final class TryOptionalAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let temporaryPaths: TemporaryPathEvidence
    var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        temporaryPaths: TemporaryPathEvidence
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.temporaryPaths = temporaryPaths
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if this is try? (optional try)
        guard node.questionOrExclamationMark?.text == "?" else {
            return .visitChildren
        }

        if isResultDiscarded(node),
           !isProvenBestEffortCleanup(node),
           !hasBestEffortRationale(node) {
            let location = sourceFile.location(of: node)
            var builder = ViolationBuilder(
                ruleId: "try-optional-usage",
                category: .safety,
                location: location
            )
            .message("Discarded try? suppresses an error without an explicit best-effort reason")
            .suggestFix(
                "Handle or propagate the error, or add a 'best-effort: <reason>' comment " +
                    "when failure is deliberately non-authoritative"
            )
            .severity(severity)
            .matchedConstruct(node.trimmedDescription)

            if let call = unwrappedCall(node.expression) {
                let callPath = SyntaxCallPath.components(of: call.calledExpression)
                if !callPath.isEmpty {
                    builder = builder.addSupportingContext(
                        key: "callPath",
                        value: callPath.joined(separator: ".")
                    )
                }
            }

            violations.append(builder.build())
        }

        return .visitChildren
    }

    /// Check if the try? result is discarded
    private func isResultDiscarded(_ tryExpr: TryExprSyntax) -> Bool {
        // Walk up the syntax tree to find the parent context
        guard let parent = tryExpr.parent else { return false }

        // A single expression can be an implicit return from a function,
        // getter, or closure even though its direct parent is a code-block item.
        if parent.is(CodeBlockItemSyntax.self) {
            return !isImplicitReturn(tryExpr)
        }

        // Check if it's discarded with _ =
        if let variableDecl = parent.as(InitializerClauseSyntax.self)?.parent?.parent?.as(VariableDeclSyntax.self) {
            if let pattern = variableDecl.bindings.first?.pattern.as(IdentifierPatternSyntax.self) {
                return pattern.identifier.text == "_"
            }
        }

        var ancestor: Syntax? = parent
        while let current = ancestor {
            if let sequence = current.as(SequenceExprSyntax.self),
               sequence.elements.first?.is(DiscardAssignmentExprSyntax.self) == true
            {
                return true
            }
            if let assignment = current.as(InfixOperatorExprSyntax.self),
               assignment.operator.trimmedDescription == "=",
               assignment.leftOperand.trimmedDescription == "_"
            {
                return true
            }
            if current.is(CodeBlockItemSyntax.self) { break }
            ancestor = current.parent
        }

        return false
    }

    private func isImplicitReturn(_ tryExpr: TryExprSyntax) -> Bool {
        guard let item = tryExpr.parent?.as(CodeBlockItemSyntax.self),
              let statements = item.parent?.as(CodeBlockItemListSyntax.self),
              statements.count == 1
        else {
            return false
        }

        if let closure = statements.parent?.as(ClosureExprSyntax.self) {
            if let returnClause = closure.signature?.returnClause {
                return isValueReturning(type: returnClause.type.trimmedDescription)
            }
            // An unannotated single-expression closure normally infers the
            // expression as its result. Only a syntactically visible Void
            // context proves that the value is discarded.
            return !hasContextualVoidType(closure)
        }
        guard let body = statements.parent?.as(CodeBlockSyntax.self),
              let owner = body.parent
        else {
            return false
        }
        if let function = owner.as(FunctionDeclSyntax.self) {
            guard let returnClause = function.signature.returnClause else {
                return false
            }
            return isValueReturning(type: returnClause.type.trimmedDescription)
        }
        if let accessor = owner.as(AccessorDeclSyntax.self) {
            return accessor.accessorSpecifier.text == "get"
        }
        return false
    }

    private func isValueReturning(type: String) -> Bool {
        type != "Void" && type != "()" && type != "Never"
    }

    private func hasContextualVoidType(_ closure: ClosureExprSyntax) -> Bool {
        guard let initializer = closure.parent?.as(InitializerClauseSyntax.self),
              let binding = initializer.parent?.as(PatternBindingSyntax.self),
              let type = binding.typeAnnotation?.type.trimmedDescription else {
            return false
        }
        return type.hasSuffix("-> Void") || type.hasSuffix("-> ()")
    }

    private func isProvenBestEffortCleanup(_ tryExpr: TryExprSyntax) -> Bool {
        guard isExplicitCleanupContext(tryExpr),
              let call = unwrappedCall(tryExpr.expression)
        else {
            return false
        }
        let path = SyntaxCallPath.components(of: call.calledExpression)
        guard path == ["FileManager", "default", "removeItem"]
                || path == ["Foundation", "FileManager", "default", "removeItem"] else {
            return false
        }
        let targets = call.arguments.compactMap { argument -> ExprSyntax? in
            guard ["at", "atPath"].contains(argument.label?.text ?? "") else {
                return nil
            }
            return argument.expression
        }
        return !targets.isEmpty && targets.allSatisfy(temporaryPaths.provesTemporary)
    }

    private func hasBestEffortRationale(_ tryExpr: TryExprSyntax) -> Bool {
        for piece in tryExpr.leadingTrivia {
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

            guard let marker = comment.range(of: "best-effort"),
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

    private func isExplicitCleanupContext(_ tryExpr: TryExprSyntax) -> Bool {
        var ancestor = Syntax(tryExpr).parent
        while let current = ancestor {
            if current.is(DeferStmtSyntax.self)
                || current.is(CatchClauseSyntax.self)
                || current.is(DeinitializerDeclSyntax.self)
            {
                return true
            }
            if let function = current.as(FunctionDeclSyntax.self) {
                let name = function.name.text.lowercased()
                return name == "cleanup"
                    || name.hasPrefix("cleanup")
                    || name.hasSuffix("cleanup")
                    || name.hasPrefix("teardown")
            }
            ancestor = current.parent
        }
        return false
    }

    private func unwrappedCall(_ expression: ExprSyntax) -> FunctionCallExprSyntax? {
        if let call = expression.as(FunctionCallExprSyntax.self) { return call }
        if let awaited = expression.as(AwaitExprSyntax.self) {
            return unwrappedCall(awaited.expression)
        }
        return nil
    }
}
