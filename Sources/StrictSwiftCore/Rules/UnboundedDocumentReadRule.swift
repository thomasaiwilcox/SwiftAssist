import SwiftSyntax

/// Detects structured documents decoded from eager, unbounded file reads.
public final class UnboundedDocumentReadRule: Rule, Sendable {
    public var id: String { "unbounded-document-read" }
    public var name: String { "Unbounded Document Read" }
    public var description: String {
        "Detects eager Data or String file reads passed to known structured-document decoders"
    }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let visitor = UnboundedDocumentReadVisitor(sourceFile: sourceFile)
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private struct EagerDocumentRead {
    let binding: String?
    let call: FunctionCallExprSyntax
    let kind: String
}

private final class UnboundedDocumentReadVisitor: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let decoderBindings: Set<String>
    private var reportedOffsets: Set<Int> = []
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile) {
        let decoderCollector = StructuredDecoderBindingCollector()
        decoderCollector.walk(sourceFile.tree)
        self.sourceFile = sourceFile
        self.decoderBindings = decoderCollector.bindings
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        let statements = Array(node.statements)
        let aliasCollector = DocumentStringAliasCollector()
        aliasCollector.walk(node)

        for (index, statement) in statements.enumerated() {
            let readCollector = EagerDocumentReadBindingCollector()
            readCollector.walk(statement.item)
            for read in readCollector.reads {
                let inputBindings = Set([read.binding ?? ""]).union(
                    aliasCollector.aliasesByDataBinding[read.binding ?? "", default: []]
                )
                var isDecoded = false
                for candidate in statements[index...] {
                    let mutationFinder = BindingAssignmentFinder(binding: read.binding ?? "")
                    mutationFinder.walk(candidate.item)
                    if mutationFinder.found {
                        break
                    }
                    let finder = StructuredDocumentInputFinder(
                        bindings: inputBindings,
                        decoderBindings: decoderBindings
                    )
                    finder.walk(candidate.item)
                    if finder.found {
                        isDecoded = true
                        break
                    }
                }
                if isDecoded {
                    report(read)
                }
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let input = structuredDocumentInput(
            in: node,
            decoderBindings: decoderBindings
        ), let read = eagerDocumentRead(in: input) else {
            return .visitChildren
        }
        report(read)
        return .visitChildren
    }

    private func report(_ read: EagerDocumentRead) {
        let offset = read.call.positionAfterSkippingLeadingTrivia.utf8Offset
        guard reportedOffsets.insert(offset).inserted else { return }
        let subject = read.binding.map { "'\($0)'" } ?? "decoder input"
        violations.append(
            ViolationBuilder(
                ruleId: "unbounded-document-read",
                category: .safety,
                location: sourceFile.location(of: read.call)
            )
            .message(
                "Structured document \(subject) is read without an enforced byte limit before decoding"
            )
            .suggestFix(
                "Bound the file read before decoding and preserve the loader's domain-specific error"
            )
            .severity(.warning)
            .addContext(key: "readType", value: read.kind)
            .addSupportingContext(
                key: "limitation",
                value: "Syntax proves the read-to-decoder flow, not the file's trust origin or size."
            )
            .build()
        )
    }
}

private final class DocumentStringAliasCollector: SyntaxVisitor {
    private(set) var aliasesByDataBinding: [String: Set<String>] = [:]

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let alias = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  let expression = binding.initializer?.value,
                  let source = stringDataSource(in: expression) else {
                continue
            }
            aliasesByDataBinding[source, default: []].insert(alias)
        }
        return .visitChildren
    }

    override func visit(_ node: OptionalBindingConditionSyntax) -> SyntaxVisitorContinueKind {
        guard let alias = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let expression = node.initializer?.value,
              let source = stringDataSource(in: expression) else {
            return .visitChildren
        }
        aliasesByDataBinding[source, default: []].insert(alias)
        return .visitChildren
    }

    private func stringDataSource(in expression: ExprSyntax) -> String? {
        let unwrapped = unwrapTry(expression)
        guard let call = unwrapped.as(FunctionCallExprSyntax.self),
              typeName(of: call.calledExpression) == "String",
              let data = call.arguments.first(where: { $0.label?.text == "data" })?.expression,
              let reference = data.as(DeclReferenceExprSyntax.self) else {
            return nil
        }
        return reference.baseName.text
    }
}

private final class BindingAssignmentFinder: SyntaxVisitor {
    private let binding: String
    private(set) var found = false

    init(binding: String) {
        self.binding = binding
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.operator.trimmedDescription == "=",
              node.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == binding else {
            return .visitChildren
        }
        found = true
        return .skipChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        for (index, element) in elements.enumerated() where index > 0 {
            guard element.as(AssignmentExprSyntax.self) != nil,
                  elements[index - 1].as(DeclReferenceExprSyntax.self)?.baseName.text == binding else {
                continue
            }
            found = true
            return .skipChildren
        }
        return .visitChildren
    }
}

