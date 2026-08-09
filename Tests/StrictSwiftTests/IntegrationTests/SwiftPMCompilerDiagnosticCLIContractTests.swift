import Foundation
import XCTest
@testable import SwiftAssistCore

final class SwiftPMDiagnosticCLIContractTests: XCTestCase {
    func testCaptureProducesValidatedEvidenceConsumedByCheck() throws {
        let repository = repositoryRoot()
        let buildPath = swiftPMBuildPath()
        let outputRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-diagnostic-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputRoot) }
        try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
        let sourcePath = "Sources/StrictSwiftCoreCompatibility/Exports.swift"
        let evidenceURL = outputRoot.appendingPathComponent("compiler-evidence.json")

        let capture = try runCLI([
            "evidence", "capture-swiftpm-diagnostics", sourcePath,
            "--project-root", repository.path,
            "--semantic-build-path", buildPath.path,
            "--output", evidenceURL.path
        ], in: repository)
        XCTAssertEqual(capture.status, 0, capture.stderr)

        let manifest = try JSONDecoder().decode(
            CompilerEvidenceManifest.self,
            from: readTestArtifact(from: evidenceURL)
        )
        XCTAssertEqual(Set(manifest.invocations.map(\.moduleName)), ["StrictSwiftCore"])
        XCTAssertEqual(manifest.invocations.count, 2)
        XCTAssertEqual(
            Set(manifest.invocations.map(\.id).compactMap { $0.split(separator: "-").last }),
            ["module", "sil"]
        )
        XCTAssertEqual(manifest.coverage.map(\.ruleId), [
            "actor-isolation", "api-availability", "data-race", "deprecated-api",
            "exclusive-access", "global-state", "main-thread-ui", "mutable-static",
            "non-sendable-capture"
        ])
        XCTAssertTrue(manifest.findings.isEmpty)

        let check = try runCLI([
            "check", sourcePath,
            "--semantic", "off",
            "--compiler-evidence", evidenceURL.path,
            "--format", "json",
            "--fail-on-error", "false",
            "--no-cache",
            "--no-violation-cache"
        ], in: repository)
        XCTAssertEqual(check.status, 0, check.stderr)
        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(with: check.stdout) as? [String: Any]
        )
        let skipped = Set((report["skippedRules"] as? [[String: Any]] ?? []).compactMap {
            $0["ruleId"] as? String
        })
        XCTAssertFalse(skipped.contains("actor-isolation"))
        XCTAssertFalse(skipped.contains("data-race"))
        XCTAssertFalse(skipped.contains("deprecated-api"))
        XCTAssertFalse(skipped.contains("exclusive-access"))
        XCTAssertFalse(skipped.contains("global-state"))
        XCTAssertFalse(skipped.contains("main-thread-ui"))
        XCTAssertFalse(skipped.contains("mutable-static"))
        XCTAssertFalse(skipped.contains("non-sendable-capture"))
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func swiftPMBuildPath() -> URL {
        Bundle(for: type(of: self)).bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
