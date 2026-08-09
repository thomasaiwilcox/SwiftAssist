import Foundation
import SwiftSyntax

/// Produces syntax-derived leads for likely UI mutations from background closures.
/// RuleEngine replaces these leads with compiler evidence for normal analysis.
public final class MainThreadUIRule: Rule {
    public static let version = "2.0.0"
    public var id: String { "main-thread-ui" }
    public var name: String { "Main Thread UI" }
    public var description: String {
        "Detects compiler-diagnosed mutations of main actor-isolated AppKit or UIKit properties"
    }

    public var category: RuleCategory { .concurrency }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let analyzer = MainThreadUIAnalyzer(sourceFile: sourceFile)
        analyzer.walk(sourceFile.tree)

        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Conservatively identifies lexical UI-mutation leads for direct rule clients.
private class MainThreadUIAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []

    private var inMainActorContext = false
    private var inBackgroundClosure = false

    /// Common UI property names that should be accessed on main thread
    private static let uiProperties: Set<String> = [
        "text", "isEnabled", "isHidden", "alpha", "backgroundColor",
        "frame", "bounds", "center", "layer", "subviews", "superview",
        "title", "image", "tintColor", "textColor"
    ]

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check if function is marked @MainActor
        if node.attributes.contains(where: { attr in
            attr.as(AttributeSyntax.self)?.attributeName.description.contains("MainActor") ?? false
        }) {
            inMainActorContext = true
        }
        return .visitChildren
    }

    override func visitPost(_: FunctionDeclSyntax) {
        inMainActorContext = false
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if closure is in background context (DispatchQueue.global, Task.detached)
        if isBackgroundClosure(node) {
            inBackgroundClosure = true
        }
        return .visitChildren
    }

    override func visitPost(_: ClosureExprSyntax) {
        inBackgroundClosure = false
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if accessing UI properties outside main actor context
        let memberName = node.declName.baseName.text

        if Self.uiProperties.contains(memberName) && inBackgroundClosure && !inMainActorContext {
            let location = sourceFile.location(of: node)
            let violation = ViolationBuilder(
                ruleId: "main-thread-ui",
                category: .concurrency,
                location: location
            )
            .message(
                "UI property '\(memberName)' accessed from non-main context; " +
                    "wrap in MainActor.run or use @MainActor"
            )
            .suggestFix("Wrap UI updates in await MainActor.run { } or mark function @MainActor")
            .severity(.error)
            .build()

            violations.append(violation)
        }

        return .visitChildren
    }

    /// Check if closure is in a background context
    private func isBackgroundClosure(_ closure: ClosureExprSyntax) -> Bool {
        // Look for patterns like DispatchQueue.global().async, Task.detached
        guard let parent = closure.parent else { return false }
        let parentText = parent.description
        return parentText.contains("DispatchQueue.global") ||
            parentText.contains("Task.detached") ||
            parentText.contains("background")
    }
}
