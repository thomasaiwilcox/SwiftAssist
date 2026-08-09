import Foundation
import SwiftParser
import SwiftSyntax

/// Detects force unwraps in Swift code
public final class ForceUnwrapRule: Rule {
    public var id: String { "force-unwrap" }
    public var name: String { "Force Unwrap" }
    public var description: String { "Detects force unwrapping of optional values" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        var violations: [Violation] = []
        let tree = sourceFile.tree

        // Visit the tree to find force unwrap expressions
        let visitor = ForceUnwrapVisitor(sourceFile: sourceFile)
        visitor.walk(tree)
        violations = visitor.violations

        return violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Syntax visitor that finds force unwrap expressions
private final class ForceUnwrapVisitor: SyntaxAnyVisitor {
    let sourceFile: SourceFile
    var violations: [Violation] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    public override func visit(_ node: ForceUnwrapExprSyntax) -> SyntaxVisitorContinueKind {
        // Get the location from the position (skipping leading trivia for accurate line numbers)
        let location = sourceFile.location(of: node)

        // Extract the expression being force-unwrapped
        let expression = node.expression.description.trimmingCharacters(in: .whitespaces)

        // Derive the binding from syntax rather than rendered source. Rendered
        // calls include their argument list and cannot be used as identifiers.
        let bindingName = generateBindingName(from: node.expression)

        // Calculate the source range for the force unwrap expression
        let endLocation = sourceFile.location(for: node.endPosition)
        let range = SourceRange(start: location, end: endLocation)

        // Build the violation with structured fixes
        var builder = ViolationBuilder(
            ruleId: "force-unwrap",
            category: .safety,
            location: location
        )
        .message("Force unwrap (!) of optional value. Consider using optional binding or guard let")
        .suggestFix("Replace with optional binding: if let \(bindingName) = \(expression) { ... }")
        .severity(.error)
        .matchedConstruct(node.trimmedDescription)

        // Add structured fix for nil-coalescing operator (simplest fix)
        let nilCoalescingFix = StructuredFix(
            title: "Use nil-coalescing operator",
            kind: .replace,
            edits: [TextEdit(range: range, newText: "\(expression) ?? <#default#>")],
            isPreferred: false,
            safety: .reviewRequired,
            description: "Replace force unwrap with nil-coalescing operator",
            ruleId: "force-unwrap"
        )
        builder = builder.addStructuredFix(nilCoalescingFix)

        // Add context for the expression
        builder = builder.addContext(key: "expression", value: expression)
        builder = builder.addContext(key: "bindingName", value: bindingName)
        builder = documentedDisposition(for: node, builder: builder)

        violations.append(builder.build())

        // Nested force unwraps are distinct policy violations.
        return .visitChildren
    }

    private func documentedDisposition(
        for node: ForceUnwrapExprSyntax,
        builder: ViolationBuilder
    ) -> ViolationBuilder {
        guard let rationale = SafetyRationaleDetector.rationale(before: node, in: sourceFile) else {
            return builder
        }
        return builder
            .addContext(key: "documentationStatus", value: "documented")
            .addSupportingContext(key: "safetyRationale", value: rationale.text)
            .addSupportingContext(key: "safetyRationaleKind", value: rationale.kind)
            .advisory(reason: "An adjacent rationale documents the invariant behind this force unwrap.")
    }

    /// Generate a valid, source-derived binding name without treating an
    /// expression's rendered arguments or operators as identifier text.
    private func generateBindingName(from expression: ExprSyntax) -> String {
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           let identifier = identifier(from: reference.baseName) {
            return bindingName(from: identifier)
        }
        if let member = expression.as(MemberAccessExprSyntax.self),
           let identifier = identifier(from: member.declName.baseName) {
            return bindingName(from: identifier)
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return generateBindingName(from: call.calledExpression)
        }
        if expression.is(SubscriptCallExprSyntax.self) {
            return "element"
        }
        return "unwrappedValue"
    }

    private func identifier(from token: TokenSyntax) -> String? {
        guard case let .identifier(identifier) = token.tokenKind,
              identifier != "_" else {
            return nil
        }
        return identifier
    }

    private func bindingName(from identifier: String) -> String {
        var identifier = identifier
        if identifier.hasPrefix("get"), identifier.count > 3 {
            let suffixStart = identifier.index(identifier.startIndex, offsetBy: 3)
            if identifier[suffixStart].isUppercase {
                identifier = String(identifier[suffixStart...])
            }
        }

        let characters = Array(identifier)
        guard characters.first?.isUppercase == true else {
            return validatedBindingName(identifier)
        }
        let uppercasePrefix = characters.prefix(while: \.isUppercase).count
        let lowercaseCount: Int
        if uppercasePrefix == characters.count ||
            (uppercasePrefix < characters.count && !characters[uppercasePrefix].isLowercase) {
            lowercaseCount = uppercasePrefix
        } else {
            lowercaseCount = max(1, uppercasePrefix - 1)
        }
        let candidate = characters.enumerated().map { index, character in
            index < lowercaseCount ? String(character).lowercased() : String(character)
        }.joined()
        return validatedBindingName(candidate)
    }

    private func validatedBindingName(_ candidate: String) -> String {
        candidate.isValidSwiftIdentifier(for: .variableName) ? candidate : "unwrappedValue"
    }
}
