import Foundation
import SwiftSyntax

/// Detects blocking calls in `@MainActor` contexts.
public final class MainActorBlockingRule: Rule {
    public var id: String { "main-actor-blocking" }
    public var name: String { "MainActor Blocking Call" }
    public var description: String { "Detects blocking calls (sync I/O, sleep, etc.) on the main actor/thread" }
    public var category: RuleCategory { .concurrency }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else {
            return []
        }

        let analyzer = MainActorBlockingAnalyzer(sourceFile: sourceFile)
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

struct BlockingCallInfo {
    enum Family: String, Sendable {
        case threadSleep
        case posixSleep
        case dataContents
        case stringContents
        case fileManager
        case synchronousURLSession
        case semaphoreWait
        case dispatchGroupWait
        case processWait
    }

    let family: Family
    let name: String
    let suggestion: String
    let asyncAlternative: String?
}

enum SyntaxCallPath {
    static func components(of expression: ExprSyntax) -> [String] {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return [reference.baseName.text]
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            let basePath = member.base.map(components) ?? []
            return basePath + [member.declName.baseName.text]
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return components(of: call.calledExpression)
        }
        return []
    }

    static func hasSuffix(_ suffix: [String], in path: [String]) -> Bool {
        guard path.count >= suffix.count else { return false }
        return path.suffix(suffix.count).elementsEqual(suffix)
    }
}

private struct MainActorIsolationTracker {
    private var isolationStack = [false]
    private var callableNameStack: [String] = []

    var isMainActorIsolated: Bool {
        isolationStack.last ?? false
    }

    var currentCallableName: String {
        callableNameStack.last ?? "(declaration)"
    }

    mutating func enterType(attributes: AttributeListSyntax) {
        // Nested types do not inherit a containing type's global actor.
        isolationStack.append(hasMainActorAttribute(attributes))
    }

    mutating func enterDeclaration(
        attributes: AttributeListSyntax,
        modifiers: DeclModifierListSyntax
    ) {
        if hasMainActorAttribute(attributes) {
            isolationStack.append(true)
        } else if modifiers.contains(where: { $0.name.text == "nonisolated" }) {
            isolationStack.append(false)
        } else {
            isolationStack.append(isMainActorIsolated)
        }
    }

    mutating func leaveDeclaration() {
        isolationStack.removeLast()
    }

    mutating func enterCallable(
        _ name: String,
        attributes: AttributeListSyntax,
        modifiers: DeclModifierListSyntax
    ) {
        enterDeclaration(attributes: attributes, modifiers: modifiers)
        callableNameStack.append(name)
    }

    mutating func enterClosure(_ closure: ClosureExprSyntax) {
        isolationStack.append(isolation(of: closure))
        callableNameStack.append("(closure)")
    }

    mutating func leaveCallable() {
        callableNameStack.removeLast()
        leaveDeclaration()
    }

    private func isolation(of closure: ClosureExprSyntax) -> Bool {
        if hasMainActorAttribute(closure.signature?.attributes) {
            return true
        }
        guard let call = enclosingCall(for: closure) else {
            return isMainActorIsolated
        }

        let path = SyntaxCallPath.components(of: call.calledExpression)
        if isKnownMainActorClosure(path) {
            return true
        }
        if isKnownNonisolatedClosure(path) {
            return false
        }
        return isMainActorIsolated
    }

    private func hasMainActorAttribute(_ attributes: AttributeListSyntax?) -> Bool {
        guard let attributes else { return false }
        return attributes.contains { element in
            guard case .attribute(let attribute) = element else { return false }
            return attribute.attributeName.trimmedDescription.split(separator: ".").last == "MainActor"
        }
    }

    private func enclosingCall(for closure: ClosureExprSyntax) -> FunctionCallExprSyntax? {
        var ancestor = Syntax(closure).parent
        while let current = ancestor {
            if let call = current.as(FunctionCallExprSyntax.self) {
                return call
            }
            if current.is(ClosureExprSyntax.self) {
                return nil
            }
            ancestor = current.parent
        }
        return nil
    }

    private func isKnownMainActorClosure(_ path: [String]) -> Bool {
        SyntaxCallPath.hasSuffix(["MainActor", "run"], in: path) ||
            SyntaxCallPath.hasSuffix(["DispatchQueue", "main", "async"], in: path) ||
            SyntaxCallPath.hasSuffix(["DispatchQueue", "main", "sync"], in: path)
    }