private final class EagerDocumentReadBindingCollector: SyntaxVisitor {
    private(set) var reads: [EagerDocumentRead] = []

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
                  var read = eagerDocumentRead(in: expression) else {
                continue
            }
            read = EagerDocumentRead(binding: name, call: read.call, kind: read.kind)
            reads.append(read)
        }
        return .skipChildren
    }

    override func visit(_ node: OptionalBindingConditionSyntax) -> SyntaxVisitorContinueKind {
        guard let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let expression = node.initializer?.value,
              let read = eagerDocumentRead(in: expression) else {
            return .skipChildren
        }
        reads.append(EagerDocumentRead(binding: name, call: read.call, kind: read.kind))
        return .skipChildren
    }
}

private final class StructuredDecoderBindingCollector: SyntaxVisitor {
    private(set) var bindings: Set<String> = []

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  let expression = binding.initializer?.value,
                  isStructuredDecoderInitializer(expression) else {
                continue
            }
            bindings.insert(name)
        }
        return .visitChildren
    }
}

private final class StructuredDocumentInputFinder: SyntaxVisitor {
    private let bindings: Set<String>
    private let decoderBindings: Set<String>
    private(set) var found = false

    init(bindings: Set<String>, decoderBindings: Set<String>) {
        self.bindings = bindings
        self.decoderBindings = decoderBindings
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let input = structuredDocumentInput(
            in: node,
            decoderBindings: decoderBindings
        ), let reference = input.as(DeclReferenceExprSyntax.self),
           bindings.contains(reference.baseName.text) else {
            return .visitChildren
        }
        found = true
        return .skipChildren
    }
}

private let structuredDecoderTypes: Set<String> = [
    "JSONDecoder", "PropertyListDecoder", "YAMLDecoder",
]

private func structuredDocumentInput(
    in call: FunctionCallExprSyntax,
    decoderBindings: Set<String>
) -> ExprSyntax? {
    guard let member = call.calledExpression.as(MemberAccessExprSyntax.self) else {
        return nil
    }
    let method = member.declName.baseName.text
    let label: String
    switch method {
    case "decode" where isStructuredDecoderBase(member.base, bindings: decoderBindings):
        label = "from"
    case "jsonObject" where isNamedBase(member.base, "JSONSerialization"):
        label = "with"
    case "propertyList" where isNamedBase(member.base, "PropertyListSerialization"):
        label = "from"
    case "load" where isNamedBase(member.base, "Yams"):
        label = "yaml"
    default:
        return nil
    }
    return call.arguments.first(where: { $0.label?.text == label })?.expression
}

private func isStructuredDecoderBase(_ base: ExprSyntax?, bindings: Set<String>) -> Bool {
    if let reference = base?.as(DeclReferenceExprSyntax.self) {
        return bindings.contains(reference.baseName.text)
    }
    guard let initializer = base?.as(FunctionCallExprSyntax.self) else { return false }
    return structuredDecoderTypes.contains(typeName(of: initializer.calledExpression) ?? "")
}

private func isStructuredDecoderInitializer(_ expression: ExprSyntax) -> Bool {
    let unwrapped = unwrapTry(expression)
    guard let call = unwrapped.as(FunctionCallExprSyntax.self) else { return false }
    return structuredDecoderTypes.contains(typeName(of: call.calledExpression) ?? "")
}

private func isNamedBase(_ base: ExprSyntax?, _ name: String) -> Bool {
    guard let base else { return false }
    return typeName(of: base) == name
}

private func eagerDocumentRead(in expression: ExprSyntax) -> EagerDocumentRead? {
    let unwrapped = unwrapTry(expression)
    guard let call = unwrapped.as(FunctionCallExprSyntax.self),
          let firstArgument = call.arguments.first,
          let type = typeName(of: call.calledExpression) else {
        return nil
    }
    if type == "Data", firstArgument.label?.text == "contentsOf" {
        return EagerDocumentRead(binding: nil, call: call, kind: "Data")
    }
    if type == "String",
       ["contentsOf", "contentsOfFile"].contains(firstArgument.label?.text ?? "") {
        return EagerDocumentRead(binding: nil, call: call, kind: "String")
    }
    return nil
}

private func unwrapTry(_ expression: ExprSyntax) -> ExprSyntax {
    expression.as(TryExprSyntax.self)?.expression ?? expression
}

private func typeName(of expression: ExprSyntax) -> String? {
    if let reference = expression.as(DeclReferenceExprSyntax.self) {
        return reference.baseName.text
    }
    return expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
}
