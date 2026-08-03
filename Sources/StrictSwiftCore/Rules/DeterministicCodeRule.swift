import Foundation
import SwiftSyntax

/// Advisory review leads for implicit clocks, UUIDs, and randomness in test code.
public final class DeterministicCodeRule: Rule, @unchecked Sendable {
    public var id: String { "deterministic-code" }
    public var name: String { "Test Nondeterminism" }
    public var description: String { "Advises on implicit clocks and randomness in tests" }
    public var category: RuleCategory { .testing }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let analyzer = DeterministicCodeAnalyzer(sourceFile: sourceFile)
        analyzer.walk(sourceFile.tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift" && sourceFile.isTestSource
    }
}

/// Analyzes non-deterministic code patterns
private class DeterministicCodeAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Extract the function name being called
        let calleeName = extractCalleeName(from: node)
        
        // Check for non-deterministic patterns
        if let operation = detectNonDeterministicOperation(calleeName: calleeName, node: node) {
            let location = sourceFile.location(of: node)
            
            let violation = ViolationBuilder(
                ruleId: "deterministic-code",
                category: .testing,
                location: location
            )
            .message("Test uses implicit nondeterminism '\(operation)'; review whether a clock or generator should be injected")
            .severity(.warning)
            .addContext(key: "operation", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    /// Extract the callee name from a function call expression
    private func extractCalleeName(from node: FunctionCallExprSyntax) -> String {
        // Handle different callee types
        if let identExpr = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            return identExpr.baseName.text
        } else if let memberExpr = node.calledExpression.as(MemberAccessExprSyntax.self) {
            return memberExpr.declName.baseName.text
        } else if let genericExpr = node.calledExpression.as(GenericSpecializationExprSyntax.self) {
            if let identExpr = genericExpr.expression.as(DeclReferenceExprSyntax.self) {
                return identExpr.baseName.text
            } else if let memberExpr = genericExpr.expression.as(MemberAccessExprSyntax.self) {
                return memberExpr.declName.baseName.text
            }
        }
        
        // Return full description as fallback
        return node.calledExpression.description.trimmingCharacters(in: .whitespaces)
    }
    
    /// Detect non-deterministic operations
    /// Returns the operation name if non-deterministic, nil otherwise
    private func detectNonDeterministicOperation(calleeName: String, node: FunctionCallExprSyntax) -> String? {
        // Pattern 1: Date() initializer
        if calleeName == "Date" && node.arguments.isEmpty {
            // Check if it's a member access or standalone
            if let _ = node.calledExpression.as(DeclReferenceExprSyntax.self) {
                return "Date()"
            }
        }
        
        // Pattern 2: UUID() initializer
        if calleeName == "UUID" && node.arguments.isEmpty {
            if node.calledExpression.is(DeclReferenceExprSyntax.self),
               !isUsedOnlyAsPathComponent(node) {
                return "UUID()"
            }
        }
        
        // Pattern 3: random() method calls (Int.random, Double.random, etc.)
        if calleeName == "random" {
            return extractFullExpression(from: node)
        }
        
        // Pattern 4: arc4random and related functions
        if calleeName.hasPrefix("arc4random") {
            return calleeName + "()"
        }
        
        // Pattern 5: randomElement() on collections
        if calleeName == "randomElement" {
            return extractFullExpression(from: node)
        }
        
        return nil
    }

    /// A UUID used solely as an appended path component gives a test fixture a
    /// collision-resistant location; it does not influence the behavior under test.
    /// Filesystem isolation remains the responsibility of `test-isolation`.
    private func isUsedOnlyAsPathComponent(_ node: FunctionCallExprSyntax) -> Bool {
        var ancestor = node.parent
        while let syntax = ancestor {
            if let call = syntax.as(FunctionCallExprSyntax.self),
               let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.text == "appendingPathComponent" {
                let uuidRange = node.positionAfterSkippingLeadingTrivia..<node.endPositionBeforeTrailingTrivia
                return call.arguments.contains(where: { argument in
                    let argumentStart = argument.expression.positionAfterSkippingLeadingTrivia
                    let argumentEnd = argument.expression.endPositionBeforeTrailingTrivia
                    return argumentStart <= uuidRange.lowerBound
                        && uuidRange.upperBound <= argumentEnd
                })
            }
            if syntax.is(CodeBlockItemSyntax.self) || syntax.is(DeclSyntax.self) {
                return false
            }
            ancestor = syntax.parent
        }
        return false
    }
    
    /// Extract full expression for better error messages
    private func extractFullExpression(from node: FunctionCallExprSyntax) -> String {
        let expr = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
        // Limit length for readability
        if expr.count > 50 {
            return String(expr.prefix(47)) + "..."
        }
        return expr
    }
}
