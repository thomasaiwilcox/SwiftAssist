import SwiftSyntax

/// Detects whole-file `Data` materialization used directly for a digest or
/// byte comparison, or bound only for digesting and an unchanged file write,
/// where streaming operations can preserve the result.
public final class EagerFileMaterializationRule: Rule, Sendable {
    public var id: String { "eager-file-materialization" }
    public var name: String { "Eager File Materialization" }
    public var description: String {
        "Detects whole-file Data reads used only for hashing, byte equality, or unchanged file copying"
    }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let visitor = EagerFileMaterializationVisitor(sourceFile: sourceFile)
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private final class EagerFileMaterializationVisitor: SyntaxVisitor {
    private let sourceFile: SourceFile
    private var reportedOffsets: Set<Int> = []
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard isKnownDigestCall(node),
              let argument = node.arguments.first?.expression,
              let read = eagerDataReadCall(in: argument) else {
            return .visitChildren
        }
        report(read, operation: "digest")
        return .visitChildren
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        let statements = Array(node.statements)
        for (index, statement) in statements.enumerated() {
            guard let declaration = statement.item.as(VariableDeclSyntax.self),
                  declaration.bindingSpecifier.text == "let",
                  declaration.bindings.count == 1,
                  let binding = declaration.bindings.first,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  let initializer = binding.initializer?.value,
                  let read = eagerDataReadCall(in: initializer) else {
                continue
            }

            let usage = EagerFileBindingUsage(binding: name)
            for remainingStatement in statements[index...] {
                usage.walk(remainingStatement)
            }
            guard usage.isDigestAndUnchangedWriteOnly else { continue }
            report(read, operation: "digest-and-write")
        }
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        guard ["==", "!="].contains(node.operator.trimmedDescription) else {
            return .visitChildren
        }
        if let read = eagerDataReadCall(in: node.leftOperand) ??
            eagerDataReadCall(in: node.rightOperand) {
            report(read, operation: "equality")
        }
        return .visitChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        for (index, element) in elements.enumerated() {
            guard let operation = element.as(BinaryOperatorExprSyntax.self),
                  ["==", "!="].contains(operation.operator.text),
                  index > 0,
                  index + 1 < elements.count,
                  let read = eagerDataReadCall(in: elements[index - 1]) ??
                    eagerDataReadCall(in: elements[index + 1]) else {
                continue
            }
            report(read, operation: "equality")
        }
        return .visitChildren
    }

    private func report(_ read: FunctionCallExprSyntax, operation: String) {
        let offset = read.positionAfterSkippingLeadingTrivia.utf8Offset
        guard reportedOffsets.insert(offset).inserted else { return }
        violations.append(
            ViolationBuilder(
                ruleId: "eager-file-materialization",
                category: .performance,
                location: sourceFile.location(of: read)
            )
            .message("Whole-file Data is materialized solely for a streaming-capable \(operation)")
            .suggestFix(
                suggestedFix(for: operation)
            )
            .severity(.warning)
            .addContext(key: "operation", value: operation)
            .addSupportingContext(
                key: "limitation",
                value: "Syntax proves a closed lexical use set but not the runtime Data type or file size."
            )
            .build()
        )
    }

    private func suggestedFix(for operation: String) -> String {
        switch operation {
        case "digest":
            "Hash the file incrementally and preserve the caller's error mapping"
        case "digest-and-write":
            "Stage or copy the file without materializing it, hash the staged bytes " +
                "incrementally, then publish atomically"
        default:
            "Compare the file incrementally while preserving exact byte-equality semantics"
        }
    }
}

private final class EagerFileBindingUsage: SyntaxVisitor {
    private let binding: String
    private var patternCount = 0
    private var hasParameterShadow = false
    private var referenceOffsets: Set<Int> = []
    private var digestOffsets: Set<Int> = []
    private var writeOffsets: Set<Int> = []

    var isDigestAndUnchangedWriteOnly: Bool {
        patternCount == 1 &&
            !hasParameterShadow &&
            !digestOffsets.isEmpty &&
            writeOffsets.count == 1 &&
            referenceOffsets == digestOffsets.union(writeOffsets) &&
            (digestOffsets.max() ?? Int.max) < (writeOffsets.first ?? Int.min)
    }

    init(binding: String) {
        self.binding = binding
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
        if node.identifier.text == binding {
            patternCount += 1
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        let localName = node.secondName?.text ?? node.firstName.text
        if localName == binding {
            hasParameterShadow = true
        }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        guard let parameterClause = node.signature?.parameterClause else {
            return .visitChildren
        }
        if let shorthand = parameterClause.as(ClosureShorthandParameterListSyntax.self) {
            hasParameterShadow = hasParameterShadow || shorthand.contains {
                $0.name.text == binding
            }
        } else if let explicit = parameterClause.as(ClosureParameterClauseSyntax.self) {
            hasParameterShadow = hasParameterShadow || explicit.parameters.contains {
                ($0.secondName?.text ?? $0.firstName.text) == binding
            }
        }
        return .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.baseName.text == binding else { return .visitChildren }
        referenceOffsets.insert(node.positionAfterSkippingLeadingTrivia.utf8Offset)
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if isKnownDigestCall(node),
           let reference = directReference(in: node.arguments.first?.expression),
           reference.baseName.text == binding {
            digestOffsets.insert(reference.positionAfterSkippingLeadingTrivia.utf8Offset)
        }

        if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.text == "write",
           let reference = member.base?.as(DeclReferenceExprSyntax.self),
           reference.baseName.text == binding,
           node.arguments.contains(where: { $0.label?.text == "to" }) {
            writeOffsets.insert(reference.positionAfterSkippingLeadingTrivia.utf8Offset)
        }
        return .visitChildren
    }
}

private func directReference(in expression: ExprSyntax?) -> DeclReferenceExprSyntax? {
    guard let expression else { return nil }
    if let wrapped = expression.as(TryExprSyntax.self) {
        return directReference(in: wrapped.expression)
    }
    if let tuple = expression.as(TupleExprSyntax.self),
       tuple.elements.count == 1,
       let element = tuple.elements.first,
       element.label == nil {
        return directReference(in: element.expression)
    }
    return expression.as(DeclReferenceExprSyntax.self)
}

private func isKnownDigestCall(_ call: FunctionCallExprSyntax) -> Bool {
    guard call.arguments.count == 1,
          let member = call.calledExpression.as(MemberAccessExprSyntax.self),
          let base = member.base?.as(DeclReferenceExprSyntax.self) else {
        return false
    }
    return (base.baseName.text == "SHA256Digest" && member.declName.baseName.text == "hexDigest") ||
        (base.baseName.text == "ReviewArtifactIdentity" && member.declName.baseName.text == "sha256")
}

private func eagerDataReadCall(in expression: ExprSyntax) -> FunctionCallExprSyntax? {
    if let tryExpression = expression.as(TryExprSyntax.self) {
        return eagerDataReadCall(in: tryExpression.expression)
    }
    if let tuple = expression.as(TupleExprSyntax.self),
       tuple.elements.count == 1,
       let element = tuple.elements.first,
       element.label == nil {
        return eagerDataReadCall(in: element.expression)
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
