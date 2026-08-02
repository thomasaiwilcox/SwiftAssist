import Foundation
import XCTest
@testable import SwiftAssistCore

final class OpportunityCLIContractTests: XCTestCase {
    func testCLIRecordsReportsAssessesAndRendersReadOnlyScaffold() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let sourceURL = fixture.candidate.appendingPathComponent("Sources/App/Value.swift")
        let sourceBefore = try Data(contentsOf: sourceURL)
        let registryBefore = TransformationRegistry.builtIn.fingerprint
        let scenariosBefore = EngineeringScenarioCatalog.builtIn.fingerprint
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-CLI-OBS-0001",
            review: reviewPath,
            rationale: "The exact installed recipe stopped before one bounded surface."
        )

        let recorded = try runCLI(
            ["opportunities", "record", request.path, "--format", "json"],
            in: fixture.candidate
        )
        XCTAssertEqual(recorded.status, 0, recorded.stderr)
        let observationEnvelope = try jsonObject(recorded.stdout)
        XCTAssertEqual(
            observationEnvelope["format"] as? String,
            "swiftassist-recipe-opportunity-observation-envelope"
        )
        let observationHash = try XCTUnwrap(observationEnvelope["canonicalSHA256"] as? String)

        let bounded = try runCLI(
            [
                "opportunities", "list", "--format", "agent",
                "--budget-bytes", "512",
            ],
            in: fixture.candidate
        )
        XCTAssertEqual(bounded.status, 0, bounded.stderr)
        XCTAssertLessThanOrEqual(bounded.stdout.count, 512)
        let boundedEnvelope = try jsonObject(bounded.stdout)
        XCTAssertEqual(boundedEnvelope["format"] as? String, "swiftassist-artifact-reference")
        let artifact = try XCTUnwrap(boundedEnvelope["artifact"] as? [String: Any])
        let artifactPath = try XCTUnwrap(artifact["path"] as? String)
        let completeList = try Data(
            contentsOf: fixture.candidate.appendingPathComponent(artifactPath)
        )
        XCTAssertEqual(SHA256Digest.hexDigest(completeList), artifact["sha256"] as? String)

        let assessmentRequest = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-CLI-ASSESS-0001",
            version: 1,
            coverage: [(
                observationHash,
                "supporting",
                "The exact observation supports the bounded candidate mechanic."
            )],
            selectedExemplars: [observationHash]
        )
        let assessed = try runCLI(
            ["opportunities", "assess", assessmentRequest.path, "--format", "json"],
            in: fixture.candidate
        )
        XCTAssertEqual(assessed.status, 0, assessed.stderr)
        XCTAssertEqual(
            try jsonObject(assessed.stdout)["format"] as? String,
            "swiftassist-recipe-opportunity-assessment-envelope"
        )

        let report = try runCLI(
            [
                "opportunities", "report", "--topic", "selection-command-propagation",
                "--format", "markdown",
            ],
            in: fixture.candidate
        )
        XCTAssertEqual(report.status, 0, report.stderr)
        let reportText = String(decoding: report.stdout, as: UTF8.self)
        XCTAssertTrue(reportText.contains("Passing configured reviews"))
        XCTAssertTrue(reportText.contains("outdated-for-current-topic") == false)
        let escaped = fixture.candidate.appendingPathComponent("escaped.md")
        let escapedReport = try runCLI(
            [
                "opportunities", "report", "--topic", "selection-command-propagation",
                "--output", escaped.path,
            ],
            in: fixture.candidate
        )
        XCTAssertNotEqual(escapedReport.status, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: escaped.path))

        let scaffold = try runCLI(
            [
                "opportunities", "scaffold", "NORTHSTAR-CLI-ASSESS-0001",
                "--format", "json",
            ],
            in: fixture.candidate
        )
        XCTAssertEqual(scaffold.status, 0, scaffold.stderr)
        let checklist = try jsonObject(scaffold.stdout)
        XCTAssertEqual(checklist["format"] as? String, "swiftassist-recipe-authoring-checklist")
        XCTAssertTrue((checklist["authorityNotice"] as? String)?.contains("grants no") == true)
        XCTAssertNil(checklist["operations"])

        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceBefore)
        XCTAssertEqual(TransformationRegistry.builtIn.fingerprint, registryBefore)
        XCTAssertEqual(EngineeringScenarioCatalog.builtIn.fingerprint, scenariosBefore)
    }

    func testCLIConfinesDerivedReportsAndAdvertisesScaffoldAsReadOnly() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-opportunity-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let help = try runCLI(["opportunities", "scaffold", "--help"], in: root)
        XCTAssertEqual(help.status, 0, help.stderr)
        let helpText = String(decoding: help.stdout, as: UTF8.self)
        XCTAssertTrue(helpText.contains("read-only recipe-authoring checklist"))
        XCTAssertTrue(helpText.contains("never creates Swift source"))

        let approveHelp = try runCLI(["opportunities", "approve", "--help"], in: root)
        XCTAssertEqual(approveHelp.status, 0, approveHelp.stderr)
        XCTAssertTrue(String(decoding: approveHelp.stdout, as: UTF8.self).contains("configured reviewer"))

        let opportunitiesHelp = try runCLI(["opportunities", "--help"], in: root)
        XCTAssertEqual(opportunitiesHelp.status, 0, opportunitiesHelp.stderr)
        let opportunityCommands = String(decoding: opportunitiesHelp.stdout, as: UTF8.self)
        for command in [
            "record", "list", "show", "attach-evidence", "comment", "assess", "compare",
            "cluster", "merge", "split", "classify", "mark-exemplar", "reject", "approve",
            "scaffold", "gaps", "value", "unresolved", "state", "transition", "policy-template",
        ] {
            XCTAssertTrue(opportunityCommands.contains(command), "missing opportunities \(command) command")
        }

        let recipesHelp = try runCLI(["recipes", "--help"], in: root)
        XCTAssertEqual(recipesHelp.status, 0, recipesHelp.stderr)
        let recipesText = String(decoding: recipesHelp.stdout, as: UTF8.self)
        for command in ["validate", "admit", "publish", "deprecate", "revoke", "registry"] {
            XCTAssertTrue(recipesText.contains(command), "missing recipes \(command) command")
        }

    }

    private func runCLI(
        _ arguments: [String],
        in workingDirectory: URL
    ) throws -> (status: Int32, stdout: Data, stderr: String) {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("swiftassist")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            stdout.fileHandleForReading.readDataToEndOfFile(),
            String(
                data: stderr.fileHandleForReading.readDataToEndOfFile(),
                encoding: .utf8
            ) ?? ""
        )
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
