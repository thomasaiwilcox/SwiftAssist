import Foundation
import SwiftSyntax

/// Requires documentation for unsafe operations explaining why they are safe
/// 
/// This rule detects various unsafe Swift operations and requires a `// SAFETY:` comment
/// immediately before the operation explaining why it is safe. Covered operations include:
/// - Force unwrap (!)  on Optional types
/// - Force try (try!) on throwing operations
/// - unsafelyUnwrapped property access
/// - Unsafe pointer operations (UnsafePointer, UnsafeMutablePointer, etc.)
/// - unsafeBitCast() function calls
///
/// **Limitation**: Force cast (as!) is not currently detected due to SwiftSyntax limitations.
/// UnresolvedAsExprSyntax nodes are not reliably visited in the syntax tree visitor pattern.
/// This will be addressed in a future update.
public final class UnsafeDocumentationRule: Rule {
    public var id: String { "unsafe-documentation" }
    public var name: String { "Unsafe Documentation" }
    public var description: String { "Requires documentation for unsafe operations explaining why they are safe" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        var violations: [Violation] = []
        let tree = sourceFile.tree

        let visitor = UnsafeDocumentationVisitor(sourceFile: sourceFile)
        visitor.walk(tree)
        violations = visitor.violations

        return violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Syntax visitor that finds unsafe operations without SAFETY comments
private final class UnsafeDocumentationVisitor: SyntaxVisitor {
    let sourceFile: SourceFile
    var violations: [Violation] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for force cast (as!) in sequence expressions
        // In SwiftSyntax, "as!" appears as part of a SequenceExpr
        let exprText = node.description
        if exprText.contains("as!") {
            // Verify it's actually a force cast
            for element in node.elements {
                if let unresolvedAs = element.as(UnresolvedAsExprSyntax.self) {
                    let asText = unresolvedAs.asKeyword.text
                    if asText.contains("!") || asText == "as!" {
                        if !hasSafetyComment(node) {
                            let location = sourceFile.location(of: unresolvedAs)
                            let operation = exprText.trimmingCharacters(in: .whitespacesAndNewlines)
                            
                            let violation = ViolationBuilder(
                                ruleId: "unsafe-documentation",
                                category: .safety,
                                location: location
                            )
                            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
                            .severity(.warning)
                            .addContext(key: "operation", value: "force_cast")
                            .addContext(key: "expression", value: operation)
                            .build()
                            
                            violations.append(violation)
                        }
                        break
                    }
                }
            }
        }
        return .visitChildren
    }

    override func visit(_ node: ForceUnwrapExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for force unwrap (!)
        if !hasSafetyComment(node) {
            let location = sourceFile.location(of: node)
            let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
            
            let violation = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
            .severity(.warning)
            .addContext(key: "operation", value: "force_unwrap")
            .addContext(key: "expression", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if this is a force try (try!)
        guard let mark = node.questionOrExclamationMark,
              mark.tokenKind == .exclamationMark else {
            return .visitChildren
        }
        
        if !hasSafetyComment(node) {
            let location = sourceFile.location(of: node)
            let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
            
            let violation = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
            .severity(.warning)
            .addContext(key: "operation", value: "force_try")
            .addContext(key: "expression", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    override func visit(_ node: UnresolvedAsExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if this is a force cast (as!)
        let asText = node.asKeyword.text
        if asText == "as!" {
            if !hasSafetyComment(node) {
                let location = sourceFile.location(of: node)
                let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
                
                let violation = ViolationBuilder(
                    ruleId: "unsafe-documentation",
                    category: .safety,
                    location: location
                )
                .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
                .severity(.warning)
                .addContext(key: "operation", value: "force_cast")
                .addContext(key: "expression", value: operation)
                .build()
                
                violations.append(violation)
            }
        }
        
        return .visitChildren
    }

    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if this is a force cast (as!)
        guard node.asKeyword.tokenKind == .keyword(.as),
              let mark = node.questionOrExclamationMark,
              mark.tokenKind == .exclamationMark else {
            return .visitChildren
        }
        
        if !hasSafetyComment(node) {
            let location = sourceFile.location(of: node)
            let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
            
            let violation = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
            .severity(.warning)
            .addContext(key: "operation", value: "force_cast")
            .addContext(key: "expression", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let callText = node.calledExpression.description.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Check for various unsafe operations
        let isUnsafeOperation = callText == "unsafeBitCast" ||
                                callText.contains("unsafelyUnwrapped") ||
                                callText.contains("UnsafePointer") ||
                                callText.contains("UnsafeMutablePointer") ||
                                callText.contains("UnsafeRawPointer") ||
                                callText.contains("UnsafeMutableRawPointer") ||
                                callText.contains("UnsafeBufferPointer") ||
                                callText.contains("UnsafeMutableBufferPointer")
        
        if isUnsafeOperation && !hasSafetyComment(node) {
            let location = sourceFile.location(of: node)
            let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
            
            let violation = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
            .severity(.warning)
            .addContext(key: "operation", value: "unsafe_pointer_or_function")
            .addContext(key: "expression", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for .unsafelyUnwrapped
        if node.declName.baseName.text == "unsafelyUnwrapped" {
            if !hasSafetyComment(node) {
                let location = sourceFile.location(of: node)
                let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
                
                let violation = ViolationBuilder(
                    ruleId: "unsafe-documentation",
                    category: .safety,
                    location: location
                )
                .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
                .severity(.warning)
                .addContext(key: "operation", value: "unsafely_unwrapped")
                .addContext(key: "expression", value: operation)
                .build()
                
                violations.append(violation)
            }
        }
        
        return .visitChildren
    }

    /// Checks if a node has a SAFETY comment on the immediately preceding line
    /// The comment may be on the node itself or on its parent statement node
    private func hasSafetyComment<T: SyntaxProtocol>(_ node: T) -> Bool {
        // Check the node's own trivia first
        if checkTriviaForSafety(node.leadingTrivia) {
            return true
        }
        
        // Walk up the parent chain to find statement-level nodes that might have the trivia
        var current: Syntax? = Syntax(node)
        var depth = 0
        while current != nil && depth < 10 {
            // Check common statement types that hold trivia
            if let varDecl = current?.as(VariableDeclSyntax.self) {
                if checkTriviaForSafety(varDecl.leadingTrivia) {
                    return true
                }
            }
            if let funcCall = current?.as(FunctionCallExprSyntax.self) {
                if checkTriviaForSafety(funcCall.leadingTrivia) {
                    return true
                }
            }
            if let codeBlockItem = current?.as(CodeBlockItemSyntax.self) {
                if checkTriviaForSafety(codeBlockItem.leadingTrivia) {
                    return true
                }
            }
            if let exprStmt = current?.as(ExpressionStmtSyntax.self) {
                if checkTriviaForSafety(exprStmt.leadingTrivia) {
                    return true
                }
            }
            
            current = current?.parent
            depth += 1
        }
        
        return false
    }
    
    /// Checks if trivia contains a SAFETY comment
    private func checkTriviaForSafety(_ trivia: Trivia) -> Bool {
        let triviaText = trivia.description
        let uppercasedTrivia = triviaText.uppercased()
        
        // Check if there's a SAFETY comment (case-insensitive)
        // It must be in a comment format (// or /* */)
        if uppercasedTrivia.contains("SAFETY") {
            // Verify it's actually in a comment, not just random text
            let lines = triviaText.split(separator: "\n", omittingEmptySubsequences: false)
            
            // Check if any line contains a SAFETY comment
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let upper = trimmed.uppercased()
                // Check for line comment
                if (trimmed.hasPrefix("//") && upper.contains("SAFETY")) ||
                   (trimmed.hasPrefix("/*") && upper.contains("SAFETY")) {
                    return true
                }
            }
        }
        
        return false
    }
}
