import Foundation
import SwiftSyntax

/// Computes one exact McCabe-style cyclomatic complexity value per callable.
///
/// Complexity starts at one and increases for each `if`, `guard`, loop,
/// non-default switch label, `catch`, ternary expression, and `&&`/`||`
/// operator in the callable body. Nested declared callables are measured
/// separately; closure bodies are excluded from their enclosing callable.
/// Compiler-exhaustive functions containing only a switch mapping can be
/// ignored without weakening the switch into a lookup table.
public final class CyclomaticComplexityRule: Rule {
    public var id: String { "cyclomatic-complexity" }
    public var name: String { "Cyclomatic Complexity" }
    public var description: String { "Enforces an exact per-callable cyclomatic complexity limit" }
    public var category: RuleCategory { .complexity }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else {
            return []
        }

        let excludeGenerated = configuration.parameter("excludeGenerated", defaultValue: true)
        if excludeGenerated && sourceFile.url.lastPathComponent.hasSuffix(".generated.swift") {
            return []
        }

        let collector = CyclomaticCallableCollector(
            sourceFile: sourceFile,
            maximum: configuration.parameter("maxComplexity", defaultValue: 10),
            severity: configuration.severity,
            checkAccessors: configuration.parameter("checkAccessors", defaultValue: false),
            checkInitializers: configuration.parameter("checkInitializers", defaultValue: true),
            excludeTestFunctions: configuration.parameter("excludeTestFunctions", defaultValue: true),
            ignoreSingleSwitchMappings: configuration.parameter(
                "ignoreSingleSwitchMappings",
                defaultValue: true
            )
        )
        collector.walk(sourceFile.tree)
        return collector.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private final class CyclomaticCallableCollector: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let maximum: Int
    private let severity: DiagnosticSeverity
    private let checkAccessors: Bool
    private let checkInitializers: Bool
    private let excludeTestFunctions: Bool
    private let ignoreSingleSwitchMappings: Bool
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        maximum: Int,
        severity: DiagnosticSeverity,
        checkAccessors: Bool,
        checkInitializers: Bool,
        excludeTestFunctions: Bool,
        ignoreSingleSwitchMappings: Bool
    ) {
        self.sourceFile = sourceFile
        self.maximum = maximum
        self.severity = severity
        self.checkAccessors = checkAccessors
        self.checkInitializers = checkInitializers
        self.excludeTestFunctions = excludeTestFunctions
        self.ignoreSingleSwitchMappings = ignoreSingleSwitchMappings
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body, !shouldSkip(name: node.name.text) {
            let returnType = node.signature.returnClause?.type.trimmedDescription
            let returnsValue = returnType != nil && returnType != "Void" && returnType != "()"
            record(
                body: body,
                name: node.name.text,
                construct: "func \(node.name.text)",
                allowsSingleSwitchMapping: returnsValue,
                at: node
            )
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkInitializers, let body = node.body {
            record(
                body: body,
                name: "init",
                construct: "init",
                allowsSingleSwitchMapping: false,
                at: node
            )
        }
        return .visitChildren
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkInitializers, let body = node.body {
            record(
                body: body,
                name: "deinit",
                construct: "deinit",
                allowsSingleSwitchMapping: false,
                at: node
            )
        }
        return .visitChildren
    }

    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkAccessors, let body = node.body {
            let name = "\(node.accessorSpecifier.text) accessor"
            record(
                body: body,
                name: name,
                construct: name,
                allowsSingleSwitchMapping: false,
                at: node
            )
        }
        return .visitChildren
    }

    private func shouldSkip(name: String) -> Bool {
        excludeTestFunctions &&
            sourceFile.sourceRole == .test &&
            name.lowercased().hasPrefix("test")
    }

    private func record(
        body: CodeBlockSyntax,
        name: String,
        construct: String,
        allowsSingleSwitchMapping: Bool,
        at declaration: some SyntaxProtocol
    ) {
        if ignoreSingleSwitchMappings,
           allowsSingleSwitchMapping,
           SingleSwitchMappingRecognizer.matches(body) {
            return
        }
        let analyzer = CallableCyclomaticAnalyzer()
        analyzer.walk(body)
        guard analyzer.complexity > maximum else { return }

        violations.append(
            ViolationBuilder(
                ruleId: "cyclomatic-complexity",
                category: .complexity,
                location: sourceFile.location(of: declaration)
            )
            .message("Callable '\(name)' has cyclomatic complexity \(analyzer.complexity), exceeding maximum \(maximum)")
            .suggestFix("Reduce the number of independent control-flow paths")
            .severity(severity)
            .matchedConstruct(construct)
            .stableIdentityKey(
                CallableFindingIdentity.key(
                    for: declaration,
                    body: body,
                    sourceFile: sourceFile
                )
            )
            .addSupportingContext(key: "complexity", value: String(analyzer.complexity))
            .addSupportingContext(key: "decisionBreakdown", value: analyzer.decisionBreakdown)
            .addSupportingContext(key: "maximum", value: String(maximum))
            .build()
        )
    }
}

