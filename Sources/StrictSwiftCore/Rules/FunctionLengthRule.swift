import Foundation
import SwiftSyntax

/// Enforces the exact physical source-line span of each configured callable.
/// The span starts at the declaration's first token and ends at its closing
/// brace; comments and blank lines therefore count consistently.
public final class FunctionLengthRule: Rule {
    public var id: String { "function-length" }
    public var name: String { "Function Length" }
    public var description: String { "Enforces an exact physical source-line span for each callable" }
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

        let collector = FunctionLengthCollector(
            sourceFile: sourceFile,
            maximum: configuration.parameter("maxFunctionLength", defaultValue: 50),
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

private final class FunctionLengthCollector: SyntaxVisitor {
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
            record(node, body: body, name: node.name.text, construct: "func \(node.name.text)")
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkInitializers, let body = node.body {
            record(node, body: body, name: "init", construct: "init")
        }
        return .visitChildren
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkInitializers, let body = node.body {
            record(node, body: body, name: "deinit", construct: "deinit")
        }
        return .visitChildren
    }

    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkAccessors, let body = node.body {
            let name = "\(node.accessorSpecifier.text) accessor"
            record(node, body: body, name: name, construct: name)
        }
        return .visitChildren
    }

    private func shouldSkip(name: String) -> Bool {
        excludeTestFunctions &&
            sourceFile.sourceRole == .test &&
            name.lowercased().hasPrefix("test")
    }

    private func record(
        _ node: some SyntaxProtocol,
        body: CodeBlockSyntax,
        name: String,
        construct: String
    ) {
        let start = sourceFile.location(of: node)
        // `endPosition` includes trailing trivia owned by the declaration. The
        // metric ends at the final token (normally the closing brace), so blank
        // lines and comments following the callable cannot inflate its span.
        let end = sourceFile.location(for: node.endPositionBeforeTrailingTrivia)
        let lineCount = max(1, end.line - start.line + 1)
        guard lineCount > maximum else { return }

        violations.append(
            ViolationBuilder(
                ruleId: "function-length",
                category: .complexity,
                location: start
            )
            .message("Callable '\(name)' spans \(lineCount) physical lines, exceeding maximum \(maximum)")
            .suggestFix("Extract cohesive work into smaller callables")
            .severity(severity)
            .matchedConstruct(construct)
            .stableIdentityKey(
                CallableFindingIdentity.key(for: node, body: body, sourceFile: sourceFile)
            )
            .addSupportingContext(key: "lineCount", value: String(lineCount))
            .addSupportingContext(key: "maximum", value: String(maximum))
            .build()
        )
    }
}
