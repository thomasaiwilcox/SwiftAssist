import SwiftSyntax

/// Reports syntax-proven local resource acquisition without visible cleanup or ownership transfer.
public final class ResourceLeakRule: Rule {
    public static let version = "1.1.0"
    public let id = "resource-leak"
    public let name = "Resource Lifetime Review"
    public let description =
        "Reports opened Foundation streams and Swift System file descriptors " +
        "without visible cleanup or ownership transfer"
    public let category = RuleCategory.safety
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else { return [] }

        let visitor = ResourceLeakVisitor(
            sourceFile: sourceFile,
            severity: configuration.severity,
            importedModules: Set(sourceFile.imports.map(\.moduleName))
        )
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private enum LocalResourceKind: String {
    case fileDescriptor = "Swift System file descriptor"
    case inputStream = "Foundation input stream"
    case outputStream = "Foundation output stream"

    var requiresExplicitOpen: Bool {
        self != .fileDescriptor
    }

    func cleanupStatement(for variable: String) -> String {
        switch self {
        case .fileDescriptor:
            "try? \(variable).close()"
        case .inputStream, .outputStream:
            "\(variable).close()"
        }
    }
}

private struct LocalResourceAcquisition {
    let kind: LocalResourceKind
    let evidence: String
}

private final class ResourceLeakVisitor: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let importedModules: Set<String>
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        importedModules: Set<String>
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.importedModules = importedModules
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        analyze(node)
        return .visitChildren
    }

    private func analyze(_ block: CodeBlockSyntax) {
        let statements = Array(block.statements)
        for (statementIndex, statement) in statements.enumerated() {
            guard let declaration = statement.item.as(VariableDeclSyntax.self) else { continue }
            for binding in declaration.bindings {
                guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self),
                      let initializer = binding.initializer?.value,
                      let acquisition = acquisition(from: initializer) else { continue }

                let variable = identifier.identifier.text
                let usage = ResourceUsageVisitor(variable: variable)
                for remainingStatement in statements.dropFirst(statementIndex + 1) {
                    usage.walk(remainingStatement)
                }

                guard acquisition.kind.requiresExplicitOpen == false || usage.wasOpened,
                      !usage.wasCleanedUp,
                      !usage.ownershipWasTransferred else { continue }

                violations.append(
                    finding(
                        for: variable,
                        acquisition: acquisition,
                        declaration: declaration
                    )
                )
            }
        }
    }

    private func finding(
        for variable: String,
        acquisition: LocalResourceAcquisition,
        declaration: VariableDeclSyntax
    ) -> Violation {
        let cleanup = acquisition.kind.cleanupStatement(for: variable)
        var builder = ViolationBuilder(
            ruleId: "resource-leak",
            category: .safety,
            location: sourceFile.location(of: declaration)
        )
        .message(
            "Locally acquired \(acquisition.kind.rawValue) '\(variable)' has no visible " +
                "cleanup or ownership transfer in this lexical scope"
        )
        .suggestFix(
            "Review the lifetime and, when lexical ownership is intended, " +
                "add 'defer { \(cleanup) }' after acquisition"
        )
        .severity(severity)
        .matchedConstruct(declaration.trimmedDescription)
        .addSupportingContext(key: "resourceKind", value: acquisition.kind.rawValue)
        .addSupportingContext(key: "acquisition", value: acquisition.evidence)
        .addSupportingContext(key: "flowCoverage", value: "same lexical scope")
        .stableIdentityKey("\(variable)|\(acquisition.kind.rawValue)|\(acquisition.evidence)")

        let indentation = indentation(of: declaration)
        builder = builder.addStructuredFix(
            title: "Add lexical resource cleanup",
            kind: .refactor
        ) { fix in
            fix.addEdit(
                TextEdit.insert(
                    at: sourceFile.location(endOf: declaration),
                    text: "\n\(indentation)defer { \(cleanup) }"
                )
            )
            fix.setDescription("Review ownership, then close the locally owned resource on every lexical exit.")
        }
        return builder.build()
    }

    private func acquisition(from expression: ExprSyntax) -> LocalResourceAcquisition? {
        guard let call = Self.functionCall(in: expression),
              let path = Self.referencePath(of: call.calledExpression) else { return nil }

        if !importedModules.isDisjoint(with: ["System", "SystemPackage"]),
           path.suffix(2) == ["FileDescriptor", "open"] {
            return LocalResourceAcquisition(
                kind: .fileDescriptor,
                evidence: "FileDescriptor.open"
            )
        }
        guard importedModules.contains("Foundation") else { return nil }
        if path.last == "InputStream" || path.suffix(2) == ["InputStream", "init"] {
            return LocalResourceAcquisition(kind: .inputStream, evidence: "InputStream initializer")
        }
        if path.last == "OutputStream" || path.suffix(2) == ["OutputStream", "init"] {
            return LocalResourceAcquisition(kind: .outputStream, evidence: "OutputStream initializer")
        }
        if path.suffix(2) == ["OutputStream", "toMemory"] {
            return LocalResourceAcquisition(kind: .outputStream, evidence: "OutputStream.toMemory")
        }
        return nil
    }

    private static func functionCall(in expression: ExprSyntax) -> FunctionCallExprSyntax? {
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return call
        }
        if let expression = expression.as(TryExprSyntax.self) {
            return functionCall(in: expression.expression)
        }
        if let expression = expression.as(AwaitExprSyntax.self) {
            return functionCall(in: expression.expression)
        }
        if let expression = expression.as(ForceUnwrapExprSyntax.self) {
            return functionCall(in: expression.expression)
        }
        if let expression = expression.as(OptionalChainingExprSyntax.self) {
            return functionCall(in: expression.expression)
        }
        return nil
    }

    private static func referencePath(of expression: ExprSyntax) -> [String]? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return [reference.baseName.text]
        }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let base = member.base,
              var path = referencePath(of: base) else { return nil }
        path.append(member.declName.baseName.text)
        return path
    }

    private func indentation(of node: some SyntaxProtocol) -> String {
        for piece in node.leadingTrivia.reversed() {
            switch piece {
            case .spaces(let count):
                return String(repeating: " ", count: count)
            case .tabs(let count):
                return String(repeating: "\t", count: count)
            default:
                continue
            }
        }
        return ""
    }
}

