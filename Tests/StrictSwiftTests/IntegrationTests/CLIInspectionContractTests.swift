import Foundation
import XCTest

final class CLIInspectionContractTests: XCTestCase {
    func testImpactAndContextCommandsDispatchToTheirNamedReportTypes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-inspect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/App"),
            withIntermediateDirectories: true
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try "public struct Item { public let id: Int }\n".write(
            to: root.appendingPathComponent("Sources/App/Item.swift"),
            atomically: true,
            encoding: .utf8
        )

        let impact = try inspect("impact", subject: "Item", workingDirectory: root)
        let context = try inspect("context", subject: "Item", workingDirectory: root)

        XCTAssertEqual(impact["format"] as? String, "agent-impact")
        XCTAssertEqual(context["format"] as? String, "agent-context")
        XCTAssertNil(impact["excerpts"])
        XCTAssertNotNil(context["excerpts"])
    }

    private func inspect(
        _ command: String,
        subject: String,
        workingDirectory: URL
    ) throws -> [String: Any] {
        let process = Process()
        process.executableURL = try swiftAssistExecutable()
        process.arguments = [
            "inspect", command, subject,
            "--format", "json",
            "--budget-bytes", "12000",
        ]
        process.currentDirectoryURL = workingDirectory
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        let error = String(
            data: stderr.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, error)
        return try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: stdout.fileHandleForReading.readDataToEndOfFile()
            ) as? [String: Any]
        )
    }

    private func swiftAssistExecutable() throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("swiftassist")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return executable
    }
}
