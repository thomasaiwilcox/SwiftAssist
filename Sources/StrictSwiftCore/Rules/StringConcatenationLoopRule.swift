import SwiftSyntax

/// Detects self-rebuilding String accumulation in loops.
/// SAFETY: @unchecked Sendable is safe because the rule is stateless and analyze() creates a fresh visitor.
public final class StringConcatenationLoopRule: Rule, @unchecked Sendable {
    public var id: String { "string-concatenation-loop" }
    public var name: String { "String Rebuilding in Loop" }
    public var description: String {
        "Detects syntactically proven String values rebuilt from their prior value inside potentially unbounded loops"
    }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard context.configuration.configuration(for: id, sourceFile: sourceFile).enabled else { return [] }

        let visitor = StringConcatenationVisitor(sourceFile: sourceFile)
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private final class StringConcatenationVisitor: SyntaxVisitor {
    private enum ValueKind {
        case string
        case other
        case unknown
    }

    private struct Scope {
        var values: [String: ValueKind] = [:]
    }

    private let sourceFile: SourceFile
    private var scopes = [Scope()]
    private var boundedLoops: [Bool] = []
    private(set) var violations: [Violation] = []

    private var isInsidePotentiallyUnboundedLoop: Bool {
        boundedLoops.contains(false)
    }

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    // MARK: - Lexical type evidence

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        pushScope()
        return .visitChildren
    }

    override func visitPost(_ node: CodeBlockSyntax) {
        popScope()
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        pushScope()
        record(parameters: node.signature.parameterClause.parameters)
        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        popScope()
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        pushScope()
        record(parameters: node.signature.parameterClause.parameters)
        return .visitChildren
    }

