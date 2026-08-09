import Foundation
import SwiftParser
import SwiftSyntax

/// Reports source literals that have a credential-specific shape or are bound to a sensitive name.
public final class HardcodedSecretsRule: Rule {
    public static let version = "1.1.0"
    public var id: String { "hardcoded-secrets" }
    public var name: String { "Hardcoded Secrets" }
    public var description: String {
        "Reports secret-shaped literals and sensitive literal bindings for credential review"
    }
    public var category: RuleCategory { .security }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { true }

    static var compiledProviderPatternCount: Int {
        HardcodedSecretsVisitor.compiledPatternCount
    }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfiguration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let visitor = HardcodedSecretsVisitor(
            sourceFile: sourceFile,
            severity: ruleConfiguration.severity
        )
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private struct SecretPattern {
    let kind: String
    let regex: NSRegularExpression
    let candidateCaptureGroup: Int

    init?(kind: String, pattern: String, candidateCaptureGroup: Int = 0) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        self.kind = kind
        self.regex = regex
        self.candidateCaptureGroup = candidateCaptureGroup
    }

    func candidates(in text: String) -> [String] {
        let searchRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: searchRange).compactMap { match in
            let candidateRange = match.range(at: candidateCaptureGroup)
            guard candidateRange.location != NSNotFound,
                  let swiftCandidateRange = Swift.Range<String.Index>(candidateRange, in: text) else {
                return nil
            }
            return String(text[swiftCandidateRange])
        }
    }
}

