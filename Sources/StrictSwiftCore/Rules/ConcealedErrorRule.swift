import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects errors that are caught but not properly handled
///
/// Flags patterns like:
/// - Empty catch blocks
/// - Catch blocks with only logging
/// - Errors swallowed without propagation or recovery
public final class ConcealedErrorRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "concealed-error" }
    public var name: String { "Concealed Error" }
    public var description: String { "Detects errors that are caught but not properly handled; encourages explicit error propagation or recovery" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = ConcealedErrorAnalyzer(sourceFile: sourceFile, severity: ruleConfig.severity)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes error handling patterns
private class ConcealedErrorAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        // Check if catch block is empty or only contains logging
        if isConcealedError(node) {
            let location = sourceFile.location(of: node)
            
            let violation = ViolationBuilder(
                ruleId: "concealed-error",
                category: .safety,
                location: location
            )
            .message("Error is caught but not properly handled; empty or logging-only catch blocks conceal failures")
            .suggestFix("Propagate the error with 'throw', return a Result type, or implement proper recovery logic")
            .severity(severity)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    private func isConcealedError(_ node: CatchClauseSyntax) -> Bool {
        let body = node.body
        let statements = body.statements
        
        // Empty catch block
        if statements.isEmpty {
            return true
        }
        
        // Check for error propagation (throw or return) - these are valid patterns
        let hasErrorPropagation = statements.contains { statement in
            isThrowStatement(statement) || isReturnStatement(statement)
        }
        
        if hasErrorPropagation {
            // Error is properly propagated or returned
            return false
        }
        
        // Check if only contains logging or comments
        let hasRealWork = statements.contains { statement in
            !isLoggingStatement(statement) && !isCommentOnly(statement)
        }
        
        if !hasRealWork {
            // Only logging, no real handling
            return true
        }
        
        // If there's real work but no error propagation, check if it's proper recovery
        // Only flag if it's truly minimal (1-2 statements) and looks suspicious
        if statements.count <= 2 {
            // This is a heuristic - if it's just assignment or simple operations,
            // it's likely not proper recovery
            let hasProperRecovery = statements.contains { statement in
                isComplexRecoveryLogic(statement)
            }
            
            if !hasProperRecovery {
                return true
            }
        }
        
        return false
    }
    
    private func isLoggingStatement(_ statement: CodeBlockItemSyntax) -> Bool {
        let text = statement.description.lowercased()
        return text.contains("print(") || 
               text.contains("log(") || 
               text.contains("logger.") ||
               text.contains("nslog(") ||
               text.contains("debugprint(")
    }
    
    private func isCommentOnly(_ statement: CodeBlockItemSyntax) -> Bool {
        let text = statement.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.hasPrefix("//")
    }
    
    private func isThrowStatement(_ statement: CodeBlockItemSyntax) -> Bool {
        let text = statement.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("throw ")
    }
    
    private func isReturnStatement(_ statement: CodeBlockItemSyntax) -> Bool {
        let text = statement.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("return ")
    }
    
    private func isComplexRecoveryLogic(_ statement: CodeBlockItemSyntax) -> Bool {
        let text = statement.description
        // Heuristic: complex recovery usually involves conditionals, multiple operations, or method calls
        return text.contains("if ") || 
               text.contains("guard ") || 
               text.contains("switch ") ||
               text.contains("?.") || // optional chaining recovery
               text.contains("??") || // nil coalescing recovery
               (text.filter { $0 == ";" }.count > 1) // multiple statements
    }
}
