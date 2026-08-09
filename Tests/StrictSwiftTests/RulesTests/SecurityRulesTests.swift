import XCTest
@testable import SwiftAssistCore

final class SecurityRulesTests: XCTestCase {

    // MARK: - HardcodedSecretsRule Tests

    func testHardcodedSecretsRuleCompilesEveryBuiltInProviderPattern() {
        XCTAssertEqual(HardcodedSecretsRule.compiledProviderPatternCount, 16)
    }

    func testHardcodedSecretsRuleDetectsAWSAccessKey() async throws {
        let accessKey = "AKIA" + "7QWERTYUIOPASDFG"
        let code = #"let accessKey = "\#(accessKey)""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "hardcoded-secrets")
        XCTAssertEqual(violations.first?.supportingContext["secretKind"], "AWS access key ID")
        XCTAssertEqual(violations.first?.matchedConstruct, "<redacted AWS access key ID literal>")
        XCTAssertFalse(violations.first?.message.contains(accessKey) ?? true)
    }

    func testHardcodedSecretsRuleDetectsTemporaryAWSAccessKey() async throws {
        let accessKey = "ASIA" + "8QWERTYUIOPASDFG"
        let code = #"let accessKey = "\#(accessKey)""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.supportingContext["secretKind"], "AWS access key ID")
    }

    func testHardcodedSecretsRuleDetectsJWTToken() async throws {
        let token = [
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9",
            "eyJzdWIiOiIxMjM0NTY3ODkwIn0",
            "dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U",
        ].joined(separator: ".")
        let code = #"let token = "\#(token)""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.supportingContext["secretKind"], "JWT")
    }

    func testHardcodedSecretsRuleDetectsGitHubToken() async throws {
        let token = "ghp_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8"
        let code = #"let githubToken = "\#(token)""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.supportingContext["secretKind"], "GitHub token")
    }

    func testHardcodedSecretsRuleDetectsPrivateKey() async throws {
        let payload = String(repeating: "AbCdEf0123456789", count: 5)
        let privateKey = [
            "-----BEGIN RSA PRIVATE KEY-----",
            payload,
            "-----END RSA PRIVATE KEY-----",
        ].joined(separator: "\n")
        let escapedPrivateKey = privateKey.replacingOccurrences(of: "\n", with: #"\n"#)
        let code = #"let key = "\#(escapedPrivateKey)""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.supportingContext["secretKind"], "private key")
    }

    func testHardcodedSecretsRuleDetectsPasswordAssignment() async throws {
        let code = """
        let password = "supersecret123"
        let apiKey = "abc123xyz789"
        let secret = "mysupersecretvalue"
        """

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)
        XCTAssertGreaterThanOrEqual(violations.count, 3)
    }

