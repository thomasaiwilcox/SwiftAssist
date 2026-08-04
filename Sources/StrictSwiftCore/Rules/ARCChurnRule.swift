import Foundation
import SwiftSyntax

/// Reports syntax-derived allocation and reference-traffic leads in loop bodies.
public final class ARCChurnRule: Rule {
    public var id: String { "arc-churn" }
    public var name: String { "ARC Churn" }
    public var description: String { "Reports explicit reference allocations and capture leads in loops. Aggregate collection-operation leads require an explicitly annotated hot path by default; iterator expressions are excluded because they execute once." }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let maxRetainsInLoop = ruleConfig.parameter("maxRetainsInLoop", defaultValue: 10)
        // Closure capture checks produce false positives with structured concurrency - disabled by default
        let checkClosureCaptures = ruleConfig.parameter("checkClosureCaptures", defaultValue: false)
        let checkPropertyAccess = ruleConfig.parameter("checkPropertyAccess", defaultValue: false)
        let checkArrayOperations = ruleConfig.parameter("checkArrayOperations", defaultValue: true)
        let checkOptionalChaining = ruleConfig.parameter("checkOptionalChaining", defaultValue: false)
        let checkHotPaths = ruleConfig.parameter("checkHotPaths", defaultValue: true)
        let requireHotPathAnnotation = ruleConfig.parameter("requireHotPathAnnotation", defaultValue: true)
        // Higher-order functions in loops are common and often acceptable - disabled by default
        let checkHigherOrderFunctions = ruleConfig.parameter("checkHigherOrderFunctions", defaultValue: false)

        let analyzer = ARCChurnAnalyzer(
            sourceFile: sourceFile,
            maxRetainsInLoop: maxRetainsInLoop,
            checkClosureCaptures: checkClosureCaptures,
            checkPropertyAccess: checkPropertyAccess,
            checkArrayOperations: checkArrayOperations,
            checkOptionalChaining: checkOptionalChaining,
            checkHotPaths: checkHotPaths,
            requireHotPathAnnotation: requireHotPathAnnotation,
            checkHigherOrderFunctions: checkHigherOrderFunctions
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Syntax analyzer for ARC churn patterns
private class ARCChurnAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let maxRetainsInLoop: Int
    private let checkClosureCaptures: Bool
    private let checkPropertyAccess: Bool
    private let checkArrayOperations: Bool
    private let checkOptionalChaining: Bool
    private let checkHotPaths: Bool
    private let requireHotPathAnnotation: Bool
    private let checkHigherOrderFunctions: Bool

    var violations: [Violation] = []

    // Tracking state
    private var loopDepth: Int = 0
    private var hotPathStack: [Bool] = []
    private var loopSignalStack: [[String: Int]] = []
    private var loopSelfAccessStack: [Int] = []

    private var isInHotPath: Bool { hotPathStack.last ?? false }

    private static let referenceInitializerModules: [String: Set<String>] = [
        "NSObject": ["Foundation"],
        "UIView": ["UIKit"],
        "UIViewController": ["UIKit"],
        "NSView": ["AppKit"],
        "NSViewController": ["AppKit"],
        "NSMutableArray": ["Foundation"],
        "NSMutableDictionary": ["Foundation"],
        "NSMutableString": ["Foundation"],
        "DispatchQueue": ["Dispatch"],
        "OperationQueue": ["Foundation"],
        "URLSession": ["Foundation", "FoundationNetworking"],
        "CALayer": ["QuartzCore"],
        "CAAnimation": ["QuartzCore"],
        "SKNode": ["SpriteKit"],
        "SCNNode": ["SceneKit"]
    ]

    // Collection operations that are useful source-level traffic signals.
    // They are never reported as compiled retain/release operations.
    private let collectionTrafficMethods: Set<String> = [
        "append", "insert", "removeAll", "filter", "map", "compactMap",
        "flatMap", "reduce", "sorted", "reversed"
    ]

    init(
        sourceFile: SourceFile,
        maxRetainsInLoop: Int,
        checkClosureCaptures: Bool,
        checkPropertyAccess: Bool,
        checkArrayOperations: Bool,
        checkOptionalChaining: Bool,
        checkHotPaths: Bool,
        requireHotPathAnnotation: Bool,
        checkHigherOrderFunctions: Bool
    ) {
        self.sourceFile = sourceFile
        self.maxRetainsInLoop = maxRetainsInLoop
        self.checkClosureCaptures = checkClosureCaptures
        self.checkPropertyAccess = checkPropertyAccess
        self.checkArrayOperations = checkArrayOperations
        self.checkOptionalChaining = checkOptionalChaining
        self.checkHotPaths = checkHotPaths
        self.requireHotPathAnnotation = requireHotPathAnnotation
        self.checkHigherOrderFunctions = checkHigherOrderFunctions
        super.init(viewMode: .sourceAccurate)
    }

    // MARK: - Function Tracking

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        hotPathStack.append(checkHotPaths && HotPathAnnotation.isHotPath(node))
        return loopDepth > 0 ? .skipChildren : .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        hotPathStack.removeLast()
    }

