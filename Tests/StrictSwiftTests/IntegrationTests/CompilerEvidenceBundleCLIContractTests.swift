import Foundation
import XCTest
@testable import SwiftAssistCore

final class CompilerEvidenceBundleCLIContractTests: XCTestCase {
    func testMergeBundlesManifestAndFirstPartyResolvedCallExport() throws {
        let repository = repositoryRoot()
        let buildPath = swiftPMBuildPath()
        let outputRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-bundle-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputRoot) }
        try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)

        let sourcePath = "Sources/StrictSwiftCore/Rules/CriticalSectionAwaitRule.swift"
        let sourceFile = try SourceFile(url: repository.appendingPathComponent(sourcePath))
        let manifestURL = outputRoot.appendingPathComponent("diagnostics.json")
        let artifactURL = outputRoot.appendingPathComponent("resolved-calls.json")
        let bundleURL = outputRoot.appendingPathComponent("bundle.json")
        let validationURL = outputRoot.appendingPathComponent("validation.json")
        try encoded(diagnosticManifest(sourcePath: sourcePath, sourceFile: sourceFile))
            .write(to: manifestURL, options: .atomic)

        let export = try runCLI([
            "evidence", "export-resolved-calls", sourcePath,
            "--project-root", repository.path,
            "--semantic-build-path", buildPath.path,
            "--output", artifactURL.path,
        ], in: repository)
        XCTAssertEqual(export.status, 0, export.stderr)

        let merge = try runCLI([
            "evidence", "merge", manifestURL.path, artifactURL.path,
            "--kind", "compiler",
            "--project-root", repository.path,
            "--semantic-build-path", buildPath.path,
            "--output", bundleURL.path,
        ], in: repository)
        XCTAssertEqual(merge.status, 0, merge.stderr)

        let bundle = try JSONDecoder().decode(
            CompilerEvidenceBundle.self,
            from: readTestArtifact(from: bundleURL)
        )
        XCTAssertEqual(bundle.format, CompilerEvidenceBundle.formatIdentifier)
        XCTAssertEqual(bundle.manifests.count, 1)
        XCTAssertEqual(bundle.resolvedCallArtifacts.count, 1)

        let validation = try runCLI([
            "evidence", "validate", bundleURL.path,
            "--kind", "compiler",
            "--project-root", repository.path,
            "--semantic-build-path", buildPath.path,
            "--output", validationURL.path,
        ], in: repository)
        XCTAssertEqual(validation.status, 0, validation.stderr)
        let validationObject = try jsonObject(at: validationURL)
        XCTAssertEqual(validationObject["valid"] as? Bool, true)
        XCTAssertEqual(validationObject["coverageCount"] as? Int, 3)
        XCTAssertEqual(validationObject["sourceCount"] as? Int, 1)

        let check = try runCLI([
            "check", sourcePath,
            "--semantic", "off",
            "--semantic-build-path", buildPath.path,
            "--compiler-evidence", bundleURL.path,
            "--format", "json",
            "--fail-on-error", "false",
            "--no-cache",
            "--no-violation-cache",
        ], in: repository)
        XCTAssertEqual(check.status, 0, check.stderr)
        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(with: check.stdout) as? [String: Any]
        )
        let skippedRules = (report["skippedRules"] as? [[String: Any]] ?? [])
            .compactMap { $0["ruleId"] as? String }
        XCTAssertFalse(skippedRules.contains("critical-section-await"))
        XCTAssertFalse(skippedRules.contains("deprecated-api"))
        XCTAssertFalse(skippedRules.contains("main-actor-blocking"))
    }

    private func diagnosticManifest(
        sourcePath: String,
        sourceFile: SourceFile
    ) -> CompilerEvidenceManifest {
        let invocation = CompilerInvocationEvidence(
            id: "fixture-diagnostic-invocation",
            moduleName: "SwiftAssistCore",
            compilerVersion: "Swift test fixture",
            argumentsSHA256: SHA256Digest.hexDigest("fixture arguments"),
            diagnosticsSHA256: SHA256Digest.hexDigest("fixture diagnostics"),
            exitStatus: 0,
            diagnosticsComplete: true,
            sources: [CompilerEvidenceSource(
                path: sourcePath,
                sha256: sourceFile.contentSHA256
            )]
        )
        return CompilerEvidenceManifest(
            producer: "swiftassist-tests/diagnostic-fixture",
            invocations: [invocation],
            coverage: [CompilerRuleCoverage(
                ruleId: "deprecated-api",
                invocationIds: [invocation.id]
            )],
            findings: []
        )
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

    private func encoded<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }

    private func jsonObject(at url: URL) throws -> [String: Any] {
        try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: url)) as? [String: Any]
        )
    }
}
