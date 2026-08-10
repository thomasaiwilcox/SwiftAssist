import Foundation
import XCTest

final class CLIInspectionContractTests: XCTestCase {
    func testCheckReportsActiveProfileAndGuidesUnconfiguredLibraries() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-library-profile-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/Fixture")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        try """
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(
            name: "Fixture",
            products: [.library(name: "Fixture", targets: ["Fixture"])],
            targets: [.target(name: "Fixture")]
        )
        """.write(
            to: root.appendingPathComponent("Package.swift"),
            atomically: true,
            encoding: .utf8
        )
        let source = sources.appendingPathComponent("Fixture.swift")
        try "public struct Fixture {}\n".write(
            to: source,
            atomically: true,
            encoding: .utf8
        )

        let process = Process()
        process.executableURL = try swiftAssistExecutable()
        process.arguments = [
            "check", source.path,
            "--scope", "production",
            "--source-role", "production",
            "--semantic", "off",
            "--format", "json",
            "--fail-on-error", "false",
        ]
        process.currentDirectoryURL = root
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let diagnostics = String(
            decoding: stderr.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, diagnostics)
        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: stdout.fileHandleForReading.readDataToEndOfFile()
            ) as? [String: Any]
        )
        XCTAssertEqual(report["profile"] as? String, "standard")
        let warnings = try XCTUnwrap(report["classificationWarnings"] as? [String])
        XCTAssertTrue(warnings.contains { $0.contains("--profile library") })
    }

    func testStructuredCheckKeepsOperationalDiagnosticsOffStandardOutput() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-streams-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let source = sources.appendingPathComponent("App.swift")
        try "public struct App {}\n".write(to: source, atomically: true, encoding: .utf8)
        let configuration = root.appendingPathComponent(".swiftassist.yml")
        try """
        schema: 2
        profile: standard
        semanticMode: off
        """.write(to: configuration, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = try swiftAssistExecutable()
        process.arguments = [
            "check", source.path,
            "--scope", "production",
            "--source-role", "production",
            "--target-name", "App",
            "--config", configuration.path,
            "--semantic", "off",
            "--format", "json",
            "--fail-on-error", "false",
            "--verbose",
            "--clear-cache",
            "--cache-stats",
            "--no-violation-cache",
        ]
        process.currentDirectoryURL = root
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        let diagnostics = String(
            decoding: stderr.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, diagnostics)
        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(with: output) as? [String: Any]
        )
        XCTAssertEqual(report["format"] as? String, "strictswift-json")
        XCTAssertTrue(diagnostics.contains("Cache cleared"), diagnostics)
        XCTAssertTrue(diagnostics.contains("Cache Statistics"), diagnostics)
        XCTAssertTrue(diagnostics.contains("Semantic mode resolution"), diagnostics)
    }

    func testImpactAndContextCommandsDispatchToTheirNamedReportTypes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-inspect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/App"),
            withIntermediateDirectories: true
        )
        addTeardownBlock { await removeTemporaryItem(at: root) }
        try "public struct Item { public let id: Int }\n".write(
            to: root.appendingPathComponent("Sources/App/Item.swift"),
            atomically: true,
            encoding: .utf8
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".swiftassist"), withIntermediateDirectories: true
        )
        try "schema: 1\nformat: swiftassist-review-policy\n".write(
            to: root.appendingPathComponent(".swiftassist/review.yml"),
            atomically: true, encoding: .utf8
        )

        let impact = try inspect("impact", subject: "Item", workingDirectory: root)
        let context = try inspect("context", subject: "Item", workingDirectory: root)

        XCTAssertEqual(impact["format"] as? String, "agent-impact")
        XCTAssertEqual(context["format"] as? String, "agent-governed-context")
        XCTAssertNil(impact["excerpts"])
        XCTAssertNotNil((context["context"] as? [String: Any])?["excerpts"])
        XCTAssertEqual((context["reviewPolicy"] as? [String: Any])?["format"] as? String, "swiftassist-review-policy")
    }

    func testInspectHelpPublishesEveryRegisteredQueryFamily() throws {
        let process = Process()
        process.executableURL = try swiftAssistExecutable()
        process.arguments = ["inspect", "--help"]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let output = String(
            decoding: stdout.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        let diagnostics = String(
            decoding: stderr.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        XCTAssertEqual(process.terminationStatus, 0, diagnostics)
        for command in [
            "symbol", "references", "construction-sites", "conformers",
            "representations", "tests-for", "impact", "context", "provenance",
            "ownership", "retention", "memory", "copies", "allocation",
            "unsafe-boundaries",
        ] {
            XCTAssertTrue(output.contains("  \(command)"), "Missing inspect command: \(command)\n\(output)")
        }
    }

    func testInspectOverflowRejectsBeforeWritingAndHumanOutputPreservesCompleteArtifact() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-inspect-budget-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let references = (0..<80).map { "    _ = Item() // \($0)" }.joined(separator: "\n")
        try """
        public struct Item {}
        func exerciseItems() {
        \(references)
        }
        """.write(
            to: sources.appendingPathComponent("Item.swift"),
            atomically: true,
            encoding: .utf8
        )

        let structured = Process()
        structured.executableURL = try swiftAssistExecutable()
        structured.arguments = [
            "inspect", "references", "Item", "Sources",
            "--format", "json",
            "--budget-bytes", "256",
            "--max-items", "100",
        ]
        structured.currentDirectoryURL = root
        let structuredOutput = Pipe()
        let structuredError = Pipe()
        structured.standardOutput = structuredOutput
        structured.standardError = structuredError
        try structured.run()
        structured.waitUntilExit()

        XCTAssertEqual(structured.terminationStatus, 1)
        XCTAssertEqual(
            structuredOutput.fileHandleForReading.readDataToEndOfFile().count,
            0
        )
        let structuredDiagnostics = String(
            decoding: structuredError.fileHandleForReading.readDataToEndOfFile(),
            as: UTF8.self
        )
        XCTAssertTrue(
            structuredDiagnostics.contains("cannot contain the continuation reference"),
            structuredDiagnostics
        )
        XCTAssertFalse(structuredDiagnostics.contains("use at least 256 bytes"))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(".swiftassist").path
            ),
            "A rejected CLI report must not leave an artifact behind"
        )

        let process = Process()
        process.executableURL = try swiftAssistExecutable()
        process.arguments = [
            "inspect", "references", "Item", "Sources",
            "--format", "human",
            "--budget-bytes", "256",
            "--max-items", "100",
        ]
        process.currentDirectoryURL = root
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        let error = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, error)
        XCTAssertLessThanOrEqual(output.count, 256)

        let notice = String(decoding: output, as: UTF8.self)
        let prefix = "Output exceeded the byte budget. Complete JSON: "
        XCTAssertTrue(notice.hasPrefix(prefix), notice)
        let path = String(notice.dropFirst(prefix.count).dropLast())
        let complete = try readTestArtifact(from: root.appendingPathComponent(path))

        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(with: complete) as? [String: Any]
        )
        XCTAssertEqual(report["query"] as? String, "Item")
        XCTAssertEqual(report["kind"] as? String, "references")
        XCTAssertEqual((report["references"] as? [[String: Any]])?.count, 80)
    }

    func testInspectRejectsInvalidItemLimitsBeforeExecutingTheQuery() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-inspect-limit-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }
        try "final class Item {}\n".write(
            to: sources.appendingPathComponent("Item.swift"),
            atomically: true,
            encoding: .utf8
        )

        let commands = [
            ["inspect", "references", "Item", "Sources", "--max-items=-1", "--format", "json"],
            ["inspect", "ownership", "Item", "Sources", "--max-items", "0", "--format", "json"],
        ]
        for arguments in commands {
            let process = Process()
            process.executableURL = try swiftAssistExecutable()
            process.arguments = arguments
            process.currentDirectoryURL = root
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            process.waitUntilExit()

            XCTAssertEqual(process.terminationReason, .exit, "Command terminated by signal: \(arguments)")
            XCTAssertNotEqual(process.terminationStatus, 0)
            XCTAssertEqual(stdout.fileHandleForReading.readDataToEndOfFile().count, 0)
            let diagnostic = String(
                decoding: stderr.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            )
            XCTAssertTrue(
                diagnostic.contains("--max-items must be greater than zero."),
                diagnostic
            )
            XCTAssertFalse(diagnostic.contains("Report budget"), diagnostic)
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent(".swiftassist").path)
        )
    }

    func testRetentionInspectionReportsStaticCycleWithHonestAuthority() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-retention-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/App"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".swiftassist"),
            withIntermediateDirectories: true
        )
        addTeardownBlock { await removeTemporaryItem(at: root) }
        try """
        final class TaskOwner {
            var task: Task<Void, Never>?
            func start() {
                task = Task { self.finished() }
            }
            func finished() { task = nil }
        }
        """.write(
            to: root.appendingPathComponent("Sources/App/TaskOwner.swift"),
            atomically: true,
            encoding: .utf8
        )
        try """
        schema: 1
        format: swiftassist-memory-policy
        lifecycles:
          - owner: TaskOwner
            member: task
            kind: stored-task
        """.write(
            to: root.appendingPathComponent(".swiftassist/memory.yml"),
            atomically: true,
            encoding: .utf8
        )

        let report = try inspect("retention", subject: "TaskOwner", workingDirectory: root)

        XCTAssertEqual(report["format"] as? String, "swiftassist-ownership-memory-inspection")
        XCTAssertEqual(report["inspection"] as? String, "retention")
        let authority = try XCTUnwrap(report["authority"] as? [String: Any])
        XCTAssertEqual(authority["gateable"] as? Bool, false)
        XCTAssertEqual(authority["runtimeScenarioCoverage"] as? String, "unavailable")
        XCTAssertTrue(
            (authority["statement"] as? String)?.contains("not proof of a runtime root") == true
        )
        let paths = try XCTUnwrap(report["retentionPaths"] as? [[String: Any]])
        XCTAssertEqual(paths.count, 1)
        XCTAssertEqual(paths[0]["closesCycle"] as? Bool, true)
        XCTAssertEqual(paths[0]["beginsAtDeclaredRoot"] as? Bool, true)
        XCTAssertEqual((report["policy"] as? [String: Any])?["path"] as? String, ".swiftassist/memory.yml")
    }

    func testReviewRegistryIsAvailableThroughPrimaryAndCompatibilityExecutables() throws {
        for name in ["swiftassist", "strictswift"] {
            let process = Process()
            process.executableURL = try executable(named: name)
            process.arguments = ["review", "operators", "--format", "json"]
            let stdout = Pipe()
            process.standardOutput = stdout
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            let values = try XCTUnwrap(
                JSONSerialization.jsonObject(with: stdout.fileHandleForReading.readDataToEndOfFile()) as? [[String: Any]]
            )
            XCTAssertEqual(values.count, 6)
            XCTAssertTrue(values.allSatisfy { ($0["version"] as? Int) == 1 })
        }
    }

    func testReviewHumanJSONAndAgentFormatsHonorByteBudgetWithCompleteArtifact() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-cli-review-\(UUID().uuidString)")
        let before = root.appendingPathComponent("before")
        let candidate = root.appendingPathComponent("candidate")
        for directory in [before, candidate] {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent("Sources/App"),
                withIntermediateDirectories: true
            )
        }
        addTeardownBlock { await removeTemporaryItem(at: root) }
        try "struct Before {}\n".write(
            to: before.appendingPathComponent("Sources/App/Value.swift"),
            atomically: true, encoding: .utf8
        )
        try (0..<80).map { "public struct Value\($0) {}" }.joined(separator: "\n").write(
            to: candidate.appendingPathComponent("Sources/App/Value.swift"),
            atomically: true, encoding: .utf8
        )

        for format in ["human", "json", "agent"] {
            let process = Process()
            process.executableURL = try swiftAssistExecutable()
            process.arguments = [
                "review", "change", "--before", before.path,
                "--format", format, "--budget-bytes", "512",
            ]
            process.currentDirectoryURL = candidate
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            try process.run()
            process.waitUntilExit()
            let output = stdout.fileHandleForReading.readDataToEndOfFile()
            let error = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            XCTAssertEqual(process.terminationStatus, 0, error)
            XCTAssertLessThanOrEqual(output.count, 512)
            if format == "human", output.first != 123 {
                XCTAssertTrue(String(decoding: output, as: UTF8.self).contains("Change review:"))
                continue
            }
            let envelope = try XCTUnwrap(
                JSONSerialization.jsonObject(with: output) as? [String: Any]
            )
            XCTAssertEqual(envelope["format"] as? String, "swiftassist-artifact-reference")
            let artifact = try XCTUnwrap(envelope["artifact"] as? [String: Any])
            let path = try XCTUnwrap(artifact["path"] as? String)
            let bytes = try Data(contentsOf: candidate.appendingPathComponent(path))
            XCTAssertEqual(bytes.count, artifact["byteCount"] as? Int)
        }

        let agent = Process()
        agent.executableURL = try swiftAssistExecutable()
        agent.arguments = [
            "review", "change", "--before", before.path,
            "--format", "agent", "--budget-bytes", "20000",
        ]
        agent.currentDirectoryURL = candidate
        let agentOutput = Pipe()
        agent.standardOutput = agentOutput
        try agent.run()
        agent.waitUntilExit()
        XCTAssertEqual(agent.terminationStatus, 0)
        let packet = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: agentOutput.fileHandleForReading.readDataToEndOfFile()
            ) as? [String: Any]
        )
        XCTAssertEqual(packet["format"] as? String, "agent-change-review")
        XCTAssertNotNil(packet["artifact"])
        XCTAssertNil(packet["files"])
        XCTAssertNil(packet["outputs"])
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
            "--budget-bytes", "100000",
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
        try executable(named: "swiftassist")
    }

    private func executable(named name: String) throws -> URL {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent(name)
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return executable
    }
}
