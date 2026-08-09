import Foundation
import SwiftSyntax

/// Detects repeated runtime type dispatch on the same expression.
public final class DynamicCastRule: Rule {
    public var id: String { "dynamic-cast" }
    public var name: String { "Dynamic Cast" }
    public var description: String {
        "Identifies scopes that repeatedly inspect the same value with runtime type operations"
    }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .info }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let analyzer = DynamicCastAnalyzer()
        analyzer.walk(sourceFile.tree)

        return analyzer.clusters(minimumOperations: 3).map { cluster in
            let operationKinds = Set(cluster.operations.map(\.kind)).sorted().joined(separator: ",")
            return ViolationBuilder(
                ruleId: id,
                category: category,
                location: sourceFile.location(of: cluster.operations[0].node)
            )
            .message(
                "This scope performs \(cluster.operations.count) runtime type operations on "
                    + "the same expression; prefer typed polymorphism or document the intentional untyped boundary"
            )
            .severity(ruleConfig.severity)
            .addContext(key: "operation_count", value: String(cluster.operations.count))
            .addContext(key: "operation_kinds", value: operationKinds)
            .addContext(key: "subject", value: cluster.subject)
            .build()
        }
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private struct RuntimeTypeOperation {
    let node: Syntax
    let kind: String
}

private struct RuntimeTypeOperationCluster {
    let subject: String
    let operations: [RuntimeTypeOperation]
}

private struct RuntimeTypeOperationKey: Hashable {
    let scopeOffset: Int
    let subject: String
}

private final class DynamicCastAnalyzer: SyntaxAnyVisitor {
    private var operationsByKey: [RuntimeTypeOperationKey: [RuntimeTypeOperation]] = [:]

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        guard let mark = node.questionOrExclamationMark else {
            return .visitChildren
        }

        let kind: String
        switch mark.tokenKind {
        case .exclamationMark:
            kind = "as!"
        case .postfixQuestionMark:
            kind = "as?"
        default:
            return .visitChildren
        }

        record(node: Syntax(node), expression: Syntax(node.expression), kind: kind)
        return .visitChildren
    }

    override func visit(_ node: UnresolvedAsExprSyntax) -> SyntaxVisitorContinueKind {
        guard let mark = node.questionOrExclamationMark,
              let expression = expressionBeforeOperator(Syntax(node)) else {
            return .visitChildren
        }

        let kind: String
        switch mark.tokenKind {
        case .exclamationMark:
            kind = "as!"
        case .postfixQuestionMark:
            kind = "as?"
        default:
            return .visitChildren
        }

        record(node: Syntax(node), expression: expression, kind: kind)
        return .visitChildren
    }

    override func visit(_ node: IsExprSyntax) -> SyntaxVisitorContinueKind {
        record(node: Syntax(node), expression: Syntax(node.expression), kind: "is")
        return .visitChildren
    }

    override func visit(_ node: UnresolvedIsExprSyntax) -> SyntaxVisitorContinueKind {
        guard let expression = expressionBeforeOperator(Syntax(node)) else {
            return .visitChildren
        }
        record(node: Syntax(node), expression: expression, kind: "is")
        return .visitChildren
    }

    func clusters(minimumOperations: Int) -> [RuntimeTypeOperationCluster] {
        operationsByKey.compactMap { key, operations in
            guard operations.count >= minimumOperations else { return nil }
            return RuntimeTypeOperationCluster(
                subject: key.subject,
                operations: operations.sorted {
                    $0.node.positionAfterSkippingLeadingTrivia
                        < $1.node.positionAfterSkippingLeadingTrivia
                }
            )
        }
        .sorted {
            $0.operations[0].node.positionAfterSkippingLeadingTrivia
                < $1.operations[0].node.positionAfterSkippingLeadingTrivia
        }
    }

    private func record(node: Syntax, expression: Syntax, kind: String) {
        let subject = expression.trimmedDescription
        guard !subject.isEmpty else { return }

        let key = RuntimeTypeOperationKey(
            scopeOffset: enclosingExecutableScopeOffset(of: node),
            subject: subject
        )
        operationsByKey[key, default: []].append(RuntimeTypeOperation(node: node, kind: kind))
    }

    private func expressionBeforeOperator(_ node: Syntax) -> Syntax? {
        guard let sequence = node.parent?.parent?.as(SequenceExprSyntax.self) else { return nil }
        let elements = Array(sequence.elements)
        guard let index = elements.firstIndex(where: { Syntax($0).id == node.id }), index > 0 else {
            return nil
        }
        return Syntax(elements[index - 1])
    }

    private func enclosingExecutableScopeOffset(of node: Syntax) -> Int {
        var ancestor = node.parent
        while let current = ancestor {
            if current.is(FunctionDeclSyntax.self)
                || current.is(InitializerDeclSyntax.self)
                || current.is(DeinitializerDeclSyntax.self)
                || current.is(SubscriptDeclSyntax.self)
                || current.is(AccessorDeclSyntax.self)
                || current.is(ClosureExprSyntax.self) {
                return current.positionAfterSkippingLeadingTrivia.utf8Offset
            }
            ancestor = current.parent
        }
        return -1
    }
}
