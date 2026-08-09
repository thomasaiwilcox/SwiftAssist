import XCTest
@testable import SwiftAssistCore

final class CopyOnWriteRuleTests: XCTestCase {
    func testReportsAliasThenMutateAsUnmeasuredDetachCandidate() async throws {
        let findings = try await analyze("""
        func update(_ values: [Int]) -> [Int] {
            var result = values
            result.append(42)
            return result
        }
        """)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.supportingContext["original"], "values")
        XCTAssertEqual(finding.supportingContext["alias"], "result")
        XCTAssertEqual(finding.supportingContext["mutation"], "append")
        XCTAssertEqual(finding.supportingContext["compiledCopyEvidence"], "unavailable")
        XCTAssertEqual(
            finding.supportingContext["transformationAuthority"],
            "measurement-or-rationale-required"
        )
        XCTAssertTrue(finding.structuredFixes.isEmpty)
    }

    func testDescriptorRemainsAdvisoryWithoutFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "copy-on-write")
        )

        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertEqual(descriptor.provenance, .syntax)
        XCTAssertEqual(descriptor.fixPolicy, .none)
        XCTAssertFalse(descriptor.gateable)
    }

    func testDocumentedIntentionalValueCopyIsNotReported() async throws {
        let findings = try await analyze("""
        func extendParserCoverage(_ requested: Set<String>) -> Set<String> {
            // copy-on-write: parser coverage adds a synthetic ID while requested authority stays exact.
            var parsed = requested
            parsed.insert("synthetic")
            return parsed
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRationaleRequiresExactMarkerAndNonemptyReason() async throws {
        let findings = try await analyze("""
        func update(_ first: [Int], _ second: [Int]) {
            // This copy is intentional.
            var firstResult = first
            firstResult.append(1)

            // copy-on-write:
            var secondResult = second
            secondResult.append(2)
        }
        """)

        XCTAssertEqual(findings.count, 2)
    }

    func testDoesNotReportImmutableAliasOrUniqueMutation() async throws {
        let findings = try await analyze("""
        func read(_ values: [Int]) -> Int? {
            let alias = values
            return alias.first
        }

        func append(_ value: Int, to values: inout [Int]) {
            values.append(value)
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotCrossLocalFunctionFlowBoundary() async throws {
        let findings = try await analyze("""
        func outer(_ values: [Int]) {
            var result = values
            func mutateLater() {
                result.append(42)
            }
            consume(mutateLater)
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotReportNonCopyOnWriteValues() async throws {
        let findings = try await analyze("""
        struct SmallValue {
            var count: Int
        }

        func update(_ value: SmallValue) {
            var result = value
            result.count += 1
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testUsesConfiguredSeverityAndHonorsDisabledConfiguration() async throws {
        let source = """
        func update(_ values: [Int]) {
            var result = values
            result.append(42)
        }
        """
        let errorConfiguration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "copy-on-write": RuleSpecificConfiguration(
                        ruleId: "copy-on-write",
                        severity: .error
                    ),
                ]
            )
        )
        let disabledConfiguration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "copy-on-write": RuleSpecificConfiguration(
                        ruleId: "copy-on-write",
                        enabled: false
                    ),
                ]
            )
        )

        let configured = try await analyze(source, configuration: errorConfiguration)
        let disabled = try await analyze(source, configuration: disabledConfiguration)

        XCTAssertEqual(configured.map(\.severity), [.error])
        XCTAssertTrue(disabled.isEmpty)
    }

    private func analyze(
        _ source: String,
        configuration: Configuration = Configuration()
    ) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: CopyOnWriteRule(),
            source: source,
            configuration: configuration
        )
    }
}
