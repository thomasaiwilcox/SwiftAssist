import Foundation
import SwiftSyntax

/// Counts `OptionalChainingExprSyntax` nodes in one postfix-expression chain.
/// Optional chains occurring in arguments, subscripts, closures, or strings are
/// separate constructs and are never combined by source-text searching.
public final class OptionalChainingDepthRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state.

    public static let version = "2.0.0"

    public var id: String { "optional-chaining-depth" }
    public var name: String { "Optional Chaining Depth" }
    public var description: String { "Enforces an exact optional-chaining depth per postfix expression" }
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

        let analyzer = OptionalChainingAnalyzer(
            sourceFile: sourceFile,
            severity: configuration.severity,
            maximum: configuration.parameter("maxDepth", defaultValue: 4)
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private final class OptionalChainingAnalyzer: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let maximum: Int
    private var reportedRoots = Set<String>()
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile, severity: DiagnosticSeverity, maximum: Int) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.maximum = maximum
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: OptionalChainingExprSyntax) -> SyntaxVisitorContinueKind {
        let root = postfixRoot(containing: Syntax(node))
        let identity = "\(root.position.utf8Offset):\(root.endPosition.utf8Offset)"
        guard reportedRoots.insert(identity).inserted,
              let expression = root.as(ExprSyntax.self) else {
            return .visitChildren
        }

        let depth = optionalDepth(in: expression)
        guard depth > maximum else { return .visitChildren }
        let location = sourceFile.location(for: root.positionAfterSkippingLeadingTrivia)
        violations.append(
            ViolationBuilder(
                ruleId: "optional-chaining-depth",
                category: .complexity,
                location: location
            )
            .message("Optional-chaining depth \(depth) exceeds maximum \(maximum)")
            .suggestFix("Use binding or an early exit to shorten the chain")
            .severity(severity)
            .matchedConstruct(root.trimmedDescription)
            .addSupportingContext(key: "depth", value: String(depth))
            .addSupportingContext(key: "maximum", value: String(maximum))
            .build()
        )
        return .visitChildren
    }

    private func postfixRoot(containing node: Syntax) -> Syntax {
        var current = node
        while let parent = current.parent {
            if let optional = parent.as(OptionalChainingExprSyntax.self),
               Syntax(optional.expression).id == current.id {
                current = parent
            } else if let member = parent.as(MemberAccessExprSyntax.self),
                      member.base.map({ Syntax($0).id == current.id }) == true {
                current = parent
            } else if let call = parent.as(FunctionCallExprSyntax.self),
                      Syntax(call.calledExpression).id == current.id {
                current = parent
            } else if let subscriptCall = parent.as(SubscriptCallExprSyntax.self),
                      Syntax(subscriptCall.calledExpression).id == current.id {
                current = parent
            } else if let force = parent.as(ForceUnwrapExprSyntax.self),
                      Syntax(force.expression).id == current.id {
                current = parent
            } else if let postfix = parent.as(PostfixOperatorExprSyntax.self),
                      Syntax(postfix.expression).id == current.id {
                current = parent
            } else if let specialization = parent.as(GenericSpecializationExprSyntax.self),
                      Syntax(specialization.expression).id == current.id {
                current = parent
            } else {
                break
            }
        }
        return current
    }

    private func optionalDepth(in expression: ExprSyntax) -> Int {
        if let optional = expression.as(OptionalChainingExprSyntax.self) {
            return 1 + optionalDepth(in: optional.expression)
        }
        if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base {
            return optionalDepth(in: base)
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return optionalDepth(in: call.calledExpression)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
            return optionalDepth(in: subscriptCall.calledExpression)
        }
        if let force = expression.as(ForceUnwrapExprSyntax.self) {
            return optionalDepth(in: force.expression)
        }
        if let postfix = expression.as(PostfixOperatorExprSyntax.self) {
            return optionalDepth(in: postfix.expression)
        }
        if let specialization = expression.as(GenericSpecializationExprSyntax.self) {
            return optionalDepth(in: specialization.expression)
        }
        return 0
    }
}
