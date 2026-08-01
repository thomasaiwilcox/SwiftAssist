import Foundation
import XCTest

final class CLIScopeOptionContractTests: XCTestCase {
    func testCheckAndCISourceRoleTestDefaultsScopeToTests() throws {
        let fixture = try makeFixture()

        for command in ["check", "ci"] {
            let result = try runCLI(
                [
                    command,
                    fixture.source.path,
                    "--source-role", "test",
                    "--test-policy", "test-rules-only",
                    "--semantic", "off",
                    "--config", fixture.configuration.path,
                    "--format", "json",
                    "--fail-on-error", "false",
                ] + (command == "check" ? ["--no-cache", "--no-violation-cache"] : []),
                workingDirectory: fixture.root
            )

            XCTAssertEqual(result.status, 0, result.stderr)
            let report = try XCTUnwrap(
                JSONSerialization.jsonObject(with: result.stdout) as? [String: Any]
            )
            XCTAssertEqual(report["analysisScope"] as? String, "tests")
            XCTAssertEqual(
                (report["sourceCounts"] as? [String: Int])?["test"],
                1
            )
        }
    }

    func testExplicitScopeOverridesSourceRoleFallback() throws {
        let fixture = try makeFixture()
        let result = try runCLI(
            [
                "check",
                fixture.source.path,
                "--scope", "production",
                "--source-role", "test",
                "--semantic", "off",
                "--config", fixture.configuration.path,
                "--format", "json",
                "--fail-on-error", "false",
                "--no-cache",
                "--no-violation-cache",
            ],
            workingDirectory: fixture.root
        )

        XCTAssertEqual(result.status, 0, result.stderr)
        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(with: result.stdout) as? [String: Any]
        )
        XCTAssertEqual(report["analysisScope"] as? String, "production")
        XCTAssertEqual(
            (report["sourceCounts"] as? [String: Int])?["production"],
            0
        )
    }

    func testBaselineAcceptsSharedScopeOptions() throws {
        let fixture = try makeFixture()
        let baseline = fixture.root.appendingPathComponent("baseline.json")
        let result = try runCLI(
            [
                "baseline",
                fixture.source.path,
                "--source-role", "test",
                "--test-policy", "strict",
                "--config", fixture.configuration.path,
                "--output", baseline.path,
            ],
            workingDirectory: fixture.root
        )

        XCTAssertEqual(result.status, 0, result.stderr)
        XCTAssertTrue(FileManager.default.fileExists(atPath: baseline.path))
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: baseline))
                as? [String: Any]
        )
        let violations = try XCTUnwrap(object["violations"] as? [[String: Any]])
        XCTAssertTrue(violations.allSatisfy { $0["sourceRole"] as? String == "test" })
    }

    func testAllCommandsRejectInvalidScopeThroughSharedParser() throws {
        let fixture = try makeFixture()
        for command in ["check", "ci", "baseline"] {
            let result = try runCLI(
                [command, fixture.source.path, "--scope", "invalid"],
                workingDirectory: fixture.root
            )
            XCTAssertNotEqual(result.status, 0)
            XCTAssertTrue(
                result.stderr.contains(
                    "Unknown scope 'invalid'. Expected production, tests, or all."
                ),
                result.stderr
            )
        }
    }

    func testSharedParserRejectsInvalidPolicyAndRole() throws {
        let fixture = try makeFixture()
        let invalidPolicy = try runCLI(
            ["check", fixture.source.path, "--test-policy", "invalid"],
            workingDirectory: fixture.root
        )
        XCTAssertNotEqual(invalidPolicy.status, 0)
        XCTAssertTrue(invalidPolicy.stderr.contains("Unknown test policy 'invalid'"))

        let invalidRole = try runCLI(
            ["check", fixture.source.path, "--source-role", "invalid"],
            workingDirectory: fixture.root
        )
        XCTAssertNotEqual(invalidRole.status, 0)
        XCTAssertTrue(invalidRole.stderr.contains("Unknown source role 'invalid'"))
    }

    private func makeFixture() throws -> (
        root: URL,
        source: URL,
        configuration: URL
    ) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-cli-scope-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }

        let sources = root.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(
            at: sources,
            withIntermediateDirectories: true
        )
        let source = sources.appendingPathComponent("Fixture.swift")
        try """
        func requiredValue(_ value: Int?) -> Int {
            value!
        }
        """.write(to: source, atomically: true, encoding: .utf8)

        let configuration = root.appendingPathComponent(".strictswift.yml")
        try """
        schema: 2
        profile: standard
        semanticMode: off
        """.write(to: configuration, atomically: true, encoding: .utf8)
        return (root, source, configuration)
    }

    private func runCLI(
        _ arguments: [String],
        workingDirectory: URL
    ) throws -> (status: Int32, stdout: Data, stderr: String) {
        let process = Process()
        process.executableURL = try strictSwiftExecutable()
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

    private func strictSwiftExecutable() throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("strictswift")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return executable
    }
}
