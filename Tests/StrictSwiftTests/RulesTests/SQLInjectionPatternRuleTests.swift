import XCTest
@testable import SwiftAssistCore

final class SQLInjectionPatternRuleTests: XCTestCase {
    func testReportsOneFindingPerInterpolatedSQLLiteral() async throws {
        let findings = try await analyze("""
        func fetch(id: String) {
            let unsafeQuery = "SELECT * FROM users WHERE id = '\\(id)'"
            print(unsafeQuery)
        }
        """)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.supportingContext["statementKind"], "SELECT")
        XCTAssertEqual(finding.supportingContext["sourceContext"], "binding")
        XCTAssertEqual(finding.supportingContext["sourceContextDetail"], "unsafeQuery")
        XCTAssertEqual(finding.supportingContext["interpolationCount"], "1")
        XCTAssertEqual(finding.supportingContext["inputTrustEvidence"], "unproven")
        XCTAssertEqual(finding.supportingContext["parameterBindingEvidence"], "none-visible-in-literal")
        XCTAssertTrue(finding.structuredFixes.isEmpty)
    }

    func testDescriptorRemainsSyntaxAdvisoryWithoutFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "sql-injection-pattern")
        )

        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertEqual(descriptor.provenance, .syntax)
        XCTAssertEqual(descriptor.requiredCapabilities, [.syntax])
        XCTAssertEqual(descriptor.fixPolicy, .none)
        XCTAssertFalse(descriptor.gateable)
    }

    func testUsesConfiguredSeverity() async throws {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "sql-injection-pattern": RuleSpecificConfiguration(
                        ruleId: "sql-injection-pattern",
                        severity: .warning
                    ),
                ]
            )
        )

        let findings = try await analyze(
            #"let query = "SELECT * FROM users WHERE id = '\(id)'""#,
            configuration: configuration
        )

        XCTAssertEqual(findings.map(\.severity), [.warning])
    }

    func testHonorsDisabledConfiguration() async throws {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "sql-injection-pattern": RuleSpecificConfiguration(
                        ruleId: "sql-injection-pattern",
                        enabled: false
                    ),
                ]
            )
        )

        let findings = try await analyze(
            #"let query = "SELECT * FROM users WHERE id = '\(id)'""#,
            configuration: configuration
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testClassifiesDirectDatabaseCallContext() async throws {
        let findings = try await analyze("""
        func remove(id: String) {
            database.execute("DELETE FROM users WHERE id = '\\(id)'")
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["statementKind"], "DELETE")
        XCTAssertEqual(findings.first?.supportingContext["sourceContext"], "database-call")
        XCTAssertEqual(findings.first?.supportingContext["sourceContextDetail"], "execute")
    }

    func testClassifiesDirectReturnContext() async throws {
        let findings = try await analyze("""
        func insert(name: String) -> String {
            return "INSERT INTO users (name) VALUES ('\\(name)')"
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["statementKind"], "INSERT")
        XCTAssertEqual(findings.first?.supportingContext["sourceContext"], "return")
    }

    func testCountsMultipleInterpolationsWithoutDuplicatingFinding() async throws {
        let findings = try await analyze("""
        let query = "UPDATE users SET name = '\\(name)' WHERE id = \\(id)"
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["statementKind"], "UPDATE")
        XCTAssertEqual(findings.first?.supportingContext["interpolationCount"], "2")
    }

    func testRecognizesSupportedStatementShapes() async throws {
        let source = """
        let select = "SELECT id FROM users WHERE id = \\(id)"
        let insert = "INSERT INTO users VALUES (\\(id))"
        let update = "UPDATE users SET enabled = \\(enabled)"
        let delete = "DELETE FROM users WHERE id = \\(id)"
        let create = "CREATE TABLE \\(table) (id INTEGER)"
        let drop = "DROP INDEX \\(index)"
        let alter = "ALTER TABLE users ADD COLUMN \\(column) TEXT"
        let truncate = "TRUNCATE TABLE \\(table)"
        let merge = "MERGE INTO users USING \\(source)"
        let replace = "REPLACE INTO users VALUES (\\(id))"
        let execute = "EXECUTE \\(procedure)"
        let cte = "WITH recent AS (SELECT id FROM events) SELECT * FROM recent WHERE id = \\(id)"
        """

        let findings = try await analyze(source)

        XCTAssertEqual(findings.count, 12)
        XCTAssertEqual(
            Set(findings.compactMap { $0.supportingContext["statementKind"] }),
            ["SELECT", "INSERT", "UPDATE", "DELETE", "WITH", "CREATE", "DROP", "ALTER", "TRUNCATE", "MERGE", "REPLACE", "EXECUTE"]
        )
    }

    func testRecognizesStatementsAfterLeadingSQLComments() async throws {
        let findings = try await analyze(#"""
        let lineComment = """
            -- tenant lookup
            SELECT id FROM users WHERE tenant_id = \(tenantID)
            """
        let blockComment = """
            /* tenant cleanup */
            DELETE FROM sessions WHERE tenant_id = \(tenantID)
            """
        """#)

        XCTAssertEqual(findings.count, 2)
        XCTAssertEqual(
            Set(findings.compactMap { $0.supportingContext["statementKind"] }),
            ["SELECT", "DELETE"]
        )
    }

    func testRejectsUnterminatedLeadingSQLComments() async throws {
        let findings = try await analyze(#"let query = "/* SELECT id FROM users \(id)""#)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRecognizesMultilineSQL() async throws {
        let findings = try await analyze(#"""
        let query = """
            SELECT id, name
            FROM users
            WHERE tenant_id = \(tenantID)
            """
        """#)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["statementKind"], "SELECT")
    }

    func testRecognizesRawStringInterpolation() async throws {
        let findings = try await analyze(##"""
        let query = #"SELECT * FROM users WHERE id = \#(id)"#
        """##)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["statementKind"], "SELECT")
    }

    func testConstantInterpolationStillRequiresReviewWithoutClaimingUntrustedInput() async throws {
        let findings = try await analyze(#"let query = "SELECT * FROM users LIMIT \(10)""#)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["inputTrustEvidence"], "unproven")
        XCTAssertFalse(findings.first?.message.contains("untrusted") ?? true)
    }

    func testAllowsParameterizedAndConstantQueries() async throws {
        let findings = try await analyze("""
        let parameterized = "SELECT * FROM users WHERE id = ?"
        let constant = "DELETE FROM sessions WHERE expired = true"
        database.execute(parameterized, parameters: [id])
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRejectsIncompleteSQLKeywordFragments() async throws {
        let findings = try await analyze("""
        let select = "SELECT \\(selection)"
        let insert = "INSERT \\(description)"
        let update = "UPDATE \\(status)"
        let delete = "DELETE \\(item)"
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRejectsInterpolatedProductProse() async throws {
        let findings = try await analyze("""
        let message = "Drop projects here to move them into \\(visibleTitle)."
        let label = "Create task from capture, \\(visibleTitle)"
        let summary = "Selected \\(count) items from the list"
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRejectsSwiftAPINamesThatContainSQLWords() async throws {
        let findings = try await analyze("""
        let combined = "Combined: \\(left.union(right))"
        let update = "Last update: \\(lastUpdate)"
        let selection = "Selected: \\(selectedItems)"
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    private func analyze(
        _ source: String,
        configuration: Configuration = Configuration()
    ) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: SQLInjectionPatternRule(),
            source: source,
            configuration: configuration
        )
    }
}
