import Foundation
@testable import SwiftAssistCore
import XCTest

final class BaselineCLIContractTests: XCTestCase {
    func testCIAutoDiscoversRepositoryConfiguration() throws {
        let fixture = try makeFixture()
        var configuration = Configuration(semanticMode: .off)
        configuration.enableRule("force-unwrap", enabled: false)
        configuration.enableRule("unsafe-documentation", enabled: false)
        try configuration.save(to: fixture.configuration)

        let result = try runCLI(
            [
                "ci", fixture.source.path,
                "--scope", "production",
                "--format", "json",
                "--fail-on-error", "false",
            ],
            in: fixture.root
        )

        XCTAssertEqual(result.status, 0, result.stderr)
        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(with: result.stdout) as? [String: Any]
        )
        XCTAssertEqual((report["violations"] as? [[String: Any]])?.count, 0)
    }

    func testBaselineAutoDiscoversRepositoryConfiguration() throws {
        let fixture = try makeFixture()
        var configuration = Configuration(semanticMode: .off)
        configuration.enableRule("force-unwrap", enabled: false)
        configuration.enableRule("unsafe-documentation", enabled: false)
        try configuration.save(to: fixture.configuration)

        let output = fixture.root.appendingPathComponent("baseline.json")
        let result = try runBaseline(
            source: fixture.source,
            output: output,
            workingDirectory: fixture.root
        )

        XCTAssertEqual(result.status, 0, result.stderr)
        XCTAssertTrue(result.stdoutText.contains("No violations found"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testBaselineUpdateWritesAnEmptyBaselineWhenAllFindingsAreFixed() throws {
        let fixture = try makeFixture()
        try Configuration(semanticMode: .off).save(to: fixture.configuration)
        let output = fixture.root.appendingPathComponent("baseline.json")

        let initial = try runBaseline(
            source: fixture.source,
            output: output,
            workingDirectory: fixture.root
        )
        XCTAssertEqual(initial.status, 0, initial.stderr)
        XCTAssertFalse(try BaselineConfiguration.load(from: output).violations.isEmpty)

        try "func requiredValue(_ value: Int?) -> Int { value ?? 0 }\n".write(
            to: fixture.source,
            atomically: true,
            encoding: .utf8
        )
        let updated = try runBaseline(
            source: fixture.source,
            output: output,
            workingDirectory: fixture.root,
            additionalArguments: ["--update"]
        )

        XCTAssertEqual(updated.status, 0, updated.stderr)
        XCTAssertTrue(try BaselineConfiguration.load(from: output).violations.isEmpty)
    }

    func testBaselineGenerationDoesNotFilterThroughConfiguredBaseline() throws {
        let fixture = try makeFixture()
        let initialConfiguration = fixture.root.appendingPathComponent("initial.yml")
        try Configuration(semanticMode: .off).save(to: initialConfiguration)
        let existingOutput = fixture.root.appendingPathComponent("existing-baseline.json")
        let initial = try runBaseline(
            source: fixture.source,
            output: existingOutput,
            workingDirectory: fixture.root,
            additionalArguments: ["--config", initialConfiguration.path]
        )
        XCTAssertEqual(initial.status, 0, initial.stderr)
        let existingBaseline = try BaselineConfiguration.load(from: existingOutput)
        XCTAssertFalse(existingBaseline.violations.isEmpty)

        let configuredBaseline = fixture.root.appendingPathComponent("configured-baseline.yml")
        try Configuration(
            baseline: existingBaseline,
            semanticMode: .off
        ).save(to: configuredBaseline)
        let regeneratedOutput = fixture.root.appendingPathComponent("regenerated-baseline.json")
        let regenerated = try runBaseline(
            source: fixture.source,
            output: regeneratedOutput,
            workingDirectory: fixture.root,
            additionalArguments: ["--config", configuredBaseline.path]
        )

        XCTAssertEqual(regenerated.status, 0, regenerated.stderr)
        XCTAssertEqual(
            try BaselineConfiguration.load(from: regeneratedOutput).violations.count,
            existingBaseline.violations.count
        )
    }

    private func makeFixture() throws -> (
        root: URL,
        source: URL,
        configuration: URL
    ) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-baseline-cli-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let source = sources.appendingPathComponent("Fixture.swift")
        try "func requiredValue(_ value: Int?) -> Int { value! }\n".write(
            to: source,
            atomically: true,
            encoding: .utf8
        )
        return (
            root,
            source,
            root.appendingPathComponent(".swiftassist.yml")
        )
    }

    private func runBaseline(
        source: URL,
        output: URL,
        workingDirectory: URL,
        additionalArguments: [String] = []
    ) throws -> CLIProcessResult {
        try runCLI(
            [
            "baseline",
            source.path,
            "--scope", "production",
            "--output", output.path,
            ] + additionalArguments,
            in: workingDirectory
        )
    }
}
