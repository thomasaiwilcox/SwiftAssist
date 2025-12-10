import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects await calls inside critical sections that can cause deadlocks
public final class CriticalSectionAwaitRule: Rule, @unchecked Sendable {
    public var id: String { "critical-section-await" }
    public var name: String { "Critical Section Await" }
    public var description: String { "Detects await calls inside critical sections (locks, semaphores) that can cause deadlocks or performance issues" }
    public var category: RuleCategory { .concurrency }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = CriticalSectionAwaitAnalyzer(sourceFile: sourceFile)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes await usage inside critical sections
private class CriticalSectionAwaitAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []
    private var criticalSectionDepth = 0
    private var criticalSectionType: String?
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    // Track critical section entry via lock/semaphore calls
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let calleeName = extractCalleeName(from: node)
        
        // Check for critical section entry
        if isCriticalSectionEntry(calleeName) {
            criticalSectionDepth += 1
            if criticalSectionType == nil {
                criticalSectionType = calleeName
            }
        }
        
        // Check for critical section exit
        if isCriticalSectionExit(calleeName) {
            if criticalSectionDepth > 0 {
                criticalSectionDepth -= 1
                if criticalSectionDepth == 0 {
                    criticalSectionType = nil
                }
            }
        }
        
        return .visitChildren
    }
    
    // Detect await expressions
    override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
        if criticalSectionDepth > 0 {
            let location = sourceFile.location(of: node)
            let sectionType = criticalSectionType ?? "critical section"
            
            let violation = ViolationBuilder(
                ruleId: "critical-section-await",
                category: .concurrency,
                location: location
            )
            .message("Await call inside \(sectionType) can cause deadlocks or performance issues; consider restructuring to avoid blocking")
            .severity(.error)
            .addContext(key: "critical_section_type", value: sectionType)
            .addContext(key: "nesting_depth", value: String(criticalSectionDepth))
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    // MARK: - Helper Methods
    
    private func extractCalleeName(from node: FunctionCallExprSyntax) -> String {
        if let identExpr = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            return identExpr.baseName.text
        } else if let memberExpr = node.calledExpression.as(MemberAccessExprSyntax.self) {
            return memberExpr.declName.baseName.text
        }
        return node.calledExpression.description.trimmingCharacters(in: .whitespaces)
    }
    
    private func isCriticalSectionEntry(_ name: String) -> Bool {
        // Lock acquisition
        if name == "lock" || name == "wait" || name == "enter" {
            return true
        }
        // NSLock methods
        if name == "withLock" {
            return true
        }
        // Semaphore wait
        if name == "signal" {
            return false // signal is exit, not entry
        }
        return false
    }
    
    private func isCriticalSectionExit(_ name: String) -> Bool {
        return name == "unlock" || name == "signal" || name == "leave"
    }
}
