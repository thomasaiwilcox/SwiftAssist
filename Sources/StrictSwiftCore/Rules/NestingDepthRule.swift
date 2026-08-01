import Foundation
import SwiftSyntax

/// Computes the exact maximum nesting of configured control-flow constructs
/// inside each callable. `guard` is excluded because its else body must exit;
/// an `else if` remains at the same depth as its preceding `if`.
public final class NestingDepthRule: Rule {
    public var id: String { "nesting-depth" }
    public var name: String { "Nesting Depth" }
    public var description: String { "Enforces an exact maximum control-flow nesting depth per callable" }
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

        let collector = NestingCallableCollector(
            sourceFile: sourceFile,
            maximum: configuration.parameter("maxNestingDepth", defaultValue: 5),
            severity: configuration.severity,
            excludeTestFunctions: configuration.parameter("excludeTestFunctions", defaultValue: true),
            countClosureNesting: configuration.parameter("countClosureNesting", defaultValue: false),
            countSwitchCases: configuration.parameter("countSwitchCases", defaultValue: false)
        )
        collector.walk(sourceFile.tree)
        return collector.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private final class NestingCallableCollector: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let maximum: Int
    private let severity: DiagnosticSeverity
    private let excludeTestFunctions: Bool
    private let countClosureNesting: Bool
    private let countSwitchCases: Bool
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        maximum: Int,
        severity: DiagnosticSeverity,
        excludeTestFunctions: Bool,
        countClosureNesting: Bool,
        countSwitchCases: Bool
    ) {
        self.sourceFile = sourceFile
        self.maximum = maximum
        self.severity = severity
        self.excludeTestFunctions = excludeTestFunctions
        self.countClosureNesting = countClosureNesting
        self.countSwitchCases = countSwitchCases
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body, !shouldSkip(name: node.name.text) {
            record(body: body, name: node.name.text, construct: "func \(node.name.text)", declaration: node)
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body {
            record(body: body, name: "init", construct: "init", declaration: node)
        }
        return .visitChildren
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body {
            record(body: body, name: "deinit", construct: "deinit", declaration: node)
        }
        return .visitChildren
    }

    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body {
            let name = "\(node.accessorSpecifier.text) accessor"
            record(body: body, name: name, construct: name, declaration: node)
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
        declaration: some SyntaxProtocol
    ) {
        let analyzer = CallableNestingAnalyzer(
            countClosureNesting: countClosureNesting,
            countSwitchCases: countSwitchCases
        )
        analyzer.walk(body)
        guard analyzer.maximumDepth > maximum else { return }

        let location = analyzer.deepestPosition.map { sourceFile.location(for: $0) }
            ?? sourceFile.location(of: declaration)
        violations.append(
            ViolationBuilder(
                ruleId: "nesting-depth",
                category: .complexity,
                location: location
            )
            .message("Callable '\(name)' reaches nesting depth \(analyzer.maximumDepth), exceeding maximum \(maximum)")
            .suggestFix("Use early exits or extract nested control flow")
            .severity(severity)
            .matchedConstruct(construct)
            .addSupportingContext(key: "depth", value: String(analyzer.maximumDepth))
            .addSupportingContext(key: "maximum", value: String(maximum))
            .build()
        )
    }
}

private final class CallableNestingAnalyzer: SyntaxVisitor {
    private let countClosureNesting: Bool
    private let countSwitchCases: Bool
    private var depth = 0
    private var ifEntryStack: [Bool] = []
    private var closureEntryStack: [Bool] = []
    private(set) var maximumDepth = 0
    private(set) var deepestPosition: AbsolutePosition?

    init(countClosureNesting: Bool, countSwitchCases: Bool) {
        self.countClosureNesting = countClosureNesting
        self.countSwitchCases = countSwitchCases
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        let isElseIf = node.parent?.is(IfExprSyntax.self) == true
        ifEntryStack.append(!isElseIf)
        if !isElseIf { enter(node) }
        return .visitChildren
    }

    override func visitPost(_ node: IfExprSyntax) {
        if ifEntryStack.popLast() == true { exit() }
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        enter(node)
        return .visitChildren
    }

    override func visitPost(_ node: WhileStmtSyntax) { exit() }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        enter(node)
        return .visitChildren
    }

    override func visitPost(_ node: RepeatStmtSyntax) { exit() }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        enter(node)
        return .visitChildren
    }

    override func visitPost(_ node: ForStmtSyntax) { exit() }

    override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind {
        enter(node)
        return .visitChildren
    }

    override func visitPost(_ node: SwitchExprSyntax) { exit() }

    override func visit(_ node: DoStmtSyntax) -> SyntaxVisitorContinueKind {
        enter(node)
        return .visitChildren
    }

    override func visitPost(_ node: DoStmtSyntax) { exit() }

    override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        enter(node)
        return .visitChildren
    }

    override func visitPost(_ node: CatchClauseSyntax) { exit() }

    override func visit(_ node: SwitchCaseSyntax) -> SyntaxVisitorContinueKind {
        if countSwitchCases { enter(node) }
        return .visitChildren
    }

    override func visitPost(_ node: SwitchCaseSyntax) {
        if countSwitchCases { exit() }
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        closureEntryStack.append(countClosureNesting)
        guard countClosureNesting else { return .skipChildren }
        enter(node)
        return .visitChildren
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        if closureEntryStack.popLast() == true { exit() }
    }

    private func enter(_ node: some SyntaxProtocol) {
        depth += 1
        if depth > maximumDepth {
            maximumDepth = depth
            deepestPosition = node.positionAfterSkippingLeadingTrivia
        }
    }

    private func exit() {
        depth -= 1
    }
}