    private func isKnownNonisolatedClosure(_ path: [String]) -> Bool {
        SyntaxCallPath.hasSuffix(["Task", "detached"], in: path) ||
            SyntaxCallPath.hasSuffix(["DispatchQueue", "global", "async"], in: path) ||
            SyntaxCallPath.hasSuffix(["DispatchQueue", "global", "sync"], in: path)
    }
}

enum BlockingCallClassifier {
    private static let fileManagerOperations: Set<String> = [
        "attributesOfItem", "contents", "contentsOfDirectory", "copyItem",
        "createDirectory", "createFile", "moveItem", "removeItem", "subpathsOfDirectory"
    ]
    private static let posixModules: Set<String> = ["Darwin", "Glibc", "Musl"]

    static func identify(_ node: FunctionCallExprSyntax) -> BlockingCallInfo? {
        let path = SyntaxCallPath.components(of: node.calledExpression)
        if let result = identifySleep(path: path) {
            return result
        }
        if let result = identifyDataInitializer(node, path: path) {
            return result
        }
        if let result = identifyStringInitializer(node, path: path) {
            return result
        }
        if let result = identifyFileManagerOperation(node, path: path) {
            return result
        }
        if let result = identifySynchronousURLSession(path: path) {
            return result
        }
        return identifyBlockingWait(node, path: path)
    }

    private static func identifySleep(path: [String]) -> BlockingCallInfo? {
        let isThreadSleep = SyntaxCallPath.hasSuffix(["Thread", "sleep"], in: path)
        let isQualifiedPOSIXSleep = posixModules.contains { module in
            SyntaxCallPath.hasSuffix([module, "sleep"], in: path) ||
                SyntaxCallPath.hasSuffix([module, "usleep"], in: path) ||
                SyntaxCallPath.hasSuffix([module, "nanosleep"], in: path)
        }
        guard isThreadSleep || isQualifiedPOSIXSleep else { return nil }
        return BlockingCallInfo(
            family: isThreadSleep ? .threadSleep : .posixSleep,
            name: path.suffix(2).joined(separator: "."),
            suggestion: "Use Task.sleep or an async delay instead of blocking the main actor",
            asyncAlternative: "try await Task.sleep(for:)"
        )
    }

    private static func identifyDataInitializer(
        _ node: FunctionCallExprSyntax,
        path: [String]
    ) -> BlockingCallInfo? {
        guard path.last == "Data",
              node.arguments.contains(where: { $0.label?.text == "contentsOf" }) else {
            return nil
        }
        return BlockingCallInfo(
            family: .dataContents,
            name: "Data(contentsOf:)",
            suggestion: "Use async URLSession for network requests, or load file data off the main actor",
            asyncAlternative: "try await URLSession.shared.data(from:)"
        )
    }

    private static func identifyStringInitializer(
        _ node: FunctionCallExprSyntax,
        path: [String]
    ) -> BlockingCallInfo? {
        guard path.last == "String" else { return nil }
        let hasContentsLabel = node.arguments.contains { argument in
            argument.label?.text == "contentsOf" || argument.label?.text == "contentsOfFile"
        }
        guard hasContentsLabel else { return nil }
        return BlockingCallInfo(
            family: .stringContents,
            name: "String(contentsOf:)",
            suggestion: "Load string contents off the main actor or use asynchronous file reading",
            asyncAlternative: nil
        )
    }

    private static func identifyFileManagerOperation(
        _ node: FunctionCallExprSyntax,
        path: [String]
    ) -> BlockingCallInfo? {
        guard path.contains("FileManager"),
              let operation = path.last,
              fileManagerOperations.contains(operation) else {
            return nil
        }
        return BlockingCallInfo(
            family: .fileManager,
            name: node.calledExpression.trimmedDescription,
            suggestion: "Perform FileManager operations off the main actor",
            asyncAlternative: nil
        )
    }

    private static func identifySynchronousURLSession(path: [String]) -> BlockingCallInfo? {
        guard path.contains("URLSession"), path.last == "synchronousDataTask" else { return nil }
        return BlockingCallInfo(
            family: .synchronousURLSession,
            name: "synchronousDataTask",
            suggestion: "Use async URLSession.data(from:) instead",
            asyncAlternative: "try await URLSession.shared.data(from:)"
        )
    }

