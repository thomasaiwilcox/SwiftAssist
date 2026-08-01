import Foundation
import SwiftSyntax

/// Rule that detects container allocations inside loops that can cause performance issues
public final class ContainerInLoopRule: Rule, @unchecked Sendable {
    public var id: String { "container-in-loop" }
    public var name: String { "Container Allocation in Loop" }
    public var description: String { "Detects array, dictionary, or set initialization inside loops that can cause repeated allocations" }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let analyzer = ContainerInLoopAnalyzer(sourceFile: sourceFile)
        analyzer.walk(sourceFile.tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes container allocations inside loops
private class ContainerInLoopAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []
    private var loopDepth = 0
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    // MARK: - Loop Tracking
    
    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        // The sequence is evaluated once when this loop begins. It is only a
        // repeated allocation when this `for` itself is nested in another
        // loop, in which case the existing outer depth remains visible here.
        walk(node.sequence)

        loopDepth += 1
        if let whereClause = node.whereClause {
            walk(whereClause)
        }
        walk(node.body)
        loopDepth -= 1

        return .skipChildren
    }
    
    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        loopDepth += 1
        return .visitChildren
    }
    
    override func visitPost(_ node: WhileStmtSyntax) {
        loopDepth -= 1
    }
    
    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        loopDepth += 1
        return .visitChildren
    }
    
    override func visitPost(_ node: RepeatStmtSyntax) {
        loopDepth -= 1
    }
    
    // MARK: - Container Detection
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard loopDepth > 0 else { return .visitChildren }
        
        // Check for container initializers: Array(), Dictionary(), Set()
        let calleeName = node.calledExpression.description.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if calleeName.starts(with: "Array") || calleeName == "[" ||
           calleeName.starts(with: "Dictionary") || calleeName.starts(with: "[") ||
           calleeName.starts(with: "Set") {
            // Empty standard-library containers do not allocate backing
            // storage. This covers Array(), Set(), Dictionary(), and similar
            // empty initializers used as cheap defaults inside loops.
            guard !node.arguments.isEmpty else { return .visitChildren }
            
            // Additional check: ensure it's actually an initialization
            // Skip if it's a method call on an existing instance (e.g., array.append)
            if let _ = node.calledExpression.as(MemberAccessExprSyntax.self) {
                // This is a method call, not initialization
                return .visitChildren
            }
            
            let containerType = extractContainerType(from: calleeName)
            let location = sourceFile.location(of: node)
            
            let violation = ViolationBuilder(
                ruleId: "container-in-loop",
                category: .performance,
                location: location
            )
            .message("Non-empty '\(containerType)' construction inside a loop may allocate backing storage repeatedly")
            .severity(.warning)
            .addContext(key: "container_type", value: containerType)
            .addContext(key: "loop_depth", value: String(loopDepth))
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    override func visit(_ node: ArrayExprSyntax) -> SyntaxVisitorContinueKind {
        guard loopDepth > 0, !node.elements.isEmpty else { return .visitChildren }
        
        let location = sourceFile.location(of: node)
        
        let violation = ViolationBuilder(
            ruleId: "container-in-loop",
            category: .performance,
            location: location
        )
        .message("Non-empty 'Array' literal inside a loop may allocate backing storage repeatedly")
        .severity(.warning)
        .addContext(key: "container_type", value: "Array")
        .addContext(key: "loop_depth", value: String(loopDepth))
        .build()
        
        violations.append(violation)
        
        return .visitChildren
    }
    
    override func visit(_ node: DictionaryExprSyntax) -> SyntaxVisitorContinueKind {
        guard loopDepth > 0, node.trimmedDescription != "[:]" else { return .visitChildren }
        
        let location = sourceFile.location(of: node)
        
        let violation = ViolationBuilder(
            ruleId: "container-in-loop",
            category: .performance,
            location: location
        )
        .message("Non-empty 'Dictionary' literal inside a loop may allocate backing storage repeatedly")
        .severity(.warning)
        .addContext(key: "container_type", value: "Dictionary")
        .addContext(key: "loop_depth", value: String(loopDepth))
        .build()
        
        violations.append(violation)
        
        return .visitChildren
    }
    
    // MARK: - Helper Methods
    
    private func extractContainerType(from callee: String) -> String {
        if callee.starts(with: "Array") || callee == "[" {
            return "Array"
        } else if callee.starts(with: "Dictionary") {
            return "Dictionary"
        } else if callee.starts(with: "Set") {
            return "Set"
        }
        return "Container"
    }
}
