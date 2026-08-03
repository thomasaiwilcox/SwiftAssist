import Foundation
import SwiftSyntax

/// Detects a strong `self` capture when the closure is stored by that same
/// reference type. Other escaping closures can extend a lifetime without
/// creating a retain cycle, so this syntax-only rule abstains in those cases.
public final class WeakSelfCaptureRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state.

    public static let version = "2.0.0"

    public var id: String { "weak-self-capture" }
    public var name: String { "Weak Self Capture" }
    public var description: String { "Detects closures stored by a reference type that strongly capture self" }
    public var category: RuleCategory { .memory }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let analyzer = WeakSelfCaptureAnalyzer(sourceFile: sourceFile, severity: ruleConfig.severity)
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private final class WeakSelfCaptureAnalyzer: SyntaxAnyVisitor {
    private enum EnclosingType {
        case reference(storedProperties: Set<String>)
        case value
    }

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private var enclosingTypes: [EnclosingType] = []
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        enclosingTypes.append(.reference(
            storedProperties: ClosureStorageInspector.instanceStoredPropertyNames(in: node.memberBlock.members)
        ))
        return .visitChildren
    }

    override func visitPost(_ node: ClassDeclSyntax) {
        enclosingTypes.removeLast()
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        enclosingTypes.append(.reference(
            storedProperties: ClosureStorageInspector.instanceStoredPropertyNames(in: node.memberBlock.members)
        ))
        return .visitChildren
    }

    override func visitPost(_ node: ActorDeclSyntax) {
        enclosingTypes.removeLast()
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        enclosingTypes.append(.value)
        return .visitChildren
    }

    override func visitPost(_ node: StructDeclSyntax) {
        enclosingTypes.removeLast()
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        enclosingTypes.append(.value)
        return .visitChildren
    }

    override func visitPost(_ node: EnumDeclSyntax) {
        enclosingTypes.removeLast()
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        guard case let .reference(storedProperties)? = enclosingTypes.last,
              !hasWeakOrUnownedSelfCapture(node),
              ClosureReferenceInspector.containsExplicitSelf(in: node),
              isStoredByCurrentInstance(node, storedProperties: storedProperties) else {
            return .visitChildren
        }

        let location = sourceFile.location(of: node)
        violations.append(
            ViolationBuilder(ruleId: "weak-self-capture", category: .memory, location: location)
                .message("Closure is stored by self and strongly captures self; this creates a retain-cycle risk")
                .suggestFix("Review ownership and use a weak capture only if the closure should not keep the instance alive")
                .severity(severity)
                .matchedConstruct(node.trimmedDescription)
                .build()
        )
        return .visitChildren
    }

    private func hasWeakOrUnownedSelfCapture(_ closure: ClosureExprSyntax) -> Bool {
        guard let capture = closure.signature?.capture else { return false }
        return capture.items.contains { item in
            let specifier = item.specifier?.specifier.text
            return (specifier == "weak" || specifier == "unowned") &&
                item.expression.trimmedDescription == "self"
        }
    }

    private func isStoredByCurrentInstance(
        _ closure: ClosureExprSyntax,
        storedProperties: Set<String>
    ) -> Bool {
        switch ClosureStorageInspector.target(of: closure, storedProperties: storedProperties) {
        case .currentInstanceAssignment:
            return true
        case let .currentInstanceInitializer(_, isLazy):
            return isLazy
        case .externalAssignment, nil:
            return false
        }
    }
}
