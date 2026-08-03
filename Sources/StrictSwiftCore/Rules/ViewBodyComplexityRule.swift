import Foundation
import SwiftSyntax

/// Rule that detects overly complex SwiftUI View body properties
public final class ViewBodyComplexityRule: Rule, Sendable {
    public var id: String { "swiftui-view-body-complexity" }
    public var name: String { "View Body Complexity" }
    public var description: String { "Detects overly complex SwiftUI View body properties that should be extracted" }
    public var category: RuleCategory { .complexity }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        // Get configuration
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        // Get max complexity threshold from configuration (default: 10)
        let threshold = ruleConfig.parameter("maxComplexity", defaultValue: 10)
        
        let analyzer = ViewBodyComplexityAnalyzer(
            sourceFile: sourceFile,
            severity: ruleConfig.severity,
            threshold: threshold
        )
        analyzer.walk(sourceFile.tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes SwiftUI View body complexity
private class ViewBodyComplexityAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let threshold: Int
    var violations: [Violation] = []
    
    private var isInViewStruct = false
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity, threshold: Int) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.threshold = threshold
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check if this struct conforms to View protocol
        isInViewStruct = conformsToView(node)
        return .visitChildren
    }
    
    override func visitPost(_ node: StructDeclSyntax) {
        isInViewStruct = false
    }
    
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard isInViewStruct else { return .skipChildren }
        
        // Check if this is the "body" property
        let isBody = isBodyProperty(node)
        if isBody {
            // Calculate complexity by walking the entire variable declaration
            var complexity = 1  // Base complexity
            let visitor = ComplexityCountingVisitor()
            visitor.walk(node)
            complexity += visitor.decisionPointCount
            
            if complexity > threshold {
                let location = sourceFile.location(of: node)
                
                let violation = ViolationBuilder(
                    ruleId: "swiftui-view-body-complexity",
                    category: .complexity,
                    location: location
                )
                .message("View body has complexity of \(complexity), which exceeds threshold of \(threshold)")
                .suggestFix("Extract subviews into separate computed properties or View types")
                .severity(severity)
                .build()
                
                violations.append(violation)
            }
        }
        
        return .skipChildren
    }
    
    private func conformsToView(_ structDecl: StructDeclSyntax) -> Bool {
        guard let inheritanceClause = structDecl.inheritanceClause else {
            return false
        }
        
        for inheritance in inheritanceClause.inheritedTypes {
            let typeName = inheritance.type.trimmedDescription
            if typeName == "View" || typeName.hasSuffix(".View") {
                return true
            }
        }
        
        return false
    }
    
    private func isBodyProperty(_ varDecl: VariableDeclSyntax) -> Bool {
        for binding in varDecl.bindings {
            if let pattern = binding.pattern.as(IdentifierPatternSyntax.self) {
                if pattern.identifier.text == "body" {
                    return true
                }
            }
        }
        return false
    }
}

/// Visitor to count decision points for cyclomatic complexity
private class ComplexityCountingVisitor: SyntaxAnyVisitor {
    var decisionPointCount = 0
    
    init() {
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: IfExprSyntax) -> SyntaxVisitorContinueKind {
        decisionPointCount += 1
        return .visitChildren
    }
    
    override func visit(_ node: GuardStmtSyntax) -> SyntaxVisitorContinueKind {
        decisionPointCount += 1
        return .visitChildren
    }
    
    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        decisionPointCount += 1
        return .visitChildren
    }
    
    override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
        decisionPointCount += 1
        return .visitChildren
    }
    
    override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
        decisionPointCount += 1
        return .visitChildren
    }
    
    override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind {
        // Each case adds to complexity
        decisionPointCount += node.cases.count
        return .visitChildren
    }
    
    override func visit(_ node: TernaryExprSyntax) -> SyntaxVisitorContinueKind {
        decisionPointCount += 1
        return .visitChildren
    }

    override func visit(_ node: UnresolvedTernaryExprSyntax) -> SyntaxVisitorContinueKind {
        decisionPointCount += 1
        return .visitChildren
    }
    
    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        if node.questionOrExclamationMark != nil {
            decisionPointCount += 1
        }
        return .visitChildren
    }
}
