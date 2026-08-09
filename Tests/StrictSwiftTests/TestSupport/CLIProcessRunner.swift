import Foundation
import XCTest

struct CLIProcessResult {
    let status: Int32
    let stdout: Data
    let stderr: String

    var stdoutText: String {
        String(decoding: stdout, as: UTF8.self)
    }
}

extension XCTestCase {
    func runCLI(
        _ arguments: [String],
        executableName: String = "swiftassist",
        in workingDirectory: URL
    ) throws -> CLIProcessResult {
        let executable = Bundle(for: type(of: self)).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent(executableName)
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CocoaError(.fileNoSuchFile)
        }

        let captureDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-output-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: captureDirectory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: captureDirectory) }

        let stdoutURL = captureDirectory.appendingPathComponent("stdout")
        let stderrURL = captureDirectory.appendingPathComponent("stderr")
        try Data().write(to: stdoutURL)
        try Data().write(to: stderrURL)
        let stdout = try FileHandle(forWritingTo: stdoutURL)
        let stderr = try FileHandle(forWritingTo: stderrURL)
        defer {
            // best-effort: fallback close must not replace a process-launch or read failure
            try? stdout.close()
            // best-effort: fallback close must not replace a process-launch or read failure
            try? stderr.close()
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        // Files cannot fill a bounded pipe while the parent waits for exit.
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        try stdout.close()
        try stderr.close()

        return CLIProcessResult(
            status: process.terminationStatus,
            stdout: try readTestArtifact(from: stdoutURL),
            stderr: String(decoding: try readTestArtifact(from: stderrURL), as: UTF8.self)
        )
    }
}
