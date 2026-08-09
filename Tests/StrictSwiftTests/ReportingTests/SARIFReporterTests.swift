import Foundation
import XCTest
@testable import SwiftAssistCore

final class SARIFReporterTests: XCTestCase {
    func testEnvelopeAndToolMetadata() throws {
        let log = try makeLog([makeViolation()])
        let driver = try toolDriver(in: log)

        XCTAssertEqual(
            log["$schema"] as? String,
            "https://raw.githubusercontent.com/oasis-tcs/sarif-spec/master/Schemata/sarif-schema-2.1.0.json"
        )
        XCTAssertEqual(log["version"] as? String, "2.1.0")
        XCTAssertEqual(driver["name"] as? String, "SwiftAssist")
        XCTAssertEqual(driver["version"] as? String, SwiftAssistVersion.current)
        XCTAssertEqual(driver["semanticVersion"] as? String, SwiftAssistVersion.current)
    }

    func testResultsMapViolationsInStableOrder() throws {
        let violations = [
            makeViolation(ruleId: "data-race", line: 20, message: "Second"),
            makeViolation(
                ruleId: "force-unwrap",
                line: 10,
                severity: .error,
                message: "First",
                evidence: .deterministic
            )
        ]

        let results = try results(for: violations)

        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0]["ruleId"] as? String, "force-unwrap")
        XCTAssertEqual(results[0]["level"] as? String, "error")
        XCTAssertEqual((results[0]["message"] as? [String: Any])?["text"] as? String, "First")
        XCTAssertEqual(results[1]["ruleId"] as? String, "data-race")
    }

    func testLocationsAndFingerprintsPreserveFindingIdentity() throws {
        let violation = makeViolation(ruleId: "test", line: 42, column: 10)
        let result = try XCTUnwrap(results(for: [violation]).first)
        let locations = try XCTUnwrap(result["locations"] as? [[String: Any]])
        let physicalLocation = try XCTUnwrap(locations.first?["physicalLocation"] as? [String: Any])
        let artifactLocation = try XCTUnwrap(physicalLocation["artifactLocation"] as? [String: Any])
        let region = try XCTUnwrap(physicalLocation["region"] as? [String: Any])
        let fingerprints = try XCTUnwrap(result["fingerprints"] as? [String: String])

        XCTAssertEqual(artifactLocation["uri"] as? String, "/test/file.swift")
        XCTAssertEqual(artifactLocation["uriBaseId"] as? String, "%SRCROOT%")
        XCTAssertEqual(region["startLine"] as? Int, 42)
        XCTAssertEqual(region["startColumn"] as? Int, 10)
        XCTAssertEqual(fingerprints["stableId"], violation.stableId)
    }

    func testSeverityMappingKeepsOnlyGateableErrorsAsErrors() throws {
        let violations = [
            makeViolation(ruleId: "e", severity: .error, evidence: .deterministic),
            makeViolation(ruleId: "advisory-e", severity: .error),
            makeViolation(ruleId: "w", severity: .warning),
            makeViolation(ruleId: "i", severity: .info),
            makeViolation(ruleId: "h", severity: .hint)
        ]
        let levelPairs: [(String, String)] = try results(for: violations).map { result in
            let ruleId = try XCTUnwrap(result["ruleId"] as? String)
            let level = try XCTUnwrap(result["level"] as? String)
            return (ruleId, level)
        }
        let levelsByRule = Dictionary(uniqueKeysWithValues: levelPairs)

        XCTAssertEqual(levelsByRule["e"], "error")
        XCTAssertEqual(levelsByRule["advisory-e"], "warning")
        XCTAssertEqual(levelsByRule["w"], "warning")
        XCTAssertEqual(levelsByRule["i"], "note")
        XCTAssertEqual(levelsByRule["h"], "note")
    }

    func testRulesAreSortedBrandedAndReferencedByMatchingIndices() throws {
        let violations = [
            makeViolation(ruleId: "force-unwrap"),
            makeViolation(ruleId: "data-race")
        ]
        let log = try makeLog(violations, reporter: SARIFReporter(includeRules: true))
        let driver = try toolDriver(in: log)
        let rules = try XCTUnwrap(driver["rules"] as? [[String: Any]])
        let results = try results(in: log)

        XCTAssertEqual(rules.compactMap { $0["id"] as? String }, ["data-race", "force-unwrap"])
        let firstDescription = try XCTUnwrap(rules.first?["shortDescription"] as? [String: Any])
        XCTAssertEqual(firstDescription["text"] as? String, "SwiftAssist rule: data-race")

        for result in results {
            let ruleId = try XCTUnwrap(result["ruleId"] as? String)
            let ruleIndex = try XCTUnwrap(result["ruleIndex"] as? Int)
            XCTAssertEqual(rules[ruleIndex]["id"] as? String, ruleId)
        }
    }

    func testDisablingRulesOmitsRulesAndResultIndices() throws {
        let log = try makeLog(
            [makeViolation(ruleId: "force-unwrap")],
            reporter: SARIFReporter(includeRules: false)
        )
        let driver = try toolDriver(in: log)
        let result = try XCTUnwrap(results(in: log).first)

        XCTAssertNil(driver["rules"])
        XCTAssertNil(result["ruleIndex"])
    }

    func testEmptyReportCarriesInvocationSchema() throws {
        let log = try makeLog([])
        let run = try firstRun(in: log)
        let results = try XCTUnwrap(run["results"] as? [[String: Any]])
        let invocations = try XCTUnwrap(run["invocations"] as? [[String: Any]])
        let properties = try XCTUnwrap(invocations.first?["properties"] as? [String: Any])

        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(properties["strictSwiftSchemaVersion"] as? Int, 2)
    }

    private func makeViolation(
        ruleId: String = "test-rule",
        line: Int = 1,
        column: Int = 1,
        severity: DiagnosticSeverity = .warning,
        message: String = "Test violation",
        evidence: EvidenceTier = .advisory
    ) -> Violation {
        Violation(
            ruleId: ruleId,
            category: .safety,
            severity: severity,
            message: message,
            location: Location(
                file: URL(fileURLWithPath: "/test/file.swift"),
                line: line,
                column: column
            ),
            evidence: evidence
        )
    }

    private func makeLog(
        _ violations: [Violation],
        reporter: SARIFReporter = SARIFReporter()
    ) throws -> [String: Any] {
        let output = try reporter.generateReport(violations)
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
        )
    }

    private func firstRun(in log: [String: Any]) throws -> [String: Any] {
        let runs = try XCTUnwrap(log["runs"] as? [[String: Any]])
        XCTAssertEqual(runs.count, 1)
        return try XCTUnwrap(runs.first)
    }

    private func toolDriver(in log: [String: Any]) throws -> [String: Any] {
        let run = try firstRun(in: log)
        let tool = try XCTUnwrap(run["tool"] as? [String: Any])
        return try XCTUnwrap(tool["driver"] as? [String: Any])
    }

    private func results(for violations: [Violation]) throws -> [[String: Any]] {
        try results(in: makeLog(violations))
    }

    private func results(in log: [String: Any]) throws -> [[String: Any]] {
        let run = try firstRun(in: log)
        return try XCTUnwrap(run["results"] as? [[String: Any]])
    }
}
