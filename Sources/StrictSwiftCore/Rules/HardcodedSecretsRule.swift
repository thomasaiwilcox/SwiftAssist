import Foundation
import SwiftSyntax

/// Detects hardcoded secrets, API keys, tokens, and passwords in source code
public final class HardcodedSecretsRule: Rule {
    public var id: String { "hardcoded-secrets" }
    public var name: String { "Hardcoded Secrets" }
    public var description: String { "Detects hardcoded secrets, API keys, and sensitive credentials in source code" }
    public var category: RuleCategory { .security }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        var violations: [Violation] = []
        let tree = sourceFile.tree

        let visitor = HardcodedSecretsVisitor(sourceFile: sourceFile)
        visitor.walk(tree)
        violations = visitor.violations

        return violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Patterns for detecting various types of secrets
private struct SecretPattern {
    let name: String
    let regex: NSRegularExpression
    let message: String
    
    /// Create a SecretPattern. Returns nil if the regex pattern is invalid.
    init?(name: String, pattern: String, message: String) {
        self.name = name
        // Pattern validation - returns nil if invalid
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }
        self.regex = regex
        self.message = message
    }
}

/// Syntax visitor that finds hardcoded secrets
private final class HardcodedSecretsVisitor: SyntaxVisitor {
    let sourceFile: SourceFile
    var violations: [Violation] = []
    
