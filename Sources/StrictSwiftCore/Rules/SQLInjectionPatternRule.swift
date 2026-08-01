import Foundation
import SwiftSyntax

/// Detects potential SQL injection vulnerabilities from string interpolation
public final class SQLInjectionPatternRule: Rule {
    public var id: String { "sql-injection-pattern" }
    public var name: String { "SQL Injection Pattern" }
    public var description: String { "Detects string interpolation in SQL queries. Requires SQL structure (keyword + clause like SELECT...FROM, UPDATE...SET) to avoid false positives on Swift keywords" }
    public var category: RuleCategory { .security }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        var violations: [Violation] = []
        let tree = sourceFile.tree

        let visitor = SQLInjectionVisitor(sourceFile: sourceFile)
        visitor.walk(tree)
        violations = visitor.violations

        return violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Syntax visitor that finds SQL injection patterns
private final class SQLInjectionVisitor: SyntaxVisitor {
    let sourceFile: SourceFile
    var violations: [Violation] = []
    
    /// Statement-shaped SQL, anchored at the start of the literal. Requiring
    /// command-specific structure prevents prose such as "Drop projects here"
    /// or "Create task from capture" from becoming security findings.
    private static let sqlStatementRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:SELECT\b[\s\S]*\bFROM\b|INSERT\b[\s\S]*\b(?:INTO|VALUES)\b|UPDATE\b[\s\S]*\bSET\b|DELETE\b[\s\S]*\bFROM\b|(?:CREATE|DROP|ALTER|TRUNCATE)\b\s+(?:TABLE|INDEX|VIEW|DATABASE)\b|(?:MERGE|REPLACE)\b[\s\S]*\bINTO\b|EXEC(?:UTE)?\b)"#,
        options: [.caseInsensitive]
    )

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if this string looks like SQL
        guard containsSQLKeywords(node) else {
            return .visitChildren
        }
        
        // Check for string interpolation in SQL
        if hasInterpolation(node) {
            let location = sourceFile.location(of: node)
            
            violations.append(
                ViolationBuilder(
                    ruleId: "sql-injection-pattern",
                    category: .security,
                    location: location
                )
                .message("Potential SQL injection: string interpolation in SQL query")
                .suggestFix("Use parameterized queries or prepared statements instead of string interpolation")
                .severity(.error)
                .build()
            )
        }
        
        return .visitChildren
    }
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for common database query functions
        let functionName = extractFunctionName(from: node.calledExpression).lowercased()
        
        let queryFunctions = [
            "execute", "query", "rawquery", "execsql", "rawsql",
            "raw", "execute", "performquery", "runsql", "sql"
        ]
        
        guard queryFunctions.contains(functionName) else {
            return .visitChildren
        }
        
        // Check arguments for interpolated SQL
        for argument in node.arguments {
            if let stringLiteral = argument.expression.as(StringLiteralExprSyntax.self) {
                if hasInterpolation(stringLiteral) && containsSQLKeywords(stringLiteral) {
                    let location = sourceFile.location(of: node)
                    
                    violations.append(
                        ViolationBuilder(
                            ruleId: "sql-injection-pattern",
                            category: .security,
                            location: location
                        )
                        .message("Potential SQL injection: interpolated string passed to database query function")
                        .suggestFix("Use parameterized queries with placeholders (?, $1, :name) instead")
                        .severity(.error)
                        .build()
                    )
                    break
                }
            }
        }
        
        return .visitChildren
    }
    
    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        // Check for SQL query assignments with interpolation
        guard let identifier = node.pattern.as(IdentifierPatternSyntax.self) else {
            return .visitChildren
        }
        
        let varName = identifier.identifier.text.lowercased()
        let sqlVarNames = ["query", "sql", "statement", "sqlquery", "sqlstatement", "rawsql"]
        
        guard sqlVarNames.contains(where: { varName.contains($0) }) else {
            return .visitChildren
        }
        
        // Check if assigned an interpolated string
        if let initializer = node.initializer,
           let stringLiteral = initializer.value.as(StringLiteralExprSyntax.self) {
            if hasInterpolation(stringLiteral) && containsSQLKeywords(stringLiteral) {
                let location = sourceFile.location(of: node)
                
                violations.append(
                    ViolationBuilder(
                        ruleId: "sql-injection-pattern",
                        category: .security,
                        location: location
                    )
                    .message("Potential SQL injection: SQL variable contains interpolated values")
                    .suggestFix("Use parameterized queries with placeholders instead of string interpolation")
                    .severity(.error)
                    .build()
                )
            }
        }
        
        return .visitChildren
    }
    
    private func extractFunctionName(from expr: ExprSyntax) -> String {
        if let declRef = expr.as(DeclReferenceExprSyntax.self) {
            return declRef.baseName.text
        }
        if let memberAccess = expr.as(MemberAccessExprSyntax.self) {
            return memberAccess.declName.baseName.text
        }
        return ""
    }
    
    /// Checks whether a literal begins with a recognizable SQL statement shape.
    private func containsSQLKeywords(_ stringLiteral: StringLiteralExprSyntax) -> Bool {
        let content = extractStringContent(from: stringLiteral)
        guard let regex = Self.sqlStatementRegex else { return false }
        let range = NSRange(content.startIndex..., in: content)
        return regex.firstMatch(in: content, options: [], range: range) != nil
    }
    
    private func hasInterpolation(_ stringLiteral: StringLiteralExprSyntax) -> Bool {
        for segment in stringLiteral.segments {
            if segment.is(ExpressionSegmentSyntax.self) {
                return true
            }
        }
        return false
    }
    
    private func extractStringContent(from node: StringLiteralExprSyntax) -> String {
        return node.segments.compactMap { segment -> String? in
            if let stringSegment = segment.as(StringSegmentSyntax.self) {
                return stringSegment.content.text
            }
            return nil
        }.joined()
    }
}
