import Foundation
@testable import SwiftAssistCore
import XCTest

final class VerificationProcessRunnerTests: XCTestCase {
    func testRelativeCommandUsesConfiguredEnvironmentAndCapturesBothStreams() throws {
        let workingDirectory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workingDirectory) }

        let result = VerificationProcessRunner.run(
            executable: "sh",
            arguments: [
                "-c",
                "printf '%s' \"$SWIFTASSIST_RUNNER_VALUE\"; printf 'standard-error' >&2",
            ],
            workingDirectory: workingDirectory,
            environment: ["SWIFTASSIST_RUNNER_VALUE": "configured-value"],
            timeoutSeconds: 10
        )

        XCTAssertEqual(result.exitCode, 0, result.output)
        XCTAssertFalse(result.timedOut)
        XCTAssertTrue(result.output.contains("configured-value"))
        XCTAssertTrue(result.output.contains("standard-error"))
        XCTAssertGreaterThanOrEqual(result.durationSeconds, 0)
    }

    func testAbsoluteCommandRunsInRequestedWorkingDirectory() throws {
        let workingDirectory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workingDirectory) }

        let result = VerificationProcessRunner.run(
            executable: "/bin/pwd",
            arguments: ["-P"],
            workingDirectory: workingDirectory,
            timeoutSeconds: 10
        )

        XCTAssertEqual(result.exitCode, 0, result.output)
        let reportedPath = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedPath = workingDirectory.standardizedFileURL.path
        let acceptedPaths = expectedPath.hasPrefix("/var/")
            ? Set([expectedPath, "/private" + expectedPath])
            : Set([expectedPath])
        XCTAssertTrue(
            acceptedPaths.contains(reportedPath),
            "Expected one of \(acceptedPaths.sorted()), received \(reportedPath)"
        )
    }

    func testLaunchFailureReturnsDiagnosticWithoutReportingTimeout() throws {
        let workingDirectory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workingDirectory) }

        let result = VerificationProcessRunner.run(
            executable: "/swiftassist-tests/missing-executable",
            arguments: [],
            workingDirectory: workingDirectory,
            timeoutSeconds: 10
        )

        XCTAssertEqual(result.exitCode, -1)
        XCTAssertFalse(result.timedOut)
        XCTAssertFalse(result.output.isEmpty)
    }

    func testNegativeTimeoutIsSafelyTreatedAsImmediateTimeout() throws {
        let workingDirectory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: workingDirectory) }

        let result = VerificationProcessRunner.run(
            executable: "/bin/sleep",
            arguments: ["30"],
            workingDirectory: workingDirectory,
            timeoutSeconds: -1
        )

        XCTAssertEqual(result.exitCode, -2)
        XCTAssertTrue(result.timedOut)
        XCTAssertLessThan(result.durationSeconds, 6)
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-process-runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }
}