    /// Known secret patterns to detect
    private static let secretPatterns: [SecretPattern] = [
        SecretPattern(name: "AWS Access Key", pattern: #"AKIA[0-9A-Z]{16}"#, message: "Hardcoded AWS Access Key ID detected"),
        SecretPattern(name: "GitHub Token", pattern: #"ghp_[A-Za-z0-9]{36}"#, message: "Hardcoded GitHub Personal Access Token detected"),
        SecretPattern(name: "GitHub Fine-grained Token", pattern: #"github_pat_[A-Za-z0-9]{22}_[A-Za-z0-9]{59}"#, message: "Hardcoded GitHub Fine-grained Token detected"),
        SecretPattern(name: "Slack Token", pattern: #"xox[baprs]-[0-9]{10,13}-[0-9]{10,13}[a-zA-Z0-9-]*"#, message: "Hardcoded Slack token detected"),
        SecretPattern(name: "Stripe Key", pattern: #"sk_live_[0-9a-zA-Z]{24}"#, message: "Hardcoded Stripe live API key detected"),
        SecretPattern(name: "Stripe Test Key", pattern: #"sk_test_[0-9a-zA-Z]{24}"#, message: "Hardcoded Stripe test API key detected"),
        SecretPattern(name: "Generic API Key", pattern: #"(?i)(api[_-]?key|apikey)\s*[=:]\s*['\"][A-Za-z0-9]{20,}['\"]"#, message: "Potential hardcoded API key detected"),
        SecretPattern(name: "Private Key", pattern: #"-----BEGIN (RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----"#, message: "Hardcoded private key detected"),
        SecretPattern(name: "JWT Token", pattern: #"eyJ[A-Za-z0-9-_]+\.eyJ[A-Za-z0-9-_]+\.[A-Za-z0-9-_]+"#, message: "Hardcoded JWT token detected"),
        SecretPattern(name: "Google API Key", pattern: #"AIza[0-9A-Za-z\-_]{35}"#, message: "Hardcoded Google API key detected"),
        SecretPattern(name: "Firebase Key", pattern: #"AAAA[A-Za-z0-9_-]{7}:[A-Za-z0-9_-]{140}"#, message: "Hardcoded Firebase key detected"),
        SecretPattern(name: "Twilio Key", pattern: #"SK[0-9a-fA-F]{32}"#, message: "Hardcoded Twilio API key detected"),
        SecretPattern(name: "SendGrid Key", pattern: #"SG\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{43}"#, message: "Hardcoded SendGrid API key detected"),
        SecretPattern(name: "Heroku Key", pattern: #"[hH]eroku[a-zA-Z0-9]{25,40}"#, message: "Potential hardcoded Heroku API key detected"),
        SecretPattern(name: "MailChimp Key", pattern: #"[0-9a-f]{32}-us[0-9]{1,2}"#, message: "Hardcoded MailChimp API key detected"),
        SecretPattern(name: "Square Token", pattern: #"sq0atp-[0-9A-Za-z\-_]{22}"#, message: "Hardcoded Square access token detected"),
        SecretPattern(name: "Square OAuth", pattern: #"sq0csp-[0-9A-Za-z\-_]{43}"#, message: "Hardcoded Square OAuth secret detected"),
        SecretPattern(
            name: "Telegram Token",
            pattern: #"(?<![A-Za-z0-9:_-])[0-9]{8,10}:[A-Za-z0-9_-]{35}(?![A-Za-z0-9:_-])"#,
            message: "Hardcoded Telegram bot token detected"
        ),
    ].compactMap { $0 }
    
    /// Variable names that suggest password/secret storage
    private static let sensitiveVariablePatterns: [String] = [
        "password", "passwd", "pwd", "secret", "apikey", "api_key",
        "auth_token", "authtoken", "access_token", "accesstoken",
        "private_key", "privatekey", "secret_key", "secretkey",
        "credentials", "bearer"
    ]

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        // Skip raw string literals (used for regex patterns)
        // Raw strings have a non-empty openingPounds token
        if node.openingPounds != nil {
            return .visitChildren
        }
        
        let stringContent = extractStringContent(from: node)
        
        // Skip empty or very short strings
        guard stringContent.count >= 10 else {
            return .visitChildren
        }
        
        // Skip regex patterns - these are patterns for detecting secrets, not secrets themselves
        if isRegexPattern(stringContent) {
            return .visitChildren
        }
        
        // Check against known patterns
        for pattern in Self.secretPatterns {
            let range = NSRange(stringContent.startIndex..<stringContent.endIndex, in: stringContent)
            if pattern.regex.firstMatch(in: stringContent, options: [], range: range) != nil {
                let location = sourceFile.location(of: node)
                
                violations.append(
                    ViolationBuilder(
                        ruleId: "hardcoded-secrets",
                        category: .security,
                        location: location
                    )
                    .message(pattern.message)
                    .suggestFix("Move secrets to environment variables, secure configuration, or a secrets manager")
                    .severity(.error)
                    .build()
                )
                return .visitChildren
            }
        }
        
        return .visitChildren
    }
    
    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        // Check if variable name suggests sensitive data
        guard let identifier = node.pattern.as(IdentifierPatternSyntax.self) else {
            return .visitChildren
        }
        
        let varName = identifier.identifier.text.lowercased()
        
        // Check if this is a sensitive variable with a string literal value
        for pattern in Self.sensitiveVariablePatterns {
            if varName.contains(pattern) {
                // Check if assigned a non-empty string literal
                if let initializer = node.initializer,
                   let stringLiteral = initializer.value.as(StringLiteralExprSyntax.self) {
                    let stringContent = extractStringContent(from: stringLiteral)
                    
                    // Skip if it's clearly a placeholder or empty
                    if !stringContent.isEmpty && 
                       !isPlaceholder(stringContent) &&
                       stringContent.count >= 4 {
                        let location = sourceFile.location(of: node)
                        
                        violations.append(
                            ViolationBuilder(
                                ruleId: "hardcoded-secrets",
                                category: .security,
                                location: location
                            )
                            .message("Sensitive variable '\(identifier.identifier.text)' contains hardcoded value")
                            .suggestFix("Load sensitive values from environment variables or secure configuration")
                            .severity(.error)
                            .build()
                        )
                    }
                }
                break
            }
        }
        
        return .visitChildren
    }
    
    /// Extract string content from a string literal expression
    private func extractStringContent(from node: StringLiteralExprSyntax) -> String {
        return node.segments.compactMap { segment -> String? in
            if let stringSegment = segment.as(StringSegmentSyntax.self) {
                return stringSegment.content.text
            }
            return nil
        }.joined()
    }
    
    /// Check if string is a regex pattern (for detecting secrets, not a secret itself)
    private func isRegexPattern(_ string: String) -> Bool {
        // Note: We check for single backslash because Swift string escaping has already been processed
        let regexMetacharacters = ["[", "]", "{", "}", "|", "+", "*", "?", "\\", "(", ")"]
        var metacharCount = 0
        for meta in regexMetacharacters {
            if string.contains(meta) {
                metacharCount += 1
            }
        }
        return metacharCount >= 3
    }
    
    /// Check if string is a placeholder value
    private func isPlaceholder(_ string: String) -> Bool {
        let lowercased = string.lowercased()
        let placeholders = [
            "<", ">", "your_", "your-", "xxx", "todo", "fixme",
            "placeholder", "change_me", "replace", "insert"
        ]
        for placeholder in placeholders {
            if lowercased.contains(placeholder) {
                return true
            }
        }
        return false
    }
}
