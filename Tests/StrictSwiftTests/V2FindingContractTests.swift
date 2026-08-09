import Foundation
@testable import SwiftAssistCore
import XCTest

extension V2ContractTests {
    func testJSONSchemaCarriesEvidenceCapabilitiesAndSkips() throws {
        let finding = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Force unwrap",
            location: Location(file: URL(fileURLWithPath: "/tmp/Input.swift"), line: 1, column: 1),
            evidence: .deterministic,
            provenance: .syntax,
            matchedConstruct: "value!",
            supportingContext: ["operator": "!"]
        )
        let metadata = AnalysisMetadata(
            semanticMode: .off,
            modeSource: "test",
            capabilities: [.syntax, .projectGraph],
            skippedRules: [
                SkippedRule(
                    ruleId: "actor-isolation",
                    missingCapabilities: [.compiler],
                    reason: "compiler unavailable"
                )
            ]
        )

        let output = try JSONReporter().generateReport([finding], metadata: metadata)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
        )
        let findings = try XCTUnwrap(object["violations"] as? [[String: Any]])

        XCTAssertEqual(object["schemaVersion"] as? Int, 3)
        XCTAssertEqual(object["format"] as? String, "strictswift-json")
        XCTAssertEqual(object["capabilities"] as? [String], ["project-graph", "syntax"])
        XCTAssertEqual(findings.first?["evidence"] as? String, "deterministic")
        XCTAssertEqual(findings.first?["provenance"] as? String, "syntax")
        XCTAssertEqual(findings.first?["gateable"] as? Bool, true)
        XCTAssertEqual(findings.first?["matchedConstruct"] as? String, "value!")
        XCTAssertEqual((object["skippedRules"] as? [[String: Any]])?.count, 1)
        let summary = try XCTUnwrap(object["summary"] as? [String: Any])
        XCTAssertEqual(summary["gateableErrors"] as? Int, 1)
        XCTAssertEqual(summary["advisory"] as? Int, 0)
    }

    func testStableFindingIdentifierUsesOneCrossPlatformAlgorithm() {
        let finding = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Force unwrap",
            location: Location(
                file: URL(fileURLWithPath: "/workspace/Input.swift"),
                line: 7,
                column: 3
            )
        )

        XCTAssertEqual(finding.stableId, "16c7c89e6111e5b5")
    }

    func testEveryReporterCanonicalizesFindingOrder() throws {
        let later = Violation(
            ruleId: "force-try",
            category: .safety,
            severity: .error,
            message: "later",
            location: Location(file: URL(fileURLWithPath: "/tmp/Z.swift"), line: 2, column: 1),
            evidence: .deterministic
        )
        let earlier = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "earlier",
            location: Location(file: URL(fileURLWithPath: "/tmp/A.swift"), line: 1, column: 1),
            evidence: .deterministic
        )
        let metadata = AnalysisMetadata(
            semanticMode: .off,
            modeSource: "test",
            skippedRules: [
                SkippedRule(ruleId: "z-rule", missingCapabilities: [.compiler], reason: "z"),
                SkippedRule(ruleId: "a-rule", missingCapabilities: [.compiler], reason: "a")
            ]
        )
        let reporters: [Reporter] = [
            JSONReporter(), AgentReporter(), SARIFReporter(pretty: false),
            XcodeReporter(), HumanReporter()
        ]

        for reporter in reporters {
            XCTAssertEqual(
                try reporter.generateReport([later, earlier], metadata: metadata),
                try reporter.generateReport([earlier, later], metadata: metadata)
            )
        }
    }

    func testHumanReporterNeverRendersAdvisoryAsAnError() throws {
        let advisory = Violation(
            ruleId: "dead-code",
            category: .architecture,
            severity: .error,
            message: "Review candidate",
            location: Location(file: URL(fileURLWithPath: "/tmp/Input.swift"), line: 1, column: 1),
            evidence: .advisory,
            provenance: .syntax
        )

        let report = try HumanReporter().generateReport([advisory])
        XCTAssertTrue(report.contains("WARNING [ADVISORY; ARCHITECTURE.dead-code]"))
        XCTAssertFalse(report.contains("ERROR ["))
        XCTAssertTrue(report.contains("1 advisory"))
    }

    func testInitialAutomaticFixAllowlistIsEmpty() {
        let fix = StructuredFix(
            title: "Equivalent edit",
            kind: .replace,
            edits: [],
            safety: .equivalent,
            ruleId: "force-unwrap"
        )

        XCTAssertTrue(AutomaticFixPolicy.allowlistedRuleIDs.isEmpty)
        XCTAssertFalse(AutomaticFixPolicy.canApply(fix))
    }

    func testInitialFixWriterRejectsCallerConstructedChanges() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v2-no-write-\(UUID().uuidString).swift")
        try "let value = 1\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        let syntheticResult = FixApplicationResult(
            file: file,
            appliedCount: 1,
            skippedCount: 0,
            originalContent: "let value = 1\n",
            modifiedContent: "let value = 2\n",
            appliedFixes: [],
            skippedFixes: []
        )

        do {
            try await FixApplier().writeResults([syntheticResult])
            XCTFail("The empty v2 allowlist must reject every filesystem write")
        } catch {
            XCTAssertTrue(error is FixError)
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "let value = 1\n")
    }

    func testBaselineFingerprintIsPortableAcrossProjectRoots() {
        let first = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Force unwrap",
            location: Location(file: URL(fileURLWithPath: "/checkout-a/Sources/Input.swift"), line: 3, column: 1)
        )
        let second = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Force unwrap",
            location: Location(file: URL(fileURLWithPath: "/checkout-b/Sources/Input.swift"), line: 3, column: 1)
        )

        let firstFingerprint = ViolationFingerprint(
            violation: first,
            projectRoot: URL(fileURLWithPath: "/checkout-a")
        )
        let secondFingerprint = ViolationFingerprint(
            violation: second,
            projectRoot: URL(fileURLWithPath: "/checkout-b")
        )
        XCTAssertEqual(firstFingerprint, secondFingerprint)
    }
}
