import XCTest
@testable import SwiftAssistCore

final class SemanticRuntimeReliabilityTests: XCTestCase {
    private struct Fixture {
        let root: URL
        let buildPath: URL
        let file: URL
        let companionFile: URL
        let sourceFile: SourceFile
    }

    private actor QueryProbe {
        private(set) var count = 0
        private(set) var arguments: [String] = []
        private(set) var sourceText = ""
        private(set) var timeout: TimeInterval = 0

        func record(arguments: [String], sourceText: String, timeout: TimeInterval) {
            count += 1
            self.arguments = arguments
            self.sourceText = sourceText
            self.timeout = timeout
        }

        func recordSuccessfulAppQuery(
            arguments: [String],
            sourceText: String,
            timeout: TimeInterval
        ) -> CursorInfoResult {
            record(arguments: arguments, sourceText: sourceText, timeout: timeout)
            var result = CursorInfoResult()
            result.name = "App"
            result.usr = "s:3AppAAV"
            result.typeName = "App.App"
            result.kind = "source.lang.swift.decl.struct"
            result.moduleName = "App"
            return result
        }
    }

    func testBuildMetadataDrivesPreflightWithoutBuilding() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let probe = QueryProbe()
        let client = SourceKitClient(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildContext: SwiftPMBuildContext.load(projectRoot: fixture.root),
            totalBudget: nil
        ) { _, _, sourceText, arguments, timeout in
            await probe.recordSuccessfulAppQuery(
                arguments: arguments,
                sourceText: sourceText,
                timeout: timeout
            )
        }

        let hasBuildContext = await client.hasUsableBuildContext
        XCTAssertTrue(hasBuildContext)
        try await client.preflight()

