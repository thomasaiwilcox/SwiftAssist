import Foundation
import SwiftSyntax
import SwiftParser

/// Example rule demonstrating annotation-aware analysis
/// Flags allocations inside @PerformanceCritical functions
/// SAFETY: @unchecked Sendable is safe because this rule has no mutable state
public final class AnnotationAwareAllocationRule: Rule, @unchecked Sendable {
    public static let version = "1.0.0"
    public var id: String { "annotation-aware-allocation" }
    public var name: String { "Annotation-Aware Allocation" }
    public var description: String { "Detects allocations in @PerformanceCritical annotated code" }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        // Get annotation tracker from context
        let annotationTracker = context.annotationTracker()
        
        let analyzer = AllocationAnalyzer(
            sourceFile: sourceFile,
            annotationTracker: annotationTracker
        )
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes allocations in performance-critical code
private class AllocationAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let annotationTracker: AnnotationScopeTracker
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile, annotationTracker: AnnotationScopeTracker) {
        self.sourceFile = sourceFile
        self.annotationTracker = annotationTracker
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: ArrayExprSyntax) -> SyntaxVisitorContinueKind {
        checkAllocation(node, type: "array literal")
        return .visitChildren
    }
    
    override func visit(_ node: DictionaryExprSyntax) -> SyntaxVisitorContinueKind {
        checkAllocation(node, type: "dictionary literal")
        return .visitChildren
    }
    
    private func checkAllocation(_ node: some SyntaxProtocol, type: String) {
        let location = sourceFile.location(of: node)
        
        // Check if we're in a @PerformanceCritical scope
        if annotationTracker.isInScope(
            annotation: .performanceCritical,
            file: sourceFile.url,
            line: location.line
        ) {
            let violation = ViolationBuilder(
                ruleId: "annotation-aware-allocation",
                category: .performance,
                location: location
            )
            .message("Allocation (\(type)) detected in @PerformanceCritical code; consider preallocating or using stack-based alternatives")
            .severity(.warning)
            .addContext(key: "allocation_type", value: type)
            .addContext(key: "in_annotation", value: "@PerformanceCritical")
            .build()
            
            violations.append(violation)
        }
    }
}