    func testHardcodedSecretsRuleUsesConfiguredSeverity() async throws {
        let accessKey = "AKIA" + "9QWERTYUIOPASDFG"
        let code = #"let accessKey = "\#(accessKey)""#
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "hardcoded-secrets": RuleSpecificConfiguration(
                        ruleId: "hardcoded-secrets",
                        severity: .warning
                    ),
                ]
            )
        )

        let violations = try await analyzeTemporarySource(
            with: HardcodedSecretsRule(),
            source: code,
            configuration: configuration
        )

        XCTAssertEqual(violations.map(\.severity), [.warning])
    }

    func testHardcodedSecretsRuleIgnoresNonSecretStrings() async throws {
        let code = """
        let message = "Hello, World!"
        let name = "John Doe"
        let emptyPassword = ""
        let placeholderApiKey = "placeholder"
        """

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testHardcodedSecretsRuleIgnoresEnvironmentVariables() async throws {
        let code = """
        let apiKey = ProcessInfo.processInfo.environment["API_KEY"]
        let secret = getenv("SECRET")
        """

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testHardcodedSecretsRuleIgnoresOrdinaryFortyCharacterTextAndPaths() async throws {
        let code = """
        let reason = "exception.planRepresentationCadenceExceedsCapacity"
        let source = "Sources/NorthstarApp/WorkspaceInboxProcessingCommands.swift"
        """

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertEqual(violations.count, 0)
    }

    func testHardcodedSecretsRuleIgnoresProviderDocumentedAWSExample() async throws {
        let code = #"let accessKey = "AKIAIOSFODNN7EXAMPLE""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertTrue(violations.isEmpty)
    }

    func testHardcodedSecretsRuleIgnoresUniformGitHubFixtureFiller() async throws {
        let code = #"let githubToken = "ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertTrue(violations.isEmpty)
    }

    func testHardcodedSecretsRuleRequiresACompletePrivateKeyBlock() async throws {
        let code = #"let key = "-----BEGIN RSA PRIVATE KEY-----\\nMIIEow...""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertTrue(violations.isEmpty)
    }

    func testHardcodedSecretsRuleScansRawStringLiterals() async throws {
        let accessKey = "AKIA" + "6QWERTYUIOPASDFG"
        let code = "let accessKey = #\"\(accessKey)\"#"

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertEqual(violations.count, 1)
    }

    func testHardcodedSecretsRuleRequiresCredentialBoundaries() async throws {
        let accessKey = "AKIA" + "5QWERTYUIOPASDFG"
        let code = #"let identifier = "prefix\#(accessKey)suffix""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertTrue(violations.isEmpty)
    }

    func testHardcodedSecretsRuleIgnoresSensitiveLookingMetadataNames() async throws {
        let code = """
        let passwordHint = "name of first pet"
        let secretDescription = "shared signing material"
        let accessTokenLifetime = "twenty minutes"
        """

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertTrue(violations.isEmpty)
    }

    func testHardcodedSecretsRuleReportsSensitiveSuffixWithoutLeakingValue() async throws {
        let code = #"let databasePassword = "correct-horse-battery-staple""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].matchedConstruct, "binding databasePassword = <redacted literal>")
        XCTAssertEqual(violations[0].supportingContext["detection"], "sensitive-binding")
        XCTAssertFalse(violations[0].message.contains("correct-horse"))
        XCTAssertTrue(violations[0].suggestedFixes[0].contains("revoke or rotate"))
    }

    func testHardcodedSecretsRuleDoesNotFindTelegramTokenInsideStructuredUUIDText() async throws {
        let code = """
        let identity = "shared-task-occurrence:00000000-0000-0000-0000-000000000101:00000000-0000-0000-0000-000000000202:2026-07-20T09:00:00Z"
        """

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertEqual(violations.count, 0)
    }

    func testHardcodedSecretsRuleDetectsBoundedTelegramToken() async throws {
        let token = "123456789:" + "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghi"
        let code = #"let value = "\#(token)""#

        let violations = try await analyzeWithRule(HardcodedSecretsRule(), code: code)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].supportingContext["secretKind"], "Telegram bot token")
    }

    // MARK: - InsecureCryptoRule Tests

    func testInsecureCryptoRuleDoesNotGuessMD5WithoutConfiguredSemanticEvidence() async throws {
        let code = """
        import CryptoKit
        let hash = Insecure.MD5.hash(data: data)
        """

        let violations = try await analyzeWithRule(InsecureCryptoRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testInsecureCryptoRuleDoesNotGuessSHA1WithoutConfiguredSemanticEvidence() async throws {
        let code = """
        import CryptoKit
        let hash = Insecure.SHA1.hash(data: data)
        """

        let violations = try await analyzeWithRule(InsecureCryptoRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testInsecureCryptoRuleDoesNotUseAnImplicitCommonCryptoBlacklist() async throws {
        let code = """
        import CommonCrypto
        let result = CC_MD5(data, length, hash)
        """

        let violations = try await analyzeWithRule(InsecureCryptoRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testInsecureCryptoRuleDoesNotTreatConstantsAsResolvedAPICalls() async throws {
        let code = """
        let options = CCOptions(kCCOptionECBMode)
        """

        let violations = try await analyzeWithRule(InsecureCryptoRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testInsecureCryptoRuleAllowsSecureAlgorithms() async throws {
        let code = """
        import CryptoKit
        let hash = SHA256.hash(data: data)
        let hmac = HMAC<SHA256>.authenticationCode(for: data, using: key)
        """

        let violations = try await analyzeWithRule(InsecureCryptoRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - SensitiveLoggingRule Tests

    func testSensitiveLoggingRuleDetectsPasswordInPrint() async throws {
        let code = """
        func logUser(password: String) {
            print("Password: \\(password)")
        }
        """

        let violations = try await analyzeWithRule(SensitiveLoggingRule(), code: code)
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("password") ?? false)
    }

    func testSensitiveLoggingRuleDetectsSSNInLog() async throws {
        let code = """
        import os
        func processUser(ssn: String) {
            os_log("Processing SSN: %{public}@", ssn)
        }
        """

        let violations = try await analyzeWithRule(SensitiveLoggingRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testSensitiveLoggingRuleDetectsTokenInNSLog() async throws {
        let code = """
        func authenticate(authToken: String) {
            NSLog("Auth token: %@", authToken)
        }
        """

        let violations = try await analyzeWithRule(SensitiveLoggingRule(), code: code)
        XCTAssertGreaterThanOrEqual(violations.count, 1)
    }

    func testSensitiveLoggingRuleAllowsNonSensitiveData() async throws {
        let code = """
        func logUser(name: String, age: Int) {
            print("User: \\(name), Age: \\(age)")
        }
        """

        let violations = try await analyzeWithRule(SensitiveLoggingRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testSensitiveLoggingRuleDetectsCreditCardNumber() async throws {
        let code = """
        func processPayment(creditCardNumber: String) {
            print("Processing card: \\(creditCardNumber)")
        }
        """

        let violations = try await analyzeWithRule(SensitiveLoggingRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    // MARK: - SQLInjectionPatternRule Tests

    func testSQLInjectionPatternRuleDetectsInterpolation() async throws {
        let code = """
        func findUser(id: String) -> String {
            let query = "SELECT * FROM users WHERE id = '\\(id)'"
            return query
        }
        """

        let violations = try await analyzeWithRule(SQLInjectionPatternRule(), code: code)
        XCTAssertGreaterThanOrEqual(violations.count, 1)
        XCTAssertTrue(violations.contains { $0.message.contains("SQL") })
    }

    func testSQLInjectionPatternRuleDetectsInsertInterpolation() async throws {
        let code = """
        func insertUser(name: String) -> String {
            return "INSERT INTO users VALUES ('\\(name)')"
        }
        """

        let violations = try await analyzeWithRule(SQLInjectionPatternRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testSQLInjectionPatternRuleAllowsParameterizedQuery() async throws {
        let code = """
        func findUser(id: String) {
            let query = "SELECT * FROM users WHERE id = ?"
            db.execute(query, parameters: [id])
        }
        """

        let violations = try await analyzeWithRule(SQLInjectionPatternRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testSQLInjectionPatternRuleAllowsConstantQuery() async throws {
        let code = """
        let query = "SELECT * FROM users WHERE active = true"
        """

        let violations = try await analyzeWithRule(SQLInjectionPatternRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testSQLInjectionPatternRuleIgnoresInterpolatedProductProse() async throws {
        let code = """
        let message = "Drop projects here to move them into \\(visibleTitle)."
        let label = "Create task from capture, \\(visibleTitle)"
        draw("Generated: \\(summary)")
        """

        let violations = try await analyzeWithRule(SQLInjectionPatternRule(), code: code)

        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - Helper Methods

    private func analyzeWithRule(_ rule: Rule, code: String) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: rule,
            source: code,
            configuration: Configuration(),
            fileName: "TestSecurityRules.swift"
        )
    }
}