/// Recognizes the narrow declarative shape where cyclomatic complexity is a
/// poor maintenance signal: a callable whose entire body is one switch and
/// every case produces exactly one value. Keeping the switch preserves the
/// compiler's exhaustiveness checking.
private enum SingleSwitchMappingRecognizer {
    static func matches(_ body: CodeBlockSyntax) -> Bool {
        guard body.statements.count == 1,
              let statement = body.statements.first,
              let switchExpression = switchExpression(in: statement.item),
              !switchExpression.cases.isEmpty else {
            return false
        }

        return switchExpression.cases.allSatisfy { element in
            guard let switchCase = element.as(SwitchCaseSyntax.self),
                  switchCase.statements.count == 1,
                  let result = switchCase.statements.first else {
                return false
            }
            return result.item.is(ReturnStmtSyntax.self) ||
                result.item.is(ExpressionStmtSyntax.self) ||
                result.item.as(ExprSyntax.self) != nil
        }
    }

    private static func switchExpression(
        in item: CodeBlockItemSyntax.Item
    ) -> SwitchExprSyntax? {
        if let direct = item.as(SwitchExprSyntax.self) {
            return direct
        }
        return item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self)
    }
}

private final class CallableCyclomaticAnalyzer: SyntaxVisitor {
    private var ifCount = 0
    private var guardCount = 0
    private var loopCount = 0
    private var switchCaseCount = 0
    private var catchCount = 0
    private var ternaryCount = 0
    private var booleanOperatorCount = 0

    var complexity: Int {
        1 + ifCount + guardCount + loopCount + switchCaseCount + catchCount +
            ternaryCount + booleanOperatorCount
    }

    var decisionBreakdown: String {
        [
            ("if", ifCount),
            ("guard", guardCount),
            ("loop", loopCount),
            ("switch-case", switchCaseCount),
            ("catch", catchCount),
            ("ternary", ternaryCount),
            ("boolean", booleanOperatorCount),
        ]
        .filter { $0.1 > 0 }
        .map { "\($0.0)=\($0.1)" }
        .joined(separator: ",")
    }

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        ifCount += 1
        return .visitChildren
    }

    override func visit(_ node: GuardStmtSyntax) -> SyntaxVisitorContinueKind {
        guardCount += 1
        return .visitChildren
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        loopCount += 1
        return .visitChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        loopCount += 1
        return .visitChildren
    }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        loopCount += 1
        return .visitChildren
    }

    override func visit(_ node: SwitchCaseLabelSyntax) -> SyntaxVisitorContinueKind {
        switchCaseCount += 1
        return .visitChildren
    }

    override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        catchCount += 1
        return .visitChildren
    }

    override func visit(_ node: TernaryExprSyntax) -> SyntaxVisitorContinueKind {
        ternaryCount += 1
        return .visitChildren
    }

    // SwiftParser emits the unresolved form until operator folding/type
    // checking. Analysis runs on that syntax tree, so this is the form seen
    // for ordinary source ternaries.
    override func visit(_ node: UnresolvedTernaryExprSyntax) -> SyntaxVisitorContinueKind {
        ternaryCount += 1
        return .visitChildren
    }

    override func visit(_ node: BinaryOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.text == "&&" || node.operator.text == "||" {
            booleanOperatorCount += 1
        }
        return .visitChildren
    }
}
