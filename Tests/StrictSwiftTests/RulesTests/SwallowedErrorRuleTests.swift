import XCTest
@testable import SwiftAssistCore

final class SwallowedErrorRuleTests: XCTestCase {
    func testReportsUnexplainedEmptyCatchWithoutOfferingSourceEdits() async throws {
        let findings = try await analyze("""
        func load() {
            do {
                try performWork()
            } catch {}
        }
        """)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.supportingContext["catchKind"], "empty")
        XCTAssertEqual(finding.supportingContext["statementCount"], "0")
        XCTAssertEqual(finding.supportingContext["errorDisposition"], "unproven")
        XCTAssertEqual(
            finding.supportingContext["transformationAuthority"],
            "control-flow-specific-review"
        )
        XCTAssertTrue(finding.structuredFixes.isEmpty)
    }

    func testDescriptorRemainsAdvisoryWithoutGenericFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "swallowed-error")
        )

        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertEqual(descriptor.provenance, .syntax)
        XCTAssertEqual(descriptor.fixPolicy, .none)
        XCTAssertFalse(descriptor.gateable)
    }

    func testUsesConfiguredSeverityAndHonorsDisabledConfiguration() async throws {
        let warningConfiguration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "swallowed-error": RuleSpecificConfiguration(
                        ruleId: "swallowed-error",
                        severity: .error
                    ),
                ]
            )
        )
        let disabledConfiguration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "swallowed-error": RuleSpecificConfiguration(
                        ruleId: "swallowed-error",
                        enabled: false
                    ),
                ]
            )
        )
        let source = """
        do {
            try performWork()
        } catch {}
        """

        let configured = try await analyze(source, configuration: warningConfiguration)
        let disabled = try await analyze(source, configuration: disabledConfiguration)

        XCTAssertEqual(configured.map(\.severity), [.error])
        XCTAssertTrue(disabled.isEmpty)
    }

    func testAllowsDocumentedBestEffortExpectedAndExplicitPatternCatches() async throws {
        let findings = try await analyze("""
        do {
            try removeTemporaryFile()
        } catch {
            // Best-effort cleanup must not replace the primary result.
        }

        do {
            try requireFailure()
        } catch {
            // Expected: reaching this branch proves the operation failed.
        }

        do {
            try waitForWork()
        } catch CancellationError.cancelled {}
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testVagueCommentDoesNotCountAsRationale() async throws {
        let findings = try await analyze("""
        do {
            try performWork()
        } catch {
            // Empty catch.
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.supportingContext["catchKind"], "empty")
    }

    func testReportsExactDirectAndMemberLoggingCalls() async throws {
        let findings = try await analyze("""
        do {
            try firstOperation()
        } catch {
            print(error)
            debugPrint(error)
        }

        do {
            try secondOperation()
        } catch {
            logger.error("Failure: \\(error)")
        }
        """)

        XCTAssertEqual(findings.count, 2)
        XCTAssertTrue(findings.allSatisfy {
            $0.supportingContext["catchKind"] == "logging-only"
        })
        XCTAssertEqual(
            Set(findings.compactMap { $0.supportingContext["statementCount"] }),
            ["1", "2"]
        )
    }

    func testLoggingRationaleCanDocumentIntentionalContinuation() async throws {
        let findings = try await analyze("""
        do {
            try refreshCache()
        } catch {
            // Best-effort: stale cache data remains valid until the next refresh.
            logger.warning("Refresh failed: \\(error)")
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotMatchLoggingNamesBySubstringOrStringContents() async throws {
        let findings = try await analyze("""
        do {
            try firstOperation()
        } catch {
            sprint(error)
        }

        do {
            try secondOperation()
        } catch {
            printerrorDetails(error)
        }

        do {
            try thirdOperation()
        } catch {
            recover("https://example.com/errors")
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotReportRecoveryOrControlFlow() async throws {
        let findings = try await analyze("""
        do {
            try firstOperation()
        } catch {
            logger.error("Failure: \\(error)")
            recoverFromFailure()
        }

        do {
            try secondOperation()
        } catch {
            throw error
        }

        do {
            try thirdOperation()
        } catch {
            return
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    private func analyze(
        _ source: String,
        configuration: Configuration = Configuration()
    ) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: SwallowedErrorRule(),
            source: source,
            configuration: configuration
        )
    }
}
