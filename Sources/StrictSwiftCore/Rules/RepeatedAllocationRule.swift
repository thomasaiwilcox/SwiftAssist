import Foundation
import SwiftSyntax

/// Rule that detects repeated allocations and performance anti-patterns
public final class RepeatedAllocationRule: Rule, Sendable {
    public var id: String { "repeated-allocation" }
    public var name: String { "Repeated Allocation" }
    public var description: String { "Detects repeated allocations and performance anti-patterns that can impact performance" }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let maxLoopAllocations = ruleConfig.parameter("maxLoopAllocations", defaultValue: 3)
        let checkArrayGrowth = ruleConfig.parameter("checkArrayGrowth", defaultValue: true)
        let checkClosureAllocation = ruleConfig.parameter("checkClosureAllocation", defaultValue: true)
        // `checkStringConcatenation` remains an accepted schema-v2 parameter for
        // compatibility. StringConcatenationLoopRule owns that analysis so the
        // same syntax does not produce overlapping findings from two rules.
        // The bounded pattern analyzer owns diagnostics for this rule.
        // AllocationTracker remains a public metrics API; its per-allocation
        // recommendations do not honor this rule's thresholds and would
        // duplicate the stronger loop-level findings below.
        let analyzer = AllocationPatternAnalyzer(
            sourceFile: sourceFile,
            ruleConfig: ruleConfig,
            maxLoopAllocations: maxLoopAllocations,
            checkArrayGrowth: checkArrayGrowth,
            checkClosureAllocation: checkClosureAllocation,
            annotationTracker: context.annotationTracker()
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }

}

/// Syntax analyzer for allocation pattern violations
private class AllocationPatternAnalyzer: SyntaxAnyVisitor {
    private static let allocationNames: Set<String> = [
        "String", "Data", "Array", "Dictionary", "Set",
        "NSMutableArray", "NSMutableDictionary", "NSMutableData", "NSMutableString",
        "DateFormatter", "NumberFormatter", "ByteCountFormatter", "MeasurementFormatter",
        "PersonNameComponentsFormatter", "DateComponentsFormatter", "DateIntervalFormatter",
        "ISO8601DateFormatter", "RelativeDateTimeFormatter", "JSONEncoder", "JSONDecoder",
        "PropertyListEncoder", "PropertyListDecoder", "NSRegularExpression", "NSCache",
        "NSURLSession"
    ]

    private static let reusableAllocationNames: Set<String> = [
        "DateFormatter", "NumberFormatter", "ByteCountFormatter", "MeasurementFormatter",
        "PersonNameComponentsFormatter", "DateComponentsFormatter", "DateIntervalFormatter",
        "ISO8601DateFormatter", "RelativeDateTimeFormatter", "JSONEncoder", "JSONDecoder",
        "PropertyListEncoder", "PropertyListDecoder", "NSRegularExpression", "NSURLSession"
    ]

    private static let recognizedModuleQualifiers: Set<String> = ["Foundation", "Swift"]
    private static let shadowingSymbolKinds: Set<SymbolKind> = [
        .class, .struct, .enum, .actor, .function, .variable, .typeAlias
    ]

    private struct LoopContext {
        let location: Location
        let threshold: Int
        let isPerformanceCritical: Bool
        var allocationCount = 0
        var reusableAllocations: Set<String> = []
        var largestArrayLiteral = 0
    }

    private let sourceFile: SourceFile
    private let ruleConfig: RuleSpecificConfiguration
    private let maxLoopAllocations: Int
    private let checkArrayGrowth: Bool
    private let checkClosureAllocation: Bool
    private let annotationTracker: AnnotationScopeTracker
    private let shadowedAllocationNames: Set<String>

    var violations: [Violation] = []
    private var loopContexts: [LoopContext] = []

    private var inLoop: Bool { !loopContexts.isEmpty }

    init(
        sourceFile: SourceFile,
        ruleConfig: RuleSpecificConfiguration,
        maxLoopAllocations: Int,
        checkArrayGrowth: Bool,
        checkClosureAllocation: Bool,
        annotationTracker: AnnotationScopeTracker
    ) {
        self.sourceFile = sourceFile
        self.ruleConfig = ruleConfig
        self.maxLoopAllocations = maxLoopAllocations
        self.checkArrayGrowth = checkArrayGrowth
        self.checkClosureAllocation = checkClosureAllocation
        self.annotationTracker = annotationTracker
        self.shadowedAllocationNames = Set(sourceFile.symbols.compactMap { symbol in
            guard Self.shadowingSymbolKinds.contains(symbol.kind),
                  Self.allocationNames.contains(symbol.name) else {
                return nil
            }
            return symbol.name
        })
        super.init(viewMode: .sourceAccurate)
    }

