import Foundation
import SwiftSyntax

/// Computes one exact McCabe-style cyclomatic complexity value per callable.
///
/// Complexity starts at one and increases for each `if`, `guard`, loop,
/// non-default switch label, `catch`, ternary expression, and `&&`/`||`
/// operator in the callable body. Nested declared callables are measured
/// separately; closure bodies are excluded from their enclosing callable.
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
            excludeTestFunctions: configuration.parameter("excludeTestFunctions", defaultValue: true)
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
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        maximum: Int,
        severity: DiagnosticSeverity,
        checkAccessors: Bool,
        checkInitializers: Bool,
        excludeTestFunctions: Bool
    ) {
        self.sourceFile = sourceFile
        self.maximum = maximum
        self.severity = severity
        self.checkAccessors = checkAccessors
        self.checkInitializers = checkInitializers
        self.excludeTestFunctions = excludeTestFunctions
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body, !shouldSkip(name: node.name.text) {
            record(body: body, name: node.name.text, construct: "func \(node.name.text)", at: node)
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkInitializers, let body = node.body {
            record(body: body, name: "init", construct: "init", at: node)
        }
        return .visitChildren
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkInitializers, let body = node.body {
            record(body: body, name: "deinit", construct: "deinit", at: node)
        }
        return .visitChildren
    }

    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkAccessors, let body = node.body {
            let name = "\(node.accessorSpecifier.text) accessor"
            record(body: body, name: name, construct: name, at: node)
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
        at declaration: some SyntaxProtocol
    ) {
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
            .addSupportingContext(key: "complexity", value: String(analyzer.complexity))
            .addSupportingContext(key: "maximum", value: String(maximum))
            .build()
        )
    }
}

private final class CallableCyclomaticAnalyzer: SyntaxVisitor {
    private(set) var complexity = 1

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        complexity += 1
        return .visitChildren
    }

    override func visit(_ node: GuardStmtSyntax) -> SyntaxVisitorContinueKind {
        complexity += 1
        return .visitChildren
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        complexity += 1
        return .visitChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        complexity += 1
        return .visitChildren
    }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        complexity += 1
        return .visitChildren
    }

    override func visit(_ node: SwitchCaseLabelSyntax) -> SyntaxVisitorContinueKind {
        complexity += 1
        return .visitChildren
    }

    override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        complexity += 1
        return .visitChildren
    }

    override func visit(_ node: TernaryExprSyntax) -> SyntaxVisitorContinueKind {
        complexity += 1
        return .visitChildren
    }

    override func visit(_ node: BinaryOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if node.operator.text == "&&" || node.operator.text == "||" {
            complexity += 1
        }
        return .visitChildren
    }
}
