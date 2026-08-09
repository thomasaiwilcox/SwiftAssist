import Foundation
import SwiftSyntax

/// Reports standard-library container construction in explicitly marked hot loops.
public final class ContainerInLoopRule: Rule {
    public var id: String { "container-in-loop" }
    public var name: String { "Container Allocation in Loop" }
    public var description: String {
        "Reports non-empty standard-library container construction inside explicitly performance-critical loops"
    }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let analyzer = ContainerInLoopAnalyzer(
            sourceFile: sourceFile,
            severity: ruleConfig.severity,
            requireHotPathAnnotation: ruleConfig.parameter(
                "requireHotPathAnnotation",
                defaultValue: true
            ),
            annotationTracker: context.annotationTracker()
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private final class ContainerInLoopAnalyzer: SyntaxAnyVisitor {
    private enum ContainerType: String {
        case array = "Array"
        case dictionary = "Dictionary"
        case set = "Set"
    }

    private static let containerNames: Set<String> = [
        ContainerType.array.rawValue,
        ContainerType.dictionary.rawValue,
        ContainerType.set.rawValue,
    ]

    private static let shadowingSymbolKinds: Set<SymbolKind> = [
        .class, .struct, .enum, .actor, .function, .variable, .typeAlias,
    ]

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let requireHotPathAnnotation: Bool
    private let annotationTracker: AnnotationScopeTracker
    private let shadowedContainerNames: Set<String>
    private var loopDepth = 0

    var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        requireHotPathAnnotation: Bool,
        annotationTracker: AnnotationScopeTracker
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.requireHotPathAnnotation = requireHotPathAnnotation
        self.annotationTracker = annotationTracker
        self.shadowedContainerNames = Set(sourceFile.symbols.compactMap { symbol in
            guard Self.shadowingSymbolKinds.contains(symbol.kind),
                  Self.containerNames.contains(symbol.name) else {
                return nil
            }
            return symbol.name
        })
        super.init(viewMode: .sourceAccurate)
    }

    // A for-loop sequence is evaluated once for that loop. Walking it before
    // entering the loop still lets an enclosing loop account for a nested
    // sequence without misclassifying a top-level sequence as repeated work.
    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        walk(node.sequence)
        loopDepth += 1
        walk(node.pattern)
        if let whereClause = node.whereClause {
            walk(whereClause)
        }
        walk(node.body)
        loopDepth -= 1
        return .skipChildren
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        loopDepth += 1
        return .visitChildren
    }

    override func visitPost(_ node: WhileStmtSyntax) {
        loopDepth -= 1
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        loopDepth += 1
        return .visitChildren
    }

    override func visitPost(_ node: RepeatStmtSyntax) {
        loopDepth -= 1
    }

    // A closure or local function written inside a loop is not proof that its
    // body executes on every iteration. Analyze loops inside ordinary nested
    // scopes, but do not inherit an enclosing loop through a deferred body.
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        loopDepth > 0 ? .skipChildren : .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        loopDepth > 0 ? .skipChildren : .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard loopDepth > 0,
              !node.arguments.isEmpty,
              let containerType = standardContainerType(for: node.calledExpression),
              shouldReport(node.positionAfterSkippingLeadingTrivia) else {
            return .visitChildren
        }

        appendViolation(containerType: containerType, node: node, construction: "construction")
        return .visitChildren
    }

    override func visit(_ node: ArrayExprSyntax) -> SyntaxVisitorContinueKind {
        guard loopDepth > 0,
              !node.elements.isEmpty,
              !isCalledExpression(node),
              shouldReport(node.positionAfterSkippingLeadingTrivia) else {
            return .visitChildren
        }

        appendViolation(containerType: .array, node: node, construction: "literal")
        return .visitChildren
    }

    override func visit(_ node: DictionaryExprSyntax) -> SyntaxVisitorContinueKind {
        guard loopDepth > 0,
              node.content.as(DictionaryElementListSyntax.self)?.isEmpty == false,
              !isCalledExpression(node),
              shouldReport(node.positionAfterSkippingLeadingTrivia) else {
            return .visitChildren
        }

        appendViolation(containerType: .dictionary, node: node, construction: "literal")
        return .visitChildren
    }

    private func shouldReport(_ position: AbsolutePosition) -> Bool {
        guard requireHotPathAnnotation else { return true }
        let line = sourceFile.location(for: position).line
        return annotationTracker.isInScope(
            annotation: .performanceCritical,
            file: sourceFile.url,
            line: line
        ) || annotationTracker.isInScope(
            annotation: .hotPath,
            file: sourceFile.url,
            line: line
        )
    }

    private func standardContainerType(for expression: ExprSyntax) -> ContainerType? {
        var spelling = expression.trimmedDescription
        let isSwiftQualified = spelling.hasPrefix("Swift.")
        if isSwiftQualified {
            spelling.removeFirst("Swift.".count)
        } else if spelling.contains(".") {
            return nil
        }

        if spelling.first == "[", spelling.last == "]" {
            return spelling.contains(":") ? .dictionary : .array
        }

        for containerType in [ContainerType.array, .dictionary, .set] {
            let name = containerType.rawValue
            guard spelling == name ||
                    (spelling.hasPrefix(name + "<") && spelling.hasSuffix(">")) else {
                continue
            }
            if !isSwiftQualified && shadowedContainerNames.contains(name) {
                return nil
            }
            return containerType
        }
        return nil
    }

    private func isCalledExpression(_ node: some SyntaxProtocol) -> Bool {
        guard let call = node.parent?.as(FunctionCallExprSyntax.self) else { return false }
        return call.calledExpression.position == node.position
    }

    private func appendViolation(
        containerType: ContainerType,
        node: some SyntaxProtocol,
        construction: String
    ) {
        violations.append(
            ViolationBuilder(
                ruleId: "container-in-loop",
                category: .performance,
                location: sourceFile.location(of: node)
            )
            .message(
                "Non-empty '\(containerType.rawValue)' \(construction) inside an explicitly " +
                    "performance-critical loop may allocate backing storage repeatedly"
            )
            .severity(severity)
            .addContext(key: "container_type", value: containerType.rawValue)
            .addContext(key: "loop_depth", value: String(loopDepth))
            .addContext(key: "performance_scope", value: "explicit")
            .build()
        )
    }
}
