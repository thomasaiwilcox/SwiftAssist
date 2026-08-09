import Foundation
import SwiftSyntax

struct TestMutationCandidate {
    let operatorID: String
    let path: String
    let line: Int
    let startOffset: Int
    let endOffset: Int
    let original: String
    let replacement: String
}

enum TestMutationCandidateFinder {
    static func candidates(
        root: URL,
        paths: [String],
        selectedOperators: Set<String>
    ) throws -> [TestMutationCandidate] {
        var result: [TestMutationCandidate] = []
        for path in paths.sorted() {
            let file = try SourceFile(url: root.appendingPathComponent(path))
            let collector = MutationShapeCollector(selectedOperators: selectedOperators)
            collector.walk(file.tree)
            for site in collector.sites {
                let location = file.cachedLocationConverter.location(
                    for: AbsolutePosition(utf8Offset: site.startOffset)
                )
                result.append(TestMutationCandidate(
                    operatorID: site.operatorID,
                    path: path,
                    line: location.line,
                    startOffset: site.startOffset,
                    endOffset: site.endOffset,
                    original: site.original,
                    replacement: site.replacement
                ))
            }
        }
        return result.sorted {
            ($0.path, $0.line, $0.startOffset, $0.operatorID) <
                ($1.path, $1.line, $1.startOffset, $1.operatorID)
        }
    }
}

struct MutationShapeSite {
    let operatorID: String
    let startOffset: Int
    let endOffset: Int
    let original: String
    let replacement: String
}

/// Collects only explicitly supported SwiftSyntax shapes. There is deliberately
/// no source-text or regular-expression fallback for structural operators.
final class MutationShapeCollector: SyntaxVisitor {
    let selectedOperators: Set<String>
    var sites: [MutationShapeSite] = []

    init(selectedOperators: Set<String>) {
        self.selectedOperators = selectedOperators
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: BooleanLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        guard selectedOperators.contains("boolean-literal") else { return .visitChildren }
        let original = node.literal.text
        guard original == "true" || original == "false" else { return .visitChildren }
        append("boolean-literal", syntax: Syntax(node), replacement: original == "true" ? "false" : "true")
        return .skipChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        if selectedOperators.contains("comparison-boundary"),
           let binary = node.operator.as(BinaryOperatorExprSyntax.self),
           let replacement = Self.comparisonReplacement(for: binary.operator) {
            append("comparison-boundary", syntax: Syntax(binary.operator), replacement: replacement)
        }
        if selectedOperators.contains("state-transition"),
           node.operator.as(AssignmentExprSyntax.self) != nil,
           isStandaloneExpression(Syntax(node)) {
            append("state-transition", syntax: Syntax(node), replacement: "()")
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        if selectedOperators.contains("comparison-boundary") {
            for element in elements {
                guard let binary = element.as(BinaryOperatorExprSyntax.self),
                      let replacement = Self.comparisonReplacement(for: binary.operator) else {
                    continue
                }
                append("comparison-boundary", syntax: Syntax(binary.operator), replacement: replacement)
            }
        }
        if selectedOperators.contains("state-transition"),
           elements.contains(where: { $0.is(AssignmentExprSyntax.self) }),
           isStandaloneExpression(Syntax(node)) {
            append("state-transition", syntax: Syntax(node), replacement: "()")
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard selectedOperators.contains("emitted-event"),
              isStandaloneExpression(Syntax(node)) else { return .visitChildren }
        let callee = node.calledExpression.trimmedDescription
        let leaf = callee.split(separator: ".").last.map(String.init) ?? callee
        guard ["emit", "send", "yield"].contains(leaf) else { return .visitChildren }
        append("emitted-event", syntax: Syntax(node), replacement: "()")
        return .skipChildren
    }

    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
        guard let expression = node.expression else { return .visitChildren }
        if selectedOperators.contains("empty-collection-return"),
           let array = expression.as(ArrayExprSyntax.self), !array.elements.isEmpty {
            append("empty-collection-return", syntax: Syntax(expression), replacement: "[]")
            return .skipChildren
        }
        if selectedOperators.contains("nil-optional-return"),
           let call = expression.as(FunctionCallExprSyntax.self) {
            let callee = call.calledExpression.trimmedDescription
            if callee == "Optional.some" || callee == ".some" || callee.hasSuffix(".some") {
                append("nil-optional-return", syntax: Syntax(expression), replacement: "nil")
                return .skipChildren
            }
        }
        return .visitChildren
    }

    private static func comparisonReplacement(for token: TokenSyntax) -> String? {
        switch token.text {
        case ">": return ">="
        case ">=": return ">"
        case "<": return "<="
        case "<=": return "<"
        default: return nil
        }
    }

    private func isStandaloneExpression(_ syntax: Syntax) -> Bool {
        var current = syntax.parent
        while let value = current {
            if value.is(CodeBlockItemSyntax.self) { return true }
            if value.is(ReturnStmtSyntax.self) || value.is(ConditionElementSyntax.self) ||
                value.is(FunctionCallExprSyntax.self) || value.is(InfixOperatorExprSyntax.self) {
                return false
            }
            current = value.parent
        }
        return false
    }

    private func append(_ operatorID: String, syntax: Syntax, replacement: String) {
        let start = syntax.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = syntax.endPositionBeforeTrailingTrivia.utf8Offset
        sites.append(MutationShapeSite(
            operatorID: operatorID,
            startOffset: start,
            endOffset: end,
            original: syntax.trimmedDescription,
            replacement: replacement
        ))
    }
}