    private static func identifyBlockingWait(
        _ node: FunctionCallExprSyntax,
        path: [String]
    ) -> BlockingCallInfo? {
        guard let memberAccess = node.calledExpression.as(MemberAccessExprSyntax.self),
              let member = path.last else {
            return nil
        }
        let base = memberAccess.base?.trimmedDescription.lowercased() ?? ""
        if member == "wait", base.contains("semaphore") {
            return BlockingCallInfo(
                family: .semaphoreWait,
                name: "DispatchSemaphore.wait",
                suggestion: "Avoid semaphores on MainActor; use async/await patterns instead",
                asyncAlternative: nil
            )
        }
        if member == "wait", base.contains("group") {
            return BlockingCallInfo(
                family: .dispatchGroupWait,
                name: "DispatchGroup.wait",
                suggestion: "Use async/await or DispatchGroup.notify instead of blocking wait",
                asyncAlternative: nil
            )
        }
        if member == "waitUntilExit", base.contains("process") || base.contains("task") {
            return BlockingCallInfo(
                family: .processWait,
                name: "Process.waitUntilExit",
                suggestion: "Run process operations off the main actor",
                asyncAlternative: nil
            )
        }
        return nil
    }
}

private final class MainActorBlockingAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private var isolation = MainActorIsolationTracker()
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterType(attributes: node.attributes)
        return .visitChildren
    }

    override func visitPost(_ node: ClassDeclSyntax) {
        isolation.leaveDeclaration()
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterType(attributes: node.attributes)
        return .visitChildren
    }

    override func visitPost(_ node: StructDeclSyntax) {
        isolation.leaveDeclaration()
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterType(attributes: node.attributes)
        return .visitChildren
    }

    override func visitPost(_ node: EnumDeclSyntax) {
        isolation.leaveDeclaration()
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterType(attributes: node.attributes)
        return .visitChildren
    }

    override func visitPost(_ node: ActorDeclSyntax) {
        isolation.leaveDeclaration()
    }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterType(attributes: node.attributes)
        return .visitChildren
    }

    override func visitPost(_ node: ExtensionDeclSyntax) {
        isolation.leaveDeclaration()
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterCallable(node.name.text, attributes: node.attributes, modifiers: node.modifiers)
        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        isolation.leaveCallable()
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterCallable("init", attributes: node.attributes, modifiers: node.modifiers)
        return .visitChildren
    }

    override func visitPost(_ node: InitializerDeclSyntax) {
        isolation.leaveCallable()
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterCallable("deinit", attributes: node.attributes, modifiers: node.modifiers)
        return .visitChildren
    }

    override func visitPost(_ node: DeinitializerDeclSyntax) {
        isolation.leaveCallable()
    }

    override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterCallable("subscript", attributes: node.attributes, modifiers: node.modifiers)
        return .visitChildren
    }

    override func visitPost(_ node: SubscriptDeclSyntax) {
        isolation.leaveCallable()
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterDeclaration(attributes: node.attributes, modifiers: node.modifiers)
        return .visitChildren
    }

    override func visitPost(_ node: VariableDeclSyntax) {
        isolation.leaveDeclaration()
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        isolation.enterClosure(node)
        return .visitChildren
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        isolation.leaveCallable()
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard isolation.isMainActorIsolated,
              let blockingCall = BlockingCallClassifier.identify(node) else {
            return .visitChildren
        }

        violations.append(
            ViolationBuilder(
                ruleId: "main-actor-blocking",
                category: .concurrency,
                location: sourceFile.location(of: node)
            )
            .message(
                "Blocking call '\(blockingCall.name)' in @MainActor context " +
                    "'\(isolation.currentCallableName)' will freeze the UI"
            )
            .suggestFix(blockingCall.suggestion)
            .severity(.warning)
            .matchedConstruct(node.trimmedDescription)
            .addContext(key: "blockingCall", value: blockingCall.name)
            .addContext(key: "asyncAlternative", value: blockingCall.asyncAlternative ?? "")
            .build()
        )

        return .visitChildren
    }
}