private final class HardcodedSecretsVisitor: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    var violations: [Violation] = []

    private static let secretPatterns: [SecretPattern] = [
        SecretPattern(
            kind: "AWS access key ID",
            pattern: #"(?<![A-Za-z0-9])(?:AKIA|ASIA)[0-9A-Z]{16}(?![A-Za-z0-9])"#
        ),
        SecretPattern(
            kind: "GitHub token",
            pattern: #"(?<![A-Za-z0-9_])gh[oprsu]_[A-Za-z0-9_]{36,255}(?![A-Za-z0-9_])"#
        ),
        SecretPattern(
            kind: "GitHub fine-grained token",
            pattern: #"(?<![A-Za-z0-9_])github_pat_[A-Za-z0-9]{22}_[A-Za-z0-9]{59}(?![A-Za-z0-9_])"#
        ),
        SecretPattern(
            kind: "Slack token",
            pattern: #"(?<![A-Za-z0-9-])xox[baprs]-[0-9]{10,13}-[0-9]{10,13}[A-Za-z0-9-]*(?![A-Za-z0-9-])"#
        ),
        SecretPattern(
            kind: "Stripe secret key",
            pattern: #"(?<![A-Za-z0-9_])(?:sk|rk)_(?:live|test)_[0-9A-Za-z]{24,}(?![A-Za-z0-9_])"#
        ),
        SecretPattern(
            kind: "generic API key",
            pattern: #"(?i)(?:api[_-]?key|apikey)\s*[=:]\s*['\"]?([A-Za-z0-9+/=_-]{20,})"#,
            candidateCaptureGroup: 1
        ),
        SecretPattern(
            kind: "private key",
            pattern: #"-----BEGIN (?:RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----[\s\S]{64,}?-----END (?:RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----"#
        ),
        SecretPattern(
            kind: "JWT",
            pattern: #"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{5,}\.eyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{16,}(?![A-Za-z0-9_-])"#
        ),
        SecretPattern(
            kind: "Google API key",
            pattern: #"(?<![A-Za-z0-9_-])AIza[0-9A-Za-z_-]{35}(?![A-Za-z0-9_-])"#
        ),
        SecretPattern(
            kind: "Firebase server key",
            pattern: #"(?<![A-Za-z0-9_-])AAAA[A-Za-z0-9_-]{7}:[A-Za-z0-9_-]{140}(?![A-Za-z0-9_-])"#
        ),
        SecretPattern(
            kind: "Twilio API key",
            pattern: #"(?<![0-9A-Fa-f])SK[0-9A-Fa-f]{32}(?![0-9A-Fa-f])"#
        ),
        SecretPattern(
            kind: "SendGrid API key",
            pattern: #"(?<![A-Za-z0-9_-])SG\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{43}(?![A-Za-z0-9_-])"#
        ),
        SecretPattern(
            kind: "Mailchimp API key",
            pattern: #"(?<![0-9A-Fa-f])[0-9a-f]{32}-us[0-9]{1,2}(?![A-Za-z0-9])"#
        ),
        SecretPattern(
            kind: "Square access token",
            pattern: #"(?<![A-Za-z0-9_-])sq0atp-[0-9A-Za-z_-]{22}(?![A-Za-z0-9_-])"#
        ),
        SecretPattern(
            kind: "Square OAuth secret",
            pattern: #"(?<![A-Za-z0-9_-])sq0csp-[0-9A-Za-z_-]{43}(?![A-Za-z0-9_-])"#
        ),
        SecretPattern(
            kind: "Telegram bot token",
            pattern: #"(?<![A-Za-z0-9:_-])[0-9]{8,10}:[A-Za-z0-9_-]{35}(?![A-Za-z0-9:_-])"#
        ),
    ].compactMap { $0 }

    fileprivate static var compiledPatternCount: Int { secretPatterns.count }

    private static let sensitiveNameSuffixes: Set<String> = [
        "password", "passwd", "apikey", "apitoken", "authtoken", "accesstoken",
        "refreshtoken", "clientsecret", "privatekey", "secretkey", "signingkey",
        "credentials", "bearertoken",
    ]

    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        guard let value = node.representedLiteralValue else { return .visitChildren }
        reportProviderCandidates(in: value, at: node)
        return .visitChildren
    }

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        guard let identifier = node.pattern.as(IdentifierPatternSyntax.self),
              isSensitiveBindingName(identifier.identifier.text),
              let literal = node.initializer?.value.as(StringLiteralExprSyntax.self),
              let value = literal.representedLiteralValue,
              value.count >= 4,
              !isClearlyPlaceholder(value),
              !containsProviderCandidate(value) else {
            return .visitChildren
        }

        violations.append(
            ViolationBuilder(
                ruleId: "hardcoded-secrets",
                category: .security,
                location: sourceFile.location(of: node)
            )
            .message("Sensitive binding '\(identifier.identifier.text)' contains a source literal")
            .suggestFix(remediation)
            .severity(severity)
            .matchedConstruct("binding \(identifier.identifier.text) = <redacted literal>")
            .addSupportingContext(key: "detection", value: "sensitive-binding")
            .addSupportingContext(key: "candidateLength", value: String(value.count))
            .build()
        )
        return .visitChildren
    }

    private func reportProviderCandidates(in text: String, at node: StringLiteralExprSyntax) {
        guard text.count >= 10 else { return }
        for pattern in Self.secretPatterns {
            for candidate in pattern.candidates(in: text)
            where !isClearlySynthetic(candidate, kind: pattern.kind) {
                violations.append(
                    ViolationBuilder(
                        ruleId: "hardcoded-secrets",
                        category: .security,
                        location: sourceFile.location(of: node)
                    )
                    .message("\(pattern.kind)-shaped source literal requires credential review")
                    .suggestFix(remediation)
                    .severity(severity)
                    .matchedConstruct("<redacted \(pattern.kind) literal>")
                    .addSupportingContext(key: "detection", value: "credential-pattern")
                    .addSupportingContext(key: "secretKind", value: pattern.kind)
                    .addSupportingContext(key: "candidateLength", value: String(candidate.count))
                    .build()
                )
            }
        }
    }

    private var remediation: String {
        "If live, revoke or rotate the credential; load its replacement from secure configuration"
    }

    private func containsProviderCandidate(_ text: String) -> Bool {
        return Self.secretPatterns.contains { pattern in
            pattern.candidates(in: text).contains {
                !isClearlySynthetic($0, kind: pattern.kind)
            }
        }
    }

    private func isSensitiveBindingName(_ name: String) -> Bool {
        let compact = name.lowercased().filter(\.isLetter)
        if compact == "pwd" || compact == "secret" || compact == "bearer" {
            return true
        }
        return Self.sensitiveNameSuffixes.contains { compact.hasSuffix($0) }
    }

    private func isClearlySynthetic(_ candidate: String, kind: String) -> Bool {
        let lowercased = candidate.lowercased()
        if lowercased.contains("example") || isClearlyPlaceholder(candidate) {
            return true
        }

        let material: Substring
        if kind == "AWS access key ID" {
            material = candidate.dropFirst(4)
        } else if let separator = candidate.lastIndex(where: { $0 == "_" || $0 == "-" || $0 == ":" || $0 == "." }) {
            material = candidate[candidate.index(after: separator)...]
        } else {
            material = Substring(candidate)
        }
        let alphanumeric = material.filter { $0.isLetter || $0.isNumber }
        return alphanumeric.count >= 12 && Set(alphanumeric.map { $0.lowercased() }).count == 1
    }

    private func isClearlyPlaceholder(_ value: String) -> Bool {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return true }
        let explicitPlaceholders = [
            "placeholder", "change_me", "changeme", "replace_me", "redacted",
            "your_api_key", "your-api-key", "not-a-real", "dummy-value",
        ]
        if explicitPlaceholders.contains(where: normalized.contains) ||
            (normalized.hasPrefix("<") && normalized.hasSuffix(">")) {
            return true
        }
        let visible = normalized.filter { !$0.isWhitespace }
        return visible.count >= 4 && Set(visible).count == 1
    }
}
