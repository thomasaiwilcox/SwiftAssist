import Foundation
import SwiftSyntax

/// Enforces an exact physical source-line limit for one file.
public final class FileLengthRule: Rule {
    public let id = "file-length"
    public let name = "File Length"
    public let description = "Enforces an exact physical source-line limit per file"
    public let category: RuleCategory = .complexity
    public let defaultSeverity: DiagnosticSeverity = .warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(
        _ sourceFile: SourceFile,
        in context: AnalysisContext
    ) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else {
            return []
        }
        if configuration.parameter("excludeGenerated", defaultValue: true),
           sourceFile.url.lastPathComponent.hasSuffix(".generated.swift") {
            return []
        }

        let maximum = configuration.parameter("maxFileLength", defaultValue: 400)
        let source = sourceFile.source()
        let lineBreakCount = source.utf8.reduce(into: 0) { count, byte in
            if byte == 0x0A { count += 1 }
        }
        let lineCount = source.isEmpty || source.utf8.last == 0x0A
            ? lineBreakCount
            : lineBreakCount + 1
        guard lineCount > maximum else { return [] }
        let excessLineCount = lineCount - maximum

        return [
            ViolationBuilder(
                ruleId: id,
                category: category,
                location: Location(file: sourceFile.url, line: 1, column: 1)
            )
            .message(
                "File spans \(lineCount) physical lines, exceeding maximum \(maximum)"
            )
            .suggestFix(
                "Split only at a cohesive ownership boundary; otherwise review the configured limit"
            )
            .severity(configuration.severity)
            .matchedConstruct(sourceFile.url.lastPathComponent)
            .stableIdentityKey("file-length")
            .addSupportingContext(key: "lineCount", value: String(lineCount))
            .addSupportingContext(key: "maximum", value: String(maximum))
            .addSupportingContext(key: "excessLineCount", value: String(excessLineCount))
            .build()
        ]
    }
}

/// Enforces an exact declared-parameter limit for concrete functions and initializers.
public final class ParameterCountRule: Rule {
    public let id = "parameter-count"
    public let name = "Parameter Count"
    public let description = "Enforces an exact declared-parameter limit per callable"
    public let category: RuleCategory = .complexity
    public let defaultSeverity: DiagnosticSeverity = .warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(
        _ sourceFile: SourceFile,
        in context: AnalysisContext
    ) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else {
            return []
        }

        let collector = ParameterCountCollector(
            sourceFile: sourceFile,
            maximum: configuration.parameter("maxParameterCount", defaultValue: 5),
            severity: configuration.severity,
            checkInitializers: configuration.parameter("checkInitializers", defaultValue: true),
            excludeTestFunctions: configuration.parameter(
                "excludeTestFunctions",
                defaultValue: true
            )
        )
        collector.walk(sourceFile.tree)
        return collector.violations
    }
}

private final class ParameterCountCollector: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let maximum: Int
    private let severity: DiagnosticSeverity
    private let checkInitializers: Bool
    private let excludeTestFunctions: Bool
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        maximum: Int,
        severity: DiagnosticSeverity,
        checkInitializers: Bool,
        excludeTestFunctions: Bool
    ) {
        self.sourceFile = sourceFile
        self.maximum = maximum
        self.severity = severity
        self.checkInitializers = checkInitializers
        self.excludeTestFunctions = excludeTestFunctions
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let body = node.body, !shouldSkip(name: node.name.text) {
            record(
                declaration: node,
                body: body,
                count: node.signature.parameterClause.parameters.count,
                name: node.name.text,
                construct: "func \(node.name.text)"
            )
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        if checkInitializers, let body = node.body {
            record(
                declaration: node,
                body: body,
                count: node.signature.parameterClause.parameters.count,
                name: "init",
                construct: "init"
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
        declaration: some SyntaxProtocol,
        body: CodeBlockSyntax,
        count: Int,
        name: String,
        construct: String
    ) {
        guard count > maximum else { return }
        violations.append(
            ViolationBuilder(
                ruleId: "parameter-count",
                category: .complexity,
                location: sourceFile.location(of: declaration)
            )
            .message(
                "Callable '\(name)' declares \(count) parameters, exceeding maximum \(maximum)"
            )
            .suggestFix("Group parameters only when they form one cohesive value")
            .severity(severity)
            .matchedConstruct(construct)
            .stableIdentityKey(
                CallableFindingIdentity.key(
                    for: declaration,
                    body: body,
                    sourceFile: sourceFile
                )
            )
            .addSupportingContext(key: "parameterCount", value: String(count))
            .addSupportingContext(key: "maximum", value: String(maximum))
            .build()
        )
    }
}