    override func visitPost(_ node: InitializerDeclSyntax) {
        popScope()
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        pushScope()
        if let parameterClause = node.signature?.parameterClause {
            if let shorthand = parameterClause.as(ClosureShorthandParameterListSyntax.self) {
                for parameter in shorthand {
                    record(parameter.name.text, as: .unknown)
                }
            } else if let explicit = parameterClause.as(ClosureParameterClauseSyntax.self) {
                for parameter in explicit.parameters {
                    let localName = parameter.secondName?.text ?? parameter.firstName.text
                    guard localName != "_" else { continue }
                    let kind = parameter.type.map {
                        isStringType($0.trimmedDescription) ? ValueKind.string : .other
                    } ?? .unknown
                    record(localName, as: kind)
                }
            }
        }
        return .visitChildren
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        popScope()
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else {
                continue
            }
            record(identifier, as: valueKind(for: binding))
        }
        return .visitChildren
    }

    // MARK: - Loop tracking

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        // The sequence is evaluated once and is not part of the repeated body.
        walk(node.sequence)
        pushScope()
        if let identifier = node.pattern.as(IdentifierPatternSyntax.self)?.identifier.text {
            record(identifier, as: .unknown)
        }
        boundedLoops.append(isStaticallySmall(node.sequence))
        walk(node.pattern)
        if let whereClause = node.whereClause {
            walk(whereClause)
        }
        walk(node.body)
        boundedLoops.removeLast()
        popScope()
        return .skipChildren
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        pushScope()
        boundedLoops.append(false)
        walk(node.conditions)
        walk(node.body)
        boundedLoops.removeLast()
        popScope()
        return .skipChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        pushScope()
        boundedLoops.append(false)
        walk(node.body)
        walk(node.condition)
        boundedLoops.removeLast()
        popScope()
        return .skipChildren
    }

    // MARK: - Rebuilding detection

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        guard isInsidePotentiallyUnboundedLoop else { return .visitChildren }

        let elements = Array(node.elements)
        guard elements.count >= 5,
              let target = elements[0].as(DeclReferenceExprSyntax.self),
              elements[1].is(AssignmentExprSyntax.self),
              let priorValue = elements[2].as(DeclReferenceExprSyntax.self),
              let plus = elements[3].as(BinaryOperatorExprSyntax.self),
              plus.operator.trimmedDescription == "+" else {
            return .visitChildren
        }

        let targetName = target.baseName.text
        guard targetName == priorValue.baseName.text,
              knownValueKind(for: targetName) == .string else {
            return .visitChildren
        }

        let violation = ViolationBuilder(
            ruleId: "string-concatenation-loop",
            category: .performance,
            location: sourceFile.location(of: elements[1])
        )
        .message("String '\(targetName)' is rebuilt from its prior value inside a loop")
        .suggestFix(
            "Mutate the String with append/append(contentsOf:), and reserve capacity only when a justified estimate is available"
        )
        .severity(.warning)
        .addSupportingContext(key: "accumulator", value: targetName)
        .addSupportingContext(key: "pattern", value: "self-rebuilding-plus-assignment")
        .build()
        violations.append(violation)
        return .visitChildren
    }

    // MARK: - Evidence helpers

    private func pushScope() {
        scopes.append(Scope())
    }

    private func popScope() {
        precondition(scopes.count > 1)
        scopes.removeLast()
    }

    private func record(_ name: String, as kind: ValueKind) {
        scopes[scopes.count - 1].values[name] = kind
    }

    private func knownValueKind(for name: String) -> ValueKind {
        for scope in scopes.reversed() {
            if let kind = scope.values[name] {
                return kind
            }
        }
        return .unknown
    }

    private func record(parameters: FunctionParameterListSyntax) {
        for parameter in parameters {
            let localName = parameter.secondName?.text ?? parameter.firstName.text
            guard localName != "_" else { continue }
            record(localName, as: isStringType(parameter.type.trimmedDescription) ? .string : .other)
        }
    }

    private func valueKind(for binding: PatternBindingSyntax) -> ValueKind {
        if let type = binding.typeAnnotation?.type.trimmedDescription {
            return isStringType(type) ? .string : .other
        }
        guard let value = binding.initializer?.value else { return .unknown }
        if value.is(StringLiteralExprSyntax.self) {
            return .string
        }
        if let call = value.as(FunctionCallExprSyntax.self) {
            let called = call.calledExpression.trimmedDescription
            if called == "String" || called == "Swift.String" {
                return .string
            }
        }
        if value.is(ArrayExprSyntax.self) || value.is(DictionaryExprSyntax.self) ||
            value.is(IntegerLiteralExprSyntax.self) || value.is(FloatLiteralExprSyntax.self) ||
            value.is(BooleanLiteralExprSyntax.self) {
            return .other
        }
        return .unknown
    }

    private func isStringType(_ spelling: String) -> Bool {
        let compact = spelling.replacingOccurrences(of: " ", with: "")
        return compact == "String" || compact == "Swift.String" ||
            compact == "inoutString" || compact == "inoutSwift.String"
    }

    private func isStaticallySmall(_ sequence: ExprSyntax) -> Bool {
        if let array = sequence.as(ArrayExprSyntax.self) {
            return array.elements.count <= 5
        }
        if let call = sequence.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.text == "prefix",
           let argument = call.arguments.first?.expression.as(IntegerLiteralExprSyntax.self),
           let count = Int(argument.literal.text) {
            return count <= 5
        }
        guard let range = sequence.as(SequenceExprSyntax.self) else { return false }
        let elements = Array(range.elements)
        guard elements.count == 3,
              let lowerLiteral = elements[0].as(IntegerLiteralExprSyntax.self),
              let rangeOperator = elements[1].as(BinaryOperatorExprSyntax.self),
              let upperLiteral = elements[2].as(IntegerLiteralExprSyntax.self),
              let lower = Int(lowerLiteral.literal.text),
              let upper = Int(upperLiteral.literal.text) else {
            return false
        }
        let count: Int
        switch rangeOperator.operator.trimmedDescription {
        case "..<":
            count = max(0, upper - lower)
        case "...":
            count = max(0, upper - lower + 1)
        default:
            return false
        }
        return count <= 5
    }
}
