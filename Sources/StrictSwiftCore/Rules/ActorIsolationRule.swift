import Foundation
import SwiftSyntax

/// Detects potential actor isolation violations using AST-based analysis
public final class ActorIsolationRule: Rule, Sendable {
    public var id: String { "actor-isolation" }
    public var name: String { "Actor Isolation" }
    public var description: String { "Detects potential actor isolation violations" }
    public var category: RuleCategory { .concurrency }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let tree = sourceFile.tree
        let visitor = ActorIsolationVisitor(sourceFile: sourceFile)
        visitor.walk(tree)
        return visitor.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// AST-based visitor that finds potential actor isolation violations
private final class ActorIsolationVisitor: SyntaxVisitor {
    let sourceFile: SourceFile
    var violations: [Violation] = []

    // Risky APIs that should be used carefully in actor contexts
    // Note: FileManager is NOT included because:
    // 1. FileManager.default is the standard way to do file operations
    // 2. It's commonly used in async contexts without issues
    // 3. File operations are inherently synchronous and blocking
    private let riskyAPIs: Set<String> = [
        "DispatchQueue", "NotificationCenter", "UserDefaults",
        "Timer", "RunLoop"
    ]

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    // MARK: - Check Function Declarations in Actors

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check for nonisolated functions that access actor state
        // We need to check the modifiers directly on the function node
        let hasNonisolated = node.modifiers.contains { modifier in
            modifier.name.tokenKind == .keyword(.nonisolated)
        }
        
        if ActorIsolationContext.isDeclaredWithinActor(node) && hasNonisolated {
            // Check function body for self access
            if let body = node.body {
                let bodyDescription = body.trimmedDescription
                if bodyDescription.contains("self.") {
                    let location = sourceFile.location(of: node)
                    let violation = ViolationBuilder(
                        ruleId: "actor-isolation",
                        category: .concurrency,
                        location: location
                    )
                    .message("nonisolated function '\(node.name.text)' accesses actor state via 'self'")
                    .suggestFix("Remove nonisolated modifier or avoid accessing actor-isolated state")
                    .severity(.warning)
                    .build()

                    violations.append(violation)
                }
            }
        }

        return .visitChildren
    }

    // MARK: - Check for Risky API Usage in Actor Context

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        if ActorIsolationContext.isActorIsolated(node) || ActorIsolationContext.isMainActorIsolated(node) {
            if let base = node.base {
                let baseName = base.trimmedDescription

                // Check for risky API access
                for riskyAPI in riskyAPIs {
                    if baseName.contains(riskyAPI) {
                        let location = sourceFile.location(of: node)
                        let violation = ViolationBuilder(
                            ruleId: "actor-isolation",
                            category: .concurrency,
                            location: location
                        )
                        .message("Potentially unsafe '\(riskyAPI)' access in actor-isolated context")
                        .suggestFix("Use Task.detached for non-isolated work or ensure API is thread-safe")
                        .severity(.warning)
                        .build()

                        violations.append(violation)
                        break
                    }
                }
            }
        }

        return .visitChildren
    }

    // MARK: - Check for @unchecked Sendable Without Justification

    override func visit(_ node: InheritedTypeSyntax) -> SyntaxVisitorContinueKind {
        let typeDescription = node.type.trimmedDescription

        if typeDescription.contains("@unchecked") && typeDescription.contains("Sendable") {
            if !ActorIsolationContext.hasSafetyJustification(for: node) {
                let location = sourceFile.location(of: node)
                let violation = ViolationBuilder(
                    ruleId: "actor-isolation",
                    category: .concurrency,
                    location: location
                )
                .message("@unchecked Sendable conformance without documented justification")
                .suggestFix("Add a comment explaining why @unchecked Sendable is safe: // SAFETY: ...")
                .severity(.warning)
                .build()

                violations.append(violation)
            }
        }

        return .visitChildren
    }

    // MARK: - Check for Task.detached in MainActor Context

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let callDescription = node.calledExpression.trimmedDescription

        // Check for Task.detached usage in MainActor context
        if ActorIsolationContext.isMainActorIsolated(node) && callDescription == "Task.detached" {
            // This is actually a valid pattern, but warn about potential issues
            let location = sourceFile.location(of: node)
            let violation = ViolationBuilder(
                ruleId: "actor-isolation",
                category: .concurrency,
                location: location
            )
            .message("Task.detached in MainActor context - ensure no MainActor-isolated state is captured")
            .suggestFix("Verify captured values are Sendable or use explicit capture list")
            .severity(.info)
            .build()

            violations.append(violation)
        }

        return .visitChildren
    }
}

private enum ActorIsolationContext {
    static func isDeclaredWithinActor(_ node: some SyntaxProtocol) -> Bool {
        var ancestor = Syntax(node).parent
        while let current = ancestor {
            if current.is(ActorDeclSyntax.self) {
                return true
            }
            if isNonActorTypeBoundary(current) {
                return false
            }
            ancestor = current.parent
        }
        return false
    }

    static func isActorIsolated(_ node: some SyntaxProtocol) -> Bool {
        var ancestor: Syntax? = Syntax(node)
        while let current = ancestor {
            if hasNonisolatedModifier(current) {
                return false
            }
            if current.is(ActorDeclSyntax.self) {
                return true
            }
            if isNonActorTypeBoundary(current) {
                return false
            }
            ancestor = current.parent
        }
        return false
    }

    static func isMainActorIsolated(_ node: some SyntaxProtocol) -> Bool {
        var ancestor: Syntax? = Syntax(node)
        while let current = ancestor {
            if hasMainActorAttribute(current) {
                return true
            }
            if hasNonisolatedModifier(current) || isTypeBoundary(current) {
                return false
            }
            ancestor = current.parent
        }
        return false
    }

    static func hasSafetyJustification(for node: InheritedTypeSyntax) -> Bool {
        if node.leadingTrivia.description.contains("SAFETY") {
            return true
        }

        var ancestor = node._syntaxNode.parent
        while let current = ancestor {
            if isTypeBoundary(current) {
                return current.leadingTrivia.description.contains("SAFETY")
            }
            ancestor = current.parent
        }
        return false
    }

    private static func hasMainActorAttribute(_ syntax: Syntax) -> Bool {
        guard let attributed = syntax.asProtocol(WithAttributesSyntax.self) else {
            return false
        }
        return attributed.attributes.contains { element in
            guard case .attribute(let attribute) = element else { return false }
            return attribute.attributeName.trimmedDescription.split(separator: ".").last == "MainActor"
        }
    }

    private static func hasNonisolatedModifier(_ syntax: Syntax) -> Bool {
        guard let modified = syntax.asProtocol(WithModifiersSyntax.self) else {
            return false
        }
        return modified.modifiers.contains { $0.name.tokenKind == .keyword(.nonisolated) }
    }

    private static func isTypeBoundary(_ syntax: Syntax) -> Bool {
        syntax.is(ActorDeclSyntax.self) || isNonActorTypeBoundary(syntax)
    }

    private static func isNonActorTypeBoundary(_ syntax: Syntax) -> Bool {
        syntax.is(ClassDeclSyntax.self) ||
            syntax.is(StructDeclSyntax.self) ||
            syntax.is(EnumDeclSyntax.self) ||
            syntax.is(ExtensionDeclSyntax.self)
    }
}