        let arguments = await probe.arguments
        XCTAssertEqual(arguments.first, fixture.file.path)
        XCTAssertTrue(arguments.contains("-module-name"))
        XCTAssertTrue(arguments.contains("App"))
        XCTAssertTrue(arguments.contains("-target"))
        XCTAssertTrue(arguments.contains("-sdk"))
        XCTAssertTrue(arguments.contains(fixture.companionFile.path))
        XCTAssertFalse(arguments.contains("-v"))
        XCTAssertEqual(arguments.filter { $0 == fixture.file.path }.count, 1)
        let queriedSourceText = await probe.sourceText
        let queryCount = await probe.count
        let timeout = await probe.timeout
        XCTAssertEqual(queriedSourceText, fixture.sourceFile.source())
        XCTAssertEqual(queryCount, 1)
        XCTAssertEqual(timeout, 5.0)
    }

    func testExplicitExternalBuildPathDrivesPreflight() async throws {
        let externalBuildPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictSwift-ExternalBuild-\(UUID().uuidString)")
        let fixture = try makeFixture(buildPath: externalBuildPath)
        defer {
            try? FileManager.default.removeItem(at: fixture.root)
            try? FileManager.default.removeItem(at: externalBuildPath)
        }
        let probe = QueryProbe()
        let client = SourceKitClient(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildContext: SwiftPMBuildContext.load(
                projectRoot: fixture.root,
                buildPath: fixture.buildPath
            ),
            totalBudget: nil
        ) { _, _, sourceText, arguments, timeout in
            await probe.recordSuccessfulAppQuery(
                arguments: arguments,
                sourceText: sourceText,
                timeout: timeout
            )
        }

        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent(".build").path
            )
        )
        let hasBuildContext = await client.hasUsableBuildContext
        XCTAssertTrue(hasBuildContext)
        try await client.preflight()
        let queryCount = await probe.count
        XCTAssertEqual(queryCount, 1)
    }

    func testCapabilityDetectorRecognizesExplicitExternalBuildMetadata() throws {
        let externalBuildPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictSwift-ExternalBuild-\(UUID().uuidString)")
        let fixture = try makeFixture(buildPath: externalBuildPath)
        defer {
            try? FileManager.default.removeItem(at: fixture.root)
            try? FileManager.default.removeItem(at: externalBuildPath)
        }

        XCTAssertFalse(
            SemanticCapabilityDetector(projectRoot: fixture.root)
                .detect().buildArtifactsExist
        )
        XCTAssertTrue(
            SemanticCapabilityDetector(
                projectRoot: fixture.root,
                buildPath: fixture.buildPath
            ).detect().buildArtifactsExist
        )
    }

    func testEmptyCursorResultsAreNegativelyCached() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let probe = QueryProbe()
        let client = SourceKitClient(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildContext: SwiftPMBuildContext.load(projectRoot: fixture.root),
            totalBudget: nil
        ) { _, _, sourceText, arguments, timeout in
            await probe.record(
                arguments: arguments,
                sourceText: sourceText,
                timeout: timeout
            )
            return CursorInfoResult()
        }

        let location = try XCTUnwrap(fixture.sourceFile.semanticPreflightLocation())
        let first = try await client.cursorInfo(
            file: fixture.file.path,
            line: location.line,
            column: location.column
        )
        let second = try await client.cursorInfo(
            file: fixture.file.path,
            line: location.line,
            column: location.column
        )

        XCTAssertNil(first)
        XCTAssertNil(second)
        let queryCount = await probe.count
        XCTAssertEqual(queryCount, 1)
    }

    func testThreeFailuresOpenCircuitAndStopQueries() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let probe = QueryProbe()
        let client = SourceKitClient(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildContext: SwiftPMBuildContext.load(projectRoot: fixture.root),
            totalBudget: nil
        ) { _, _, sourceText, arguments, timeout in
            await probe.record(
                arguments: arguments,
                sourceText: sourceText,
                timeout: timeout
            )
            throw SourceKitClient.SourceKitError.queryFailed("injected")
        }
        let location = try XCTUnwrap(fixture.sourceFile.semanticPreflightLocation())

        for column in location.column..<(location.column + 4) {
            do {
                _ = try await client.cursorInfo(
                    file: fixture.file.path,
                    line: location.line,
                    column: column
                )
                XCTFail("Expected query failure")
            } catch {
                // Expected. The fourth call must be rejected before the double.
            }
        }

        let queryCount = await probe.count
        XCTAssertEqual(queryCount, 3)
        let health = await client.runtimeHealth
        XCTAssertEqual(health.consecutiveFailures, 3)
        XCTAssertNotNil(health.degradationReason)
    }

    func testTotalBudgetStartsAfterPreflightAndDisablesFurtherQueries() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let probe = QueryProbe()
        let client = SourceKitClient(
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            buildContext: SwiftPMBuildContext.load(projectRoot: fixture.root),
            totalBudget: 0.01
        ) { _, _, sourceText, arguments, timeout in
            await probe.record(
                arguments: arguments,
                sourceText: sourceText,
                timeout: timeout
            )
            try await Task.sleep(for: .milliseconds(30))
            var result = CursorInfoResult()
            result.name = "App"
            return result
        }
        let location = try XCTUnwrap(fixture.sourceFile.semanticPreflightLocation())

        try await client.preflight()
        try await Task.sleep(for: .milliseconds(20))
        do {
            _ = try await client.cursorInfo(
                file: fixture.file.path,
                line: location.line,
                column: location.column + 1
            )
            XCTFail("Expected the circuit to remain disabled")
        } catch {
            // Expected.
        }

        let queryCount = await probe.count
        let health = await client.runtimeHealth
        XCTAssertEqual(queryCount, 1)
        XCTAssertEqual(health.degradationReason, "Total semantic budget exhausted")
    }

    func testAnalyzerDegradesBeforeRulesWhenBuildContextIsMissing() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictSwift-NoBuildContext-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = sources.appendingPathComponent("App.swift")
        try "struct App {}\n".write(to: file, atomically: true, encoding: .utf8)

        let result = try await Analyzer(
            configuration: Configuration(semanticMode: .hybrid),
            projectRoot: root
        ).analyzeDetailed(paths: [sources.path])

        XCTAssertEqual(result.semanticStatus.requestedMode, .hybrid)
        XCTAssertEqual(result.semanticStatus.effectiveMode, .off)
        XCTAssertNotNil(result.semanticStatus.degradationReason)
        XCTAssertFalse(result.capabilities.contains(.semantic))
    }

    func testSemanticStrictFailsBeforeRuleExecutionWhenPreflightCannotRun() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictSwift-StrictNoContext-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "struct App {}\n".write(
            to: sources.appendingPathComponent("App.swift"),
            atomically: true,
            encoding: .utf8
        )

        do {
            _ = try await Analyzer(
                configuration: Configuration(
                    semanticMode: .hybrid,
                    semanticStrict: true
                ),
                projectRoot: root
            ).analyzeDetailed(paths: [sources.path])
            XCTFail("Expected strict semantic preflight failure")
        } catch is SemanticAnalysisError {
            // Expected.
        }
    }

    private func makeFixture(buildPath explicitBuildPath: URL? = nil) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictSwift-BuildContext-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/App")
        let buildPath = explicitBuildPath ?? root.appendingPathComponent(".build")
        let build = buildPath.appendingPathComponent("arm64-apple-macosx/debug")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        // strictswift:ignore test-isolation -- Callers supply only UUID-scoped temporary roots.
        try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
        let file = sources.appendingPathComponent("App.swift")
        let companionFile = sources.appendingPathComponent("Dependency.swift")
        try "struct App {}\n".write(to: file, atomically: true, encoding: .utf8)
        try "struct Dependency {}\n".write(
            to: companionFile,
            atomically: true,
            encoding: .utf8
        )

        let description: [String: Any] = [
            "swiftCommands": [
                "C.App": [
                    "moduleName": "App",
                    "importPath": build.appendingPathComponent("Modules").path,
                    "otherArguments": [
                        "-target", "arm64-apple-macosx15.0",
                        "-v",
                        "-incremental",
                        "-index-store-path", build.appendingPathComponent("index/store").path,
                        "-sdk", "/SDK",
                        "-parse-as-library"
                    ],
                    "sources": [file.path, companionFile.path]
                ]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: description, options: [.sortedKeys])
        try data.write(to: build.appendingPathComponent("description.json"), options: .atomic)
        return Fixture(
            root: root,
            buildPath: buildPath,
            file: file,
            companionFile: companionFile,
            sourceFile: try SourceFile(url: file, moduleName: "App")
        )
    }
}
