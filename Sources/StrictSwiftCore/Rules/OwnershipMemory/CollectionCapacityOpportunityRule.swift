import Foundation
import SwiftSyntax

/// Finds a local empty collection that is populated once from a visible input
/// sequence. It reports the mechanically available bound; reserving remains a
/// policy decision because eager reservation can increase peak memory.
public final class CollectionCapacityOpportunityRule: Rule {
    public let id = "collection-capacity-opportunity"
    public let name = "Collection Capacity Opportunity"
    public let description = "Reports empty local collections populated from a visible sequence without an explicit capacity decision"
    public let category = RuleCategory.performance
    public let defaultSeverity = DiagnosticSeverity.info
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else { return [] }
        let visitor = CollectionCapacityVisitor(
            sourceFile: sourceFile,
            severity: configuration.severity
        )
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private final class CollectionCapacityVisitor: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let body = node.body else { return .skipChildren }
        let collector = CollectionCapacityFunctionCollector(
            sourceFile: sourceFile,
            severity: severity
        )
        collector.walk(body)
        violations.append(contentsOf: collector.violations)
        return .skipChildren
    }
}

private final class CollectionCapacityFunctionCollector: SyntaxAnyVisitor {
    private struct EmptyCollection {
        let location: Location
        let position: AbsolutePosition
    }

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private var emptyCollections: [String: EmptyCollection] = [:]
    private var reservedCollections = Set<String>()
    private var reportedCollections = Set<String>()
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  let initializer = binding.initializer?.value,
                  Self.isEmptyCollection(initializer) else { continue }
            emptyCollections[name] = EmptyCollection(
                location: sourceFile.location(of: binding),
                position: binding.positionAfterSkippingLeadingTrivia
            )
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "reserveCapacity",
              let base = member.base?.as(DeclReferenceExprSyntax.self) else {
            return .visitChildren
        }
        reservedCollections.insert(base.baseName.text)
        return .visitChildren
    }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        let mutationCollector = CollectionLoopMutationCollector()
        mutationCollector.walk(node.body)
        let sequence = node.sequence.trimmedDescription
        for name in mutationCollector.mutatedCollections.sorted() {
            guard let declaration = emptyCollections[name],
                  declaration.position < node.positionAfterSkippingLeadingTrivia,
                  !reservedCollections.contains(name),
                  reportedCollections.insert(name).inserted else { continue }
            violations.append(
                ViolationBuilder(ruleId: "collection-capacity-opportunity", category: .performance, location: sourceFile.location(of: node))
                    .message("Local collection '\(name)' is populated from '\(sequence)' without an explicit capacity decision; syntax exposes an upper-bound candidate but no allocation saving is measured")
                    .suggestFix("If the intended bound is exact or explicitly accepted, consider reserving it and verify retained peak capacity")
                    .severity(severity)
                    .addRelatedLocation(declaration.location)
                    .addContext(key: "collection", value: name)
                    .addContext(key: "candidate_bound", value: "\(sequence).count")
                    .addContext(key: "runtime_allocation_evidence", value: "unavailable")
                    .stableIdentityKey("\(name)|\(declaration.location.line)|\(sequence)")
                    .build()
            )
        }
        return .visitChildren
    }

    private static func isEmptyCollection(_ expression: ExprSyntax) -> Bool {
        if let array = expression.as(ArrayExprSyntax.self) { return array.elements.isEmpty }
        if let dictionary = expression.as(DictionaryExprSyntax.self) {
            if case .colon = dictionary.content { return true }
            return false
        }
        let value = expression.trimmedDescription.replacingOccurrences(of: " ", with: "")
        return value == "Array()" || value.hasPrefix("Array<") && value.hasSuffix(">()") ||
            value == "Dictionary()" || value.hasPrefix("Dictionary<") && value.hasSuffix(">()") ||
            value == "Set()" || value.hasPrefix("Set<") && value.hasSuffix(">()")
    }
}

private final class CollectionLoopMutationCollector: SyntaxAnyVisitor {
    private static let mutationMethods: Set<String> = [
        "append", "insert", "updateValue", "merge",
    ]
    private(set) var mutatedCollections = Set<String>()

    init() { super.init(viewMode: .sourceAccurate) }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              Self.mutationMethods.contains(member.declName.baseName.text),
              let reference = member.base?.as(DeclReferenceExprSyntax.self) else {
            return .visitChildren
        }
        mutatedCollections.insert(reference.baseName.text)
        return .visitChildren
    }
}