    // MARK: - Loop Detection
    
    // For loops: visit the sequence expression BEFORE incrementing loopDepth
    // because the sequence is evaluated ONCE, not per iteration.
    // Example: `for x in items.sorted()` - sorted() is called once, not per iteration
    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        // First visit the sequence expression - it runs once before the loop
        walk(node.sequence)
        enterLoop()

        // Visit the pattern (usually just a simple identifier, safe to visit in loop context)
        walk(node.pattern)
        walk(node.body)
        exitLoop(at: node.positionAfterSkippingLeadingTrivia)

        // Skip automatic children traversal since we did it manually
        return .skipChildren
    }

    // While loops: visit the conditions BEFORE incrementing loopDepth
    // because `while let x = iterator.next()` evaluates next() per iteration,
    // but the condition setup itself is evaluated before the body
    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        // Visit conditions outside loop context - they're evaluated per iteration
        // but flagging them as "in loop" would be misleading since the user can't easily move them out
        // Actually, we SHOULD flag these since they run per iteration, but we'll be more lenient
        // and only flag obvious patterns inside the body
        walk(node.conditions)

        enterLoop()
        walk(node.body)
        exitLoop(at: node.positionAfterSkippingLeadingTrivia)

        return .skipChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        enterLoop()
        walk(node.body)
        exitLoop(at: node.positionAfterSkippingLeadingTrivia)

        // Visit condition outside loop context (it runs per iteration but at the end)
        walk(node.condition)

        return .skipChildren
    }

    // MARK: - Closure Detection

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        if checkClosureCaptures && loopDepth > 0 {
            // Check for self captures in closures inside loops
            checkClosureCapturesInLoop(node)
        }
        return loopDepth > 0 ? .skipChildren : .visitChildren
    }

    // MARK: - Member Access Detection

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        if loopDepth > 0 && checkPropertyAccess {
            // Track reference type property access in loops
            let memberName = node.declName.baseName.text

            // Check for self access
            if let base = node.base, base.description.trimmingCharacters(in: .whitespaces) == "self" {
                recordLoopSignal("self.\(memberName)")
                loopSelfAccessStack[loopSelfAccessStack.count - 1] += 1
            }

            // Optional chaining is only a source-level traffic signal here.
            if checkOptionalChaining && node.base?.description.contains("?") == true {
                recordLoopSignal("optional.\(memberName)")
            }
        }

        return .visitChildren
    }

    // MARK: - Function Call Detection

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if loopDepth > 0 && checkArrayOperations {
            // Check for array/collection operations that cause ARC churn
            if let memberAccess = node.calledExpression.as(MemberAccessExprSyntax.self) {
                let methodName = memberAccess.declName.baseName.text

                if collectionTrafficMethods.contains(methodName) {
                    let key = "arrayOp.\(methodName)"
                    recordLoopSignal(key)

                    // Higher-order functions are only flagged when explicitly enabled
                    // (they're common patterns that are often acceptable)
                    if checkHigherOrderFunctions && ["map", "filter", "compactMap", "flatMap", "reduce", "sorted"].contains(methodName) {
                        checkHigherOrderFunctionInLoop(node, methodName: methodName)
                    }
                }
            }
        }

        return .visitChildren
    }

    // MARK: - Variable Declaration Detection

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        if loopDepth > 0 {
            for binding in node.bindings {
                if let initializer = binding.initializer?.value {
                    checkInitializerForARCChurn(initializer)
                }
            }
        }

        return .visitChildren
    }

    // MARK: - Helper Methods

    private func enterLoop() {
        loopDepth += 1
        loopSignalStack.append([:])
        loopSelfAccessStack.append(0)
    }

    private func exitLoop(at position: AbsolutePosition) {
        checkLoopARCChurn(at: position)
        loopSignalStack.removeLast()
        loopSelfAccessStack.removeLast()
        loopDepth -= 1
    }

    private func checkLoopARCChurn(at position: AbsolutePosition) {
        guard let loopSignals = loopSignalStack.last,
              let selfAccessCount = loopSelfAccessStack.last else { return }
        guard !requireHotPathAnnotation || isInHotPath else { return }

        // Check for excessive reference/collection-operation signals in the loop.
        let totalAccesses = loopSignals.values.reduce(0, +)

        if totalAccesses > maxRetainsInLoop {
            let topOffenders = loopSignals
                .sorted {
                    if $0.value != $1.value {
                        return $0.value > $1.value
                    }
                    return $0.key < $1.key
                }
                .prefix(3)
                .map { "\($0.key): \($0.value)x" }
                .joined(separator: ", ")

            addViolation(
                at: position,
                message: "Hot-path loop contains \(totalAccesses) syntax-derived collection/reference-operation signals that may indicate repeated allocation, copying, or ARC traffic (threshold: \(maxRetainsInLoop)). Hot spots: \(topOffenders)",
                suggestion: "Measure the loop first; hoist only invariant collection work or cache values whose reference traffic is confirmed",
                severity: isInHotPath ? .error : .warning
            )
        }

        // Check for repeated self access
        if selfAccessCount > maxRetainsInLoop * 2 {
            addViolation(
                at: position,
                message: "Hot-path loop accesses 'self' \(selfAccessCount) times; syntax alone cannot prove whether this creates ARC traffic",
                suggestion: "Measure retain/release traffic before caching immutable properties in locals",
                severity: isInHotPath ? .error : .warning
            )
        }
    }

    private func recordLoopSignal(_ key: String) {
        guard !loopSignalStack.isEmpty else { return }
        loopSignalStack[loopSignalStack.count - 1][key, default: 0] += 1
    }

    private func checkClosureCapturesInLoop(_ closure: ClosureExprSyntax) {
        // Check capture list
        if let signature = closure.signature, let capture = signature.capture {
            let captureCount = capture.items.count

            if captureCount > 2 {
                addViolation(
                    at: closure.position,
                    message: "Closure in loop captures \(captureCount) values; syntax cannot establish whether a context allocation or ARC operation survives compilation",
                    suggestion: "Inspect compiler ownership evidence before changing capture or creation lifetime",
                    severity: isInHotPath ? .error : .warning
                )
            }

            // Check for strong self capture
            for item in capture.items {
                let captureText = item.description
                if captureText.contains("self") && !captureText.contains("weak") && !captureText.contains("unowned") {
                    addViolation(
                        at: closure.position,
                        message: "Strong self capture occurs in a loop-created closure; compiled retain/release traffic is unproven",
                        suggestion: "Measure capture traffic and preserve ownership semantics; hoist the closure or capture immutable values only when safe",
                        severity: .warning
                    )
                }
            }
        }

        // Check closure body for self references without capture list
        let closureSource = closure.description
        if closureSource.contains("self.") && closure.signature?.capture == nil {
            addViolation(
                at: closure.position,
                message: "Closure created in a loop implicitly captures self and may add retain/release traffic",
                suggestion: "Measure capture traffic and preserve ownership semantics; hoist the closure or capture immutable values only when safe",
                severity: isInHotPath ? .error : .warning
            )
        }
    }

    private func checkHigherOrderFunctionInLoop(_ call: FunctionCallExprSyntax, methodName: String) {
        // Higher-order functions create new collections and closures
        addViolation(
            at: call.position,
            message: "'\(methodName)' in a loop is a source-level intermediate-collection candidate; compiled materialisation is unproven",
            suggestion: "Measure this loop and hoist the operation only when its inputs are invariant across iterations",
            severity: isInHotPath ? .error : .warning
        )
    }

    private func checkInitializerForARCChurn(_ initializer: ExprSyntax) {
        guard let functionCall = initializer.as(FunctionCallExprSyntax.self),
              let typeName = knownReferenceInitializer(functionCall.calledExpression) else {
            return
        }
        addViolation(
            at: functionCall.position,
            message: "Explicit '\(typeName)' construction appears in a loop; a surviving heap allocation is not established without compiler/runtime evidence",
            suggestion: "Measure the loop; reuse or hoist the object only if its state and lifetime make that safe",
            severity: isInHotPath ? .error : .warning
        )
    }

    private func knownReferenceInitializer(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let name = reference.baseName.text
            return Self.referenceInitializerModules[name] == nil ? nil : name
        }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let base = member.base else {
            return nil
        }
        let name = member.declName.baseName.text
        if name == "init" {
            return knownReferenceInitializer(base)
        }
        guard let module = base.as(DeclReferenceExprSyntax.self)?.baseName.text,
              Self.referenceInitializerModules[name]?.contains(module) == true else {
            return nil
        }
        return name
    }

    private func addViolation(at position: AbsolutePosition, message: String, suggestion: String, severity: DiagnosticSeverity) {
        let location = sourceFile.location(for: position)
        let violation = ViolationBuilder(
            ruleId: "arc-churn",
            category: .performance,
            location: location
        )
        .message(message)
        .suggestFix(suggestion)
        .severity(severity)
        .build()

        violations.append(violation)
    }
}
