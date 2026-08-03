import SwiftSyntax

/// Reports syntax-proven escaping closures whose captures can extend object
/// lifetimes. Escaping is not itself a memory-safety defect, so the rule uses
/// review language and does not recommend weak capture by default.
public final class EscapingReferenceRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state.

    public var id: String { "escaping-reference" }
    public var name: String { "Escaping Reference" }
    public var description: String {
        "Identifies syntax-proven escaping closures whose captures may extend object lifetimes"
    }
    public var category: RuleCategory { .memory }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let analyzer = EscapingReferenceAnalyzer(
            sourceFile: sourceFile,
            severity: ruleConfig.severity,
            allowCapturingSelf: ruleConfig.parameter("allowCapturingSelf", defaultValue: false),
            allowWeakReferences: ruleConfig.parameter("allowWeakReferences", defaultValue: true),
            maxClosureCaptureCount: ruleConfig.parameter("maxClosureCaptureCount", defaultValue: 5)
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private final class EscapingReferenceAnalyzer: SyntaxAnyVisitor {
    private struct EnclosingType {
        let isReferenceType: Bool
        let storedProperties: Set<String>
    }

    private enum EscapeContext: String {
        case returned = "return"
        case currentInstanceStorage = "current-instance-storage"
        case externalStorage = "external-storage"
        case storedPropertyInitializer = "stored-property-initializer"
    }

    private enum SelfCapture {
        case none
        case strong
        case weakOrUnowned
    }

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let allowCapturingSelf: Bool
    private let allowWeakReferences: Bool
    private let maxClosureCaptureCount: Int
    private var enclosingTypes: [EnclosingType] = []
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        allowCapturingSelf: Bool,
        allowWeakReferences: Bool,
        maxClosureCaptureCount: Int
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.allowCapturingSelf = allowCapturingSelf
        self.allowWeakReferences = allowWeakReferences
        self.maxClosureCaptureCount = maxClosureCaptureCount
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        pushReferenceType(node.memberBlock.members)
        return .visitChildren
    }

    override func visitPost(_ node: ClassDeclSyntax) {
        enclosingTypes.removeLast()
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        pushReferenceType(node.memberBlock.members)
        return .visitChildren
    }

    override func visitPost(_ node: ActorDeclSyntax) {
        enclosingTypes.removeLast()
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        pushValueType(node.memberBlock.members)
        return .visitChildren
    }

    override func visitPost(_ node: StructDeclSyntax) {
        enclosingTypes.removeLast()
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        enclosingTypes.append(EnclosingType(isReferenceType: false, storedProperties: []))
        return .visitChildren
    }

    override func visitPost(_ node: EnumDeclSyntax) {
        enclosingTypes.removeLast()
    }

    override func visit(_ closure: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        guard let escapeContext = escapeContext(for: closure) else { return .visitChildren }

        reportExcessiveExplicitCaptures(in: closure, escapeContext: escapeContext)
        reportSelfCapture(in: closure, escapeContext: escapeContext)
        return .visitChildren
    }

    private func pushReferenceType(_ members: MemberBlockItemListSyntax) {
        enclosingTypes.append(EnclosingType(
            isReferenceType: true,
            storedProperties: ClosureStorageInspector.instanceStoredPropertyNames(in: members)
        ))
    }

    private func pushValueType(_ members: MemberBlockItemListSyntax) {
        enclosingTypes.append(EnclosingType(
            isReferenceType: false,
            storedProperties: ClosureStorageInspector.instanceStoredPropertyNames(in: members)
        ))
    }

    private func escapeContext(for closure: ClosureExprSyntax) -> EscapeContext? {
        if isDirectlyReturned(closure) {
            return .returned
        }

        let storedProperties = enclosingTypes.last?.storedProperties ?? []
        switch ClosureStorageInspector.target(of: closure, storedProperties: storedProperties) {
        case .currentInstanceAssignment:
            return .currentInstanceStorage
        case .currentInstanceInitializer:
            return .storedPropertyInitializer
        case .externalAssignment:
            return .externalStorage
        case nil:
            return nil
        }
    }

    private func isDirectlyReturned(_ closure: ClosureExprSyntax) -> Bool {
        if let returnStatement = closure.parent?.as(ReturnStmtSyntax.self),
           returnStatement.expression?.id == closure.id {
            return true
        }

        var current = closure.parent
        while let ancestor = current {
            if let block = ancestor.as(CodeBlockSyntax.self) {
                guard block.statements.count == 1,
                      block.statements.first?.item.as(ClosureExprSyntax.self)?.id == closure.id,
                      let function = block.parent?.as(FunctionDeclSyntax.self),
                      function.signature.returnClause != nil else {
                    return false
                }
                return true
            }
            if ancestor.is(ClosureExprSyntax.self) || ancestor.is(FunctionDeclSyntax.self) {
                return false
            }
            current = ancestor.parent
        }
        return false
    }

    private func reportExcessiveExplicitCaptures(
        in closure: ClosureExprSyntax,
        escapeContext: EscapeContext
    ) {
        guard let capture = closure.signature?.capture,
              capture.items.count > maxClosureCaptureCount else {
            return
        }

        let location = sourceFile.location(of: capture)
        violations.append(
            ViolationBuilder(ruleId: "escaping-reference", category: .memory, location: location)
                .message(
                    "Escaping closure explicitly captures \(capture.items.count) values, " +
                    "exceeding the configured review limit of \(maxClosureCaptureCount)"
                )
                .suggestFix("Review whether every explicit capture must share the closure's lifetime")
                .severity(severity)
                .matchedConstruct(capture.trimmedDescription)
                .addSupportingContext(key: "escapeContext", value: escapeContext.rawValue)
                .addSupportingContext(key: "explicitCaptureCount", value: String(capture.items.count))
                .addSupportingContext(key: "maximum", value: String(maxClosureCaptureCount))
                .build()
        )
    }

    private func reportSelfCapture(
        in closure: ClosureExprSyntax,
        escapeContext: EscapeContext
    ) {
        guard enclosingTypes.last?.isReferenceType == true else { return }

        switch selfCapture(in: closure) {
        case .none:
            return
        case .weakOrUnowned:
            guard !allowWeakReferences else { return }
            appendSelfFinding(
                for: closure,
                escapeContext: escapeContext,
                message: "Escaping closure weakly or unowned-captures self, contrary to this rule's configuration",
                suggestion: "Confirm that the closure may observe deallocation, or use a strong capture when lifetime extension is required"
            )
        case .strong:
            guard !allowCapturingSelf,
                  escapeContext != .currentInstanceStorage,
                  escapeContext != .storedPropertyInitializer else {
                return
            }
            appendSelfFinding(
                for: closure,
                escapeContext: escapeContext,
                message: "Escaping closure strongly captures self and extends the instance lifetime",
                suggestion: "Confirm that this lifetime extension is part of the closure's ownership contract"
            )
        }
    }

    private func selfCapture(in closure: ClosureExprSyntax) -> SelfCapture {
        if let capture = closure.signature?.capture {
            for item in capture.items {
                let expression = item.expression.trimmedDescription
                guard expression == "self" || expression.hasPrefix("self.") else { continue }
                let specifier = item.specifier?.specifier.text
                return specifier == "weak" || specifier == "unowned" ? .weakOrUnowned : .strong
            }
        }
        return ClosureReferenceInspector.containsExplicitSelf(in: closure) ? .strong : .none
    }

    private func appendSelfFinding(
        for closure: ClosureExprSyntax,
        escapeContext: EscapeContext,
        message: String,
        suggestion: String
    ) {
        violations.append(
            ViolationBuilder(
                ruleId: "escaping-reference",
                category: .memory,
                location: sourceFile.location(of: closure)
            )
            .message(message)
            .suggestFix(suggestion)
            .severity(severity)
            .matchedConstruct(closure.trimmedDescription)
            .addSupportingContext(key: "escapeContext", value: escapeContext.rawValue)
            .build()
        )
    }
}
