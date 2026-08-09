import SwiftSyntax

/// Detects eager file reads whose size limit is enforced only after the read.
public final class PostReadSizeLimitRule: Rule, Sendable {
    public var id: String { "post-read-size-limit" }
    public var name: String { "Post-Read Size Limit" }
    public var description: String {
        "Detects Data(contentsOf:) reads followed by a guard size limit that cannot bound the read"
    }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let visitor = PostReadSizeLimitVisitor(sourceFile: sourceFile)
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private struct EagerDataReadBinding {
    let name: String
    let call: FunctionCallExprSyntax
}

private final class PostReadSizeLimitVisitor: SyntaxVisitor {
    private let sourceFile: SourceFile
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        let statements = Array(node.statements)
        for (index, statement) in statements.enumerated() {
            let collector = EagerDataReadBindingCollector()
            collector.walk(statement.item)

            for binding in collector.bindings {
                let checkedInSameStatement = containsSizeComparison(
                    for: binding.name,
                    in: statement.item
                )
                let checkedInNextStatement = index + 1 < statements.count &&
                    containsSizeComparison(
                        for: binding.name,
                        in: statements[index + 1].item
                    )
                guard checkedInSameStatement || checkedInNextStatement else { continue }

                violations.append(
                    ViolationBuilder(
                        ruleId: "post-read-size-limit",
                        category: .safety,
                        location: sourceFile.location(of: binding.call)
                    )
                    .message(
                        "Size check for '\(binding.name)' occurs after Data(contentsOf:) " +
                            "has already read the input"
                    )
                    .suggestFix(
                        "Read at most the declared limit plus one byte before validating size"
                    )
                    .severity(.warning)
                    .addContext(key: "binding", value: binding.name)
                    .addSupportingContext(
                        key: "limitation",
                        value: "The syntax proves check ordering but not the runtime Data type."
                    )
                    .build()
                )
            }
        }
        return .visitChildren
    }

    private func containsSizeComparison(
        for binding: String,
        in syntax: CodeBlockItemSyntax.Item
    ) -> Bool {
        let finder = CountComparisonFinder(binding: binding)
        finder.walk(syntax)
        return finder.found
    }
}

private final class EagerDataReadBindingCollector: SyntaxVisitor {
    private(set) var bindings: [EagerDataReadBinding] = []

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        .skipChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  let expression = binding.initializer?.value,
                  let call = eagerDataReadCall(in: expression) else {
                continue
            }
            bindings.append(EagerDataReadBinding(name: name, call: call))
        }
        return .skipChildren
    }

    override func visit(_ node: OptionalBindingConditionSyntax) -> SyntaxVisitorContinueKind {
        guard let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let expression = node.initializer?.value,
              let call = eagerDataReadCall(in: expression) else {
            return .skipChildren
        }
        bindings.append(EagerDataReadBinding(name: name, call: call))
        return .skipChildren
    }

    private func eagerDataReadCall(in expression: ExprSyntax) -> FunctionCallExprSyntax? {
        if let tryExpression = expression.as(TryExprSyntax.self) {
            return eagerDataReadCall(in: tryExpression.expression)
        }
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.arguments.count == 1,
              call.arguments.first?.label?.text == "contentsOf",
              isDataInitializer(call.calledExpression) else {
            return nil
        }
        return call
    }

    private func isDataInitializer(_ expression: ExprSyntax) -> Bool {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text == "Data"
        }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "Data",
              let base = member.base?.as(DeclReferenceExprSyntax.self) else {
            return false
        }
        return base.baseName.text == "Foundation"
    }
}

private final class CountComparisonFinder: SyntaxVisitor {
    private static let countLeftUpperBounds: Set<String> = ["<", "<="]
    private static let countRightUpperBounds: Set<String> = [">", ">="]

    private let binding: String
    private(set) var found = false

    init(binding: String) {
        self.binding = binding
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        .skipChildren
    }

    override func visit(_ node: GuardStmtSyntax) -> SyntaxVisitorContinueKind {
        walk(node.conditions)
        return .skipChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        let comparison = node.operator.trimmedDescription
        let countOnLeft = isCount(node.leftOperand) &&
            Self.countLeftUpperBounds.contains(comparison)
        let countOnRight = isCount(node.rightOperand) &&
            Self.countRightUpperBounds.contains(comparison)
        guard countOnLeft || countOnRight else {
            return .visitChildren
        }
        found = true
        return .skipChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        for (index, element) in elements.enumerated() {
            guard let comparison = element.as(BinaryOperatorExprSyntax.self),
                  index > 0,
                  index + 1 < elements.count else {
                continue
            }
            let operatorText = comparison.operator.text
            let countOnLeft = isCount(elements[index - 1]) &&
                Self.countLeftUpperBounds.contains(operatorText)
            let countOnRight = isCount(elements[index + 1]) &&
                Self.countRightUpperBounds.contains(operatorText)
            if countOnLeft || countOnRight {
                found = true
                return .skipChildren
            }
        }
        return .visitChildren
    }

    private func isCount(_ expression: ExprSyntax) -> Bool {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "count",
              let reference = member.base?.as(DeclReferenceExprSyntax.self) else {
            return false
        }
        return reference.baseName.text == binding
    }
}