    // MARK: - Loop Tracking

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        // The sequence is evaluated once before iteration, so allocations there
        // do not belong to the repeated body work.
        walk(node.sequence)
        enterLoop(at: node.positionAfterSkippingLeadingTrivia)
        walk(node.pattern)
        if let whereClause = node.whereClause {
            walk(whereClause)
        }
        walk(node.body)
        exitLoop()
        return .skipChildren
    }

    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        enterLoop(at: node.positionAfterSkippingLeadingTrivia)
        walk(node.conditions)
        walk(node.body)
        exitLoop()
        return .skipChildren
    }

    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        enterLoop(at: node.positionAfterSkippingLeadingTrivia)
        walk(node.body)
        walk(node.condition)
        exitLoop()
        return .skipChildren
    }

    // MARK: - Allocation Pattern Analysis

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let calledFunction = node.calledExpression.trimmedDescription

        if let allocationName = recognizedAllocationName(from: calledFunction) {
            trackAllocation(location: node.position)
            if inLoop && Self.reusableAllocationNames.contains(allocationName) {
                loopContexts[loopContexts.count - 1].reusableAllocations.insert(allocationName)
            }
        }

        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        if checkClosureAllocation {
            // Only track heavy closures (with capture lists that might have reference cycles)
            // Most closures in loops are optimized by the compiler (inlined, stack-allocated)
            // Don't flag every closure - that creates too many false positives
            if let captureList = node.signature?.capture {
                // Check if capture list has items that could cause heap allocation
                if !captureList.items.isEmpty {
                    trackAllocation(location: node.position)
                }
            }
        }

        return .visitChildren
    }

    override func visit(_ node: ArrayExprSyntax) -> SyntaxVisitorContinueKind {
        trackAllocation(location: node.position)
        if inLoop && checkArrayGrowth {
            let maximum = ruleConfig.parameter("maxArrayLiteralSize", defaultValue: 10)
            if node.elements.count > maximum {
                loopContexts[loopContexts.count - 1].largestArrayLiteral = max(
                    loopContexts[loopContexts.count - 1].largestArrayLiteral,
                    node.elements.count
                )
            }
        }
        return .skipChildren
    }

    override func visit(_ node: DictionaryExprSyntax) -> SyntaxVisitorContinueKind {
        trackAllocation(location: node.position)
        return .skipChildren
    }

    // MARK: - Helper Methods

    private func enterLoop(at position: AbsolutePosition) {
        let location = sourceFile.location(for: position)
        let isPerformanceCritical =
            annotationTracker.isInScope(
                annotation: .performanceCritical,
                file: sourceFile.url,
                line: location.line
            ) || annotationTracker.isInScope(
                annotation: .hotPath,
                file: sourceFile.url,
                line: location.line
            )
        loopContexts.append(
            LoopContext(
                location: location,
                threshold: isPerformanceCritical ? max(1, maxLoopAllocations / 2) : maxLoopAllocations,
                isPerformanceCritical: isPerformanceCritical
            )
        )
    }

    private func exitLoop() {
        guard let loop = loopContexts.popLast() else { return }
        let reusable = loop.reusableAllocations.sorted()
        guard let message = findingMessage(for: loop, reusable: reusable) else { return }

        var builder = ViolationBuilder(
            ruleId: "repeated-allocation",
            category: .performance,
            location: loop.location
        )
        .message(message)
        .suggestFix(suggestion(hasReusableAllocations: !reusable.isEmpty))
        .addSupportingContext(key: "allocationCount", value: String(loop.allocationCount))
        .addSupportingContext(key: "maximum", value: String(loop.threshold))
        if !reusable.isEmpty {
            builder = builder.addSupportingContext(
                key: "reusableAllocations",
                value: reusable.joined(separator: ",")
            )
        }
        if loop.largestArrayLiteral > 0 {
            builder = builder.addSupportingContext(
                key: "largestArrayLiteral",
                value: String(loop.largestArrayLiteral)
            )
        }

        violations.append(builder.severity(.warning).build())
    }

    private func findingMessage(for loop: LoopContext, reusable: [String]) -> String? {
        // A raw constructor count does not prove that any value is invariant or
        // reusable. Treat it as a lead only when the author explicitly marks
        // the loop's scope as performance-critical.
        let exceedsThreshold = loop.isPerformanceCritical && loop.allocationCount > loop.threshold
        if exceedsThreshold {
            var details: [String] = []
            if !reusable.isEmpty {
                details.append("reusable helpers: \(reusable.joined(separator: ", "))")
            }
            if loop.largestArrayLiteral > 0 {
                details.append("largest array literal: \(loop.largestArrayLiteral) elements")
            }
            let contextNote = " (stricter threshold in @PerformanceCritical/@HotPath code)"
            let detail = details.isEmpty ? "" : "; " + details.joined(separator: "; ")
            return "Loop contains \(loop.allocationCount) allocation signals, " +
                "exceeding maximum \(loop.threshold)\(contextNote)\(detail)"
        }
        if !reusable.isEmpty {
            return "Loop constructs reusable helper allocations per iteration: " +
                reusable.joined(separator: ", ")
        }
        if loop.largestArrayLiteral > 0 {
            return "Loop creates a \(loop.largestArrayLiteral)-element array literal per iteration"
        }
        return nil
    }

    private func suggestion(hasReusableAllocations: Bool) -> String {
        if hasReusableAllocations {
            return "Construct reusable helpers before the loop and reuse them"
        }
        return "Move invariant allocations outside the loop or reuse allocated storage"
    }

    private func trackAllocation(location: AbsolutePosition) {
        guard !loopContexts.isEmpty else { return }
        let locationInfo = sourceFile.location(for: location)

        // Skip aggregate accounting in @TestOnly code.
        guard !annotationTracker.isInScope(
            annotation: .testOnly,
            file: sourceFile.url,
            line: locationInfo.line
        ) else {
            return
        }

        loopContexts[loopContexts.count - 1].allocationCount += 1
    }

    private func recognizedAllocationName(from calledExpression: String) -> String? {
        let components = calledExpression.split(separator: ".", omittingEmptySubsequences: false)
        guard let leaf = components.last.map(String.init), Self.allocationNames.contains(leaf) else {
            return nil
        }
        if components.count == 1 {
            return shadowedAllocationNames.contains(leaf) ? nil : leaf
        }
        guard components.count == 2,
              let qualifier = components.first.map(String.init),
              Self.recognizedModuleQualifiers.contains(qualifier) else {
            return nil
        }
        return leaf
    }

}
