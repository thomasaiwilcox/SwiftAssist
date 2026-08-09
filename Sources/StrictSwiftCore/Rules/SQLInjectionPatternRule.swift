import Foundation
import SwiftSyntax

/// Reports interpolated SQL statement literals without claiming input provenance.
public final class SQLInjectionPatternRule: Rule {
    public static let version = "1.1.0"

    public let id = "sql-injection-pattern"
    public let name = "SQL Injection Pattern"
    public let description =
        "Reports interpolated SQL statement literals whose parameter binding and input trust are unproven"
    public let category = RuleCategory.security
    public let defaultSeverity = DiagnosticSeverity.error
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else { return [] }

        let visitor = SQLInjectionVisitor(
            sourceFile: sourceFile,
            severity: configuration.severity
        )
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private final class SQLInjectionVisitor: SyntaxVisitor {
    private struct LiteralContext {
        let kind: String
        let detail: String
    }

    /// Statement-shaped SQL anchored at the beginning of the literal. Command-specific
    /// structure avoids treating ordinary Swift prose containing words such as "drop",
    /// "update", or "select" as a query.
    private static let sqlStatementRegex = try? NSRegularExpression(
        pattern: #"^\s*(?:SELECT\b[\s\S]*\bFROM\b|INSERT\b[\s\S]*\b(?:INTO|VALUES)\b|UPDATE\b[\s\S]*\bSET\b|DELETE\b[\s\S]*\bFROM\b|WITH\b[\s\S]*\bAS\s*\([\s\S]*\)\s*(?:SELECT\b[\s\S]*\bFROM\b|INSERT\b[\s\S]*\bINTO\b|UPDATE\b[\s\S]*\bSET\b|DELETE\b[\s\S]*\bFROM\b)|(?:CREATE|DROP|ALTER|TRUNCATE)\b\s+(?:TABLE|INDEX|VIEW|DATABASE)\b|(?:MERGE|REPLACE)\b[\s\S]*\bINTO\b|EXEC(?:UTE)?\b)"#,
        options: [.caseInsensitive]
    )
    private static let databaseCallNames: Set<String> = [
        "execute", "execsql", "performquery", "query", "raw", "rawquery", "rawsql",
        "runsql", "sql",
    ]

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        let interpolationCount = node.segments.count(where: { $0.is(ExpressionSegmentSyntax.self) })
        guard interpolationCount > 0,
              let statementKind = Self.statementKind(in: Self.staticContent(of: node)) else {
            return .visitChildren
        }

        let context = literalContext(for: node)
        violations.append(
            ViolationBuilder(
                ruleId: "sql-injection-pattern",
                category: .security,
                location: sourceFile.location(of: node)
            )
            .message(
                "Interpolated SQL \(statementKind) statement has no visible parameter binding; " +
                    "input trust and escaping are unproven"
            )
            .suggestFix(
                "Trace each interpolated value; bind data values through typed parameters and " +
                    "allowlist dynamic identifiers using database-specific APIs"
            )
            .severity(severity)
            .matchedConstruct(node.trimmedDescription)
            .addSupportingContext(key: "statementKind", value: statementKind)
            .addSupportingContext(key: "interpolationCount", value: String(interpolationCount))
            .addSupportingContext(key: "inputTrustEvidence", value: "unproven")
            .addSupportingContext(key: "escapingEvidence", value: "unproven")
            .addSupportingContext(key: "parameterBindingEvidence", value: "none-visible-in-literal")
            .addSupportingContext(key: "sourceContext", value: context.kind)
            .addSupportingContext(key: "sourceContextDetail", value: context.detail)
            .addSupportingContext(key: "transformationAuthority", value: "database-api-specific-review")
            .stableIdentityKey(
                "\(statementKind)|\(context.kind)|\(context.detail)|" +
                    "\(node.positionAfterSkippingLeadingTrivia.utf8Offset)"
            )
            .build()
        )
        return .visitChildren
    }

    private func literalContext(for literal: StringLiteralExprSyntax) -> LiteralContext {
        var current = Syntax(literal).parent
        while let candidate = current {
            if let call = candidate.as(FunctionCallExprSyntax.self) {
                let function = Self.functionName(of: call.calledExpression)
                if Self.databaseCallNames.contains(function.lowercased()) {
                    return LiteralContext(kind: "database-call", detail: function)
                }
            }
            if let binding = candidate.as(PatternBindingSyntax.self),
               let identifier = binding.pattern.as(IdentifierPatternSyntax.self) {
                return LiteralContext(kind: "binding", detail: identifier.identifier.text)
            }
            if candidate.is(ReturnStmtSyntax.self) {
                return LiteralContext(kind: "return", detail: "direct")
            }
            if candidate.is(CodeBlockItemSyntax.self) { break }
            current = candidate.parent
        }
        return LiteralContext(kind: "literal", detail: "standalone")
    }

    private static func functionName(of expression: ExprSyntax) -> String {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return member.declName.baseName.text
        }
        return expression.trimmedDescription
    }

    private static func staticContent(of literal: StringLiteralExprSyntax) -> String {
        literal.segments.compactMap { segment in
            segment.as(StringSegmentSyntax.self)?.content.text
        }.joined(separator: " ")
    }

    private static func statementKind(in content: String) -> String? {
        let content = removingLeadingSQLTrivia(from: content)
        guard let regex = sqlStatementRegex else { return nil }
        let range = NSRange(content.startIndex..., in: content)
        guard regex.firstMatch(in: content, options: [], range: range) != nil else { return nil }

        let uppercase = content.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for keyword in [
            "SELECT", "INSERT", "UPDATE", "DELETE", "WITH", "CREATE", "DROP", "ALTER",
            "TRUNCATE", "MERGE", "REPLACE", "EXECUTE", "EXEC",
        ] where uppercase.hasPrefix(keyword) {
            return keyword
        }
        return "SQL"
    }

    private static func removingLeadingSQLTrivia(from content: String) -> String {
        var remainder = content[...]

        while true {
            remainder = remainder.drop(while: { $0.isWhitespace })
            if remainder.hasPrefix("--") {
                guard let newline = remainder.firstIndex(of: "\n") else { return "" }
                remainder = remainder[remainder.index(after: newline)...]
                continue
            }
            if remainder.hasPrefix("/*") {
                guard let end = remainder.range(of: "*/")?.upperBound else { return "" }
                remainder = remainder[end...]
                continue
            }
            return String(remainder)
        }
    }
}