private final class ResourceUsageVisitor: SyntaxAnyVisitor {
    private let variable: String
    private(set) var wasOpened = false
    private(set) var wasCleanedUp = false
    private(set) var ownershipWasTransferred = false

    init(variable: String) {
        self.variable = variable
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self),
           receiverName(member.base) == variable {
            switch member.declName.baseName.text {
            case "open":
                wasOpened = true
            case "close", "closeFile":
                wasCleanedUp = true
            default:
                break
            }
            return .visitChildren
        }

        if node.arguments.contains(where: { rootIdentifier($0.expression) == variable }) {
            // Syntax cannot prove whether an arbitrary callee borrows or consumes the resource.
            ownershipWasTransferred = true
        }
        return .visitChildren
    }

    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
        if node.expression.map(rootIdentifier) == variable {
            ownershipWasTransferred = true
        }
        return .visitChildren
    }

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        if node.initializer.map({ rootIdentifier($0.value) }) == variable {
            ownershipWasTransferred = true
        }
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.is(AssignmentExprSyntax.self),
           rootIdentifier(node.rightOperand) == variable {
            ownershipWasTransferred = true
        }
        return .visitChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        if let assignmentIndex = elements.firstIndex(where: { $0.is(AssignmentExprSyntax.self) }),
           elements.indices.contains(assignmentIndex + 1),
           rootIdentifier(elements[assignmentIndex + 1]) == variable {
            ownershipWasTransferred = true
        }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        if node.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == variable }) {
            ownershipWasTransferred = true
        }
        return .skipChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if node.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == variable }) {
            ownershipWasTransferred = true
        }
        return .skipChildren
    }

    private func receiverName(_ expression: ExprSyntax?) -> String? {
        expression.flatMap(rootIdentifier)
    }

    private func rootIdentifier(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text
        }
        if let expression = expression.as(OptionalChainingExprSyntax.self) {
            return rootIdentifier(expression.expression)
        }
        if let expression = expression.as(ForceUnwrapExprSyntax.self) {
            return rootIdentifier(expression.expression)
        }
        if let expression = expression.as(TryExprSyntax.self) {
            return rootIdentifier(expression.expression)
        }
        if let expression = expression.as(AwaitExprSyntax.self) {
            return rootIdentifier(expression.expression)
        }
        return nil
    }
}
