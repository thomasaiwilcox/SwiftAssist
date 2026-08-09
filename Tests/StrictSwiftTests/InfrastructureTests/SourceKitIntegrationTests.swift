import Foundation
import XCTest
@testable import SwiftAssistCore

/// Integration tests for SourceKit semantic analysis
/// These tests verify that SourceKit integration is working end-to-end
final class SourceKitIntegrationTests: XCTestCase {

    func testSourceKitTypeAdapterPreservesCursorMetadata() {
        let info = SourceKitClient.CursorInfo(
            name: "render(value:)",
            typeName: "App.Renderer",
            usr: "s:App.Renderer.render",
            kind: .method,
            isInternal: true,
            moduleName: "App",
            declaration: "func render(value: Int)"
        )

        let resolved = SourceKitTypeAdapter.resolvedType(
            from: info,
            fallbackIdentifier: "render"
        )

        XCTAssertEqual(resolved.fullyQualifiedName, "App.Renderer")
        XCTAssertEqual(resolved.simpleName, "Renderer")
        XCTAssertEqual(resolved.moduleName, "App")
        XCTAssertEqual(resolved.declarationUSR, "s:App.Renderer.render")
        XCTAssertEqual(resolved.declarationName, "render(value:)")
        XCTAssertEqual(resolved.declarationText, "func render(value: Int)")
        XCTAssertTrue(resolved.isInternal)
        XCTAssertEqual(resolved.kind.rawValue, "function")
        XCTAssertEqual(resolved.source.rawValue, "sourceKit")
    }

    func testSourceKitTypeAdapterMapsIndexReferenceKind() {
        let reference = SourceKitIndexReference(
            name: "render(value:)",
            usr: "s:App.Renderer.render",
            kind: "source.lang.swift.ref.function.method.instance",
            line: 8,
            column: 20
        )

        let resolved = SourceKitTypeAdapter.resolvedType(from: reference)

        XCTAssertEqual(resolved.fullyQualifiedName, "render")
        XCTAssertEqual(resolved.simpleName, "render")
        XCTAssertEqual(resolved.declarationUSR, "s:App.Renderer.render")
        XCTAssertEqual(resolved.declarationName, "render(value:)")
        XCTAssertFalse(resolved.isInternal)
        XCTAssertEqual(resolved.kind.rawValue, "function")
        XCTAssertEqual(resolved.source.rawValue, "sourceKit")
    }

    func testIndexedReferenceMatchingUsesNearestUnambiguousUSR() {
        let file = "/tmp/Indexed.swift"
        let references = [
            SourceKitIndexReference(
                name: "render(value:)",
                usr: "s:render-value",
                kind: "source.lang.swift.ref.function.method.instance",
                line: 8,
                column: 20
            ),
            SourceKitIndexReference(
                name: "render(other:)",
                usr: "s:render-other",
                kind: "source.lang.swift.ref.function.method.instance",
                line: 8,
                column: 40
            )
        ]
        let nearest = SemanticTypeResolver.ReferenceLocation(
            file: file,
            line: 8,
            column: 21,
            identifier: "render"
        )
        let ambiguous = SemanticTypeResolver.ReferenceLocation(
            file: file,
            line: 8,
            column: 30,
            identifier: "render"
        )

        let matches = SourceKitTypeAdapter.matchIndexedReferences(
            references,
            to: [nearest, ambiguous]
        )

        XCTAssertEqual(matches[nearest]?.usr, "s:render-value")
        XCTAssertNil(matches[ambiguous], "Equidistant overloads must fall back to cursor info")
    }

    // MARK: - Target Detection

    /// Test that target triple is correctly detected from the system
    func testTargetTripleDetection() async throws {
        #if !os(macOS)
        throw XCTSkip("SourceKit tests only run on macOS")
        #endif

        // Create a temp file to analyze
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SourceKitIntegration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let testFile = tempDir.appendingPathComponent("Test.swift")
        try "class TestClass {}".write(to: testFile, atomically: true, encoding: .utf8)

        // Detect capabilities
        let detector = SemanticCapabilityDetector(projectRoot: tempDir)
        let capabilities = detector.detect()

        // Check that SourceKit is available on macOS
        XCTAssertTrue(capabilities.sourceKitAvailable, "SourceKit should be available on macOS")

        // Create client - this will use the new target detection
        let client = try SourceKitClient.create(for: tempDir, capabilities: capabilities)
        XCTAssertNotNil(client, "SourceKitClient should be created successfully")
    }

    // MARK: - Verbose Logging

    /// Test that verbose mode enables debug logging
    func testVerboseLogging() {
        // Save original level
        let originalLevel = StrictSwiftLogger.minLevel
        defer { StrictSwiftLogger.minLevel = originalLevel }

        // Enable verbose
        StrictSwiftLogger.enableVerbose()
        XCTAssertEqual(StrictSwiftLogger.minLevel, .debug, "Verbose mode should set level to debug")

        // Test explicit level setting
        StrictSwiftLogger.setMinLevel(.warning)
        XCTAssertEqual(StrictSwiftLogger.minLevel, .warning, "Level should be settable")
    }

    // MARK: - Semantic Mode Resolution

    /// Test that semantic mode is correctly resolved and available in context
    func testSemanticModeInContext() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SemanticMode-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Create test file
        let testFile = tempDir.appendingPathComponent("Test.swift")
        try "class Foo {}".write(to: testFile, atomically: true, encoding: .utf8)

        // Create context
        let config = try Configuration.load(from: nil, profile: .critical)
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)

        // Initially no semantic config
        XCTAssertNil(context.semanticModeResolved)

        // Set up semantic resolver
        let resolvedConfig = SemanticModeResolver.ResolvedConfiguration(
            effectiveMode: .hybrid,
            isStrict: false,
            modeSource: .autoDetected,
            degradation: nil,
            checkedSources: []
        )

        let resolver = SemanticTypeResolver(
            mode: .hybrid,
            sourceKitClient: nil,
            projectRoot: tempDir
        )

        context.setSemanticResolver(resolver, config: resolvedConfig)

        // Now semantic config should be available
        XCTAssertNotNil(context.semanticModeResolved)
        XCTAssertEqual(context.semanticModeResolved?.effectiveMode, .hybrid)
        XCTAssertEqual(context.semanticModeResolved?.modeSource, .autoDetected)
    }

    // MARK: - Analysis Metadata

    /// Test that AnalysisMetadata correctly captures mode info
    func testAnalysisMetadata() {
        let resolvedConfig = SemanticModeResolver.ResolvedConfiguration(
            effectiveMode: .full,
            isStrict: true,
            modeSource: .cli,
            degradation: SemanticModeResolver.ResolvedConfiguration.Degradation(
                requestedMode: .full,
                actualMode: .hybrid,
                reason: "Build index not available"
            ),
            checkedSources: []
        )

        let metadata = AnalysisMetadata(from: resolvedConfig)

        XCTAssertEqual(metadata.semanticMode, .full)
        XCTAssertEqual(metadata.modeSource, "CLI")
        XCTAssertEqual(metadata.degradedFrom, .full)
        XCTAssertEqual(metadata.degradationReason, "Build index not available")
    }

    // MARK: - Reporter Mode Display

    /// Test that HumanReporter correctly formats mode header
    func testHumanReporterModeHeader() throws {
        let reporter = HumanReporter()

        // Test with metadata
        let metadata = AnalysisMetadata(
            semanticMode: .hybrid,
            modeSource: "Auto-detected"
        )

        let report = try reporter.generateReport([], metadata: metadata)

        XCTAssertTrue(report.contains("🔬"), "Hybrid mode should show microscope icon")
        XCTAssertTrue(report.contains("hybrid"), "Report should mention hybrid mode")
        XCTAssertTrue(report.contains("Auto-detected"), "Report should show mode source")
    }

    /// Test that JSONReporter includes mode in output
    func testJSONReporterModeOutput() throws {
        let reporter = JSONReporter(pretty: true)

        let metadata = AnalysisMetadata(
            semanticMode: .full,
            modeSource: "CLI",
            degradedFrom: .full,
            degradationReason: "Test reason"
        )

        let report = try reporter.generateReport([], metadata: metadata)

        XCTAssertTrue(report.contains("\"mode\" : \"full\""), "JSON should include mode")
        XCTAssertTrue(report.contains("\"source\" : \"CLI\""), "JSON should include source")
        XCTAssertTrue(report.contains("\"degradedFrom\""), "JSON should include degradation")
    }

    // MARK: - End-to-End SourceKit Query

    /// Test full SourceKit cursor info query with correct target
    func testSourceKitCursorInfoQuery() async throws {
        #if !os(macOS)
        throw XCTSkip("SourceKit tests only run on macOS")
        #endif

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CursorInfo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let testFile = tempDir.appendingPathComponent("Test.swift")
        let source = """
        class MyClass {
            var name: String = ""
        }
        """
        try source.write(to: testFile, atomically: true, encoding: .utf8)

        let context = try await sourceKitContext(for: testFile)

        // Query cursor info at "MyClass" (offset 6)
        let result = try await context.service.cursorInfo(
            at: 6,
            in: testFile.path,
            sourceText: source,
            compilerArgs: context.compilerArguments
        )

        // Verify we got meaningful results
        XCTAssertEqual(result.name, "MyClass", "Should get class name from SourceKit")
        XCTAssertEqual(result.kind, "source.lang.swift.decl.class", "Should identify as class declaration")
        XCTAssertNotNil(result.usr, "Should have a USR")
        XCTAssertNotNil(result.typeName, "Should resolve the declaration type")
    }

    func testSourceKitIndexSourceQuery() async throws {
        #if !os(macOS)
        throw XCTSkip("SourceKit tests only run on macOS")
        #endif

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IndexSource-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let testFile = tempDir.appendingPathComponent("Test.swift")
        let source = "struct Indexed { let value: Int }\nlet indexed = Indexed(value: 1)\n"
        try source.write(to: testFile, atomically: true, encoding: .utf8)

        let context = try await sourceKitContext(for: testFile)
        let references = try await context.service.indexSource(
            in: testFile.path,
            sourceText: source,
            compilerArgs: context.compilerArguments
        )

        XCTAssertTrue(references.contains {
            $0.name == "Indexed" &&
                $0.usr == "s:4Test7IndexedV" &&
                $0.kind == "source.lang.swift.ref.struct" &&
                $0.line == 2 &&
                $0.column == 15
        })
        XCTAssertTrue(references.contains {
            $0.name == "value" &&
                $0.kind == "source.lang.swift.ref.var.instance" &&
                $0.line == 2 &&
                $0.column == 23
        })
    }

    func testSourceKitRelatedIdentifiersQuery() async throws {
        #if !os(macOS)
        throw XCTSkip("SourceKit tests only run on macOS")
        #endif

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RelatedIdentifiers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let testFile = tempDir.appendingPathComponent("Test.swift")
        let source = "func sample() { let value = 1; print(value); _ = value }\n"
        try source.write(to: testFile, atomically: true, encoding: .utf8)

        let context = try await sourceKitContext(for: testFile)
        let useRange = try XCTUnwrap(source.range(of: "value);"))
        let useOffset = source.utf8.distance(
            from: source.utf8.startIndex,
            to: try XCTUnwrap(useRange.lowerBound.samePosition(in: source.utf8))
        )

        let identifiers = try await context.service.relatedIdentifiers(
            at: Int64(useOffset),
            in: testFile.path,
            sourceText: source,
            compilerArgs: context.compilerArguments
        )

        XCTAssertEqual(identifiers.name, "value")
        XCTAssertEqual(identifiers.offsets.count, 3)
        XCTAssertTrue(identifiers.offsets.contains(useOffset))
    }

    func testSourceKitReportsEffectiveMainActorIsolation() async throws {
        #if !os(macOS)
        throw XCTSkip("SourceKit tests only run on macOS")
        #endif

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ActorIsolationCursor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let testFile = tempDir.appendingPathComponent("Test.swift")
        let source = """
        import Foundation
        @MainActor func directActorFunction() { Thread.sleep(forTimeInterval: 1) }
        @MainActor struct ActorOwner {
            func inheritedActorMethod() { Thread.sleep(forTimeInterval: 1) }
            nonisolated func escapedMethod() { Thread.sleep(forTimeInterval: 1) }
        }
        protocol ActorRequirement { @MainActor func requirementMethod() }
        struct ActorConformer: ActorRequirement {
            func requirementMethod() { Thread.sleep(forTimeInterval: 1) }
        }
        func closureOwner() async {
            await MainActor.run { Thread.sleep(forTimeInterval: 1) }
        }
        func processOwner(_ process: Process) { process.waitUntilExit() }
        """
        try source.write(to: testFile, atomically: true, encoding: .utf8)

        let context = try await sourceKitContext(for: testFile, swiftVersion: "6")

        var declarationResults: [String: CursorInfoResult] = [:]
        for name in [
            "directActorFunction", "inheritedActorMethod", "escapedMethod",
            "requirementMethod", "closureOwner",
        ] {
            let range = try XCTUnwrap(source.range(of: name))
            let offset = source.utf8.distance(
                from: source.utf8.startIndex,
                to: try XCTUnwrap(range.lowerBound.samePosition(in: source.utf8))
            )
            let result = try await context.service.cursorInfo(
                at: Int64(offset),
                in: testFile.path,
                sourceText: source,
                compilerArgs: context.compilerArguments
            )
            declarationResults[name] = result
        }
        for name in ["directActorFunction", "inheritedActorMethod", "requirementMethod"] {
            let declaration = declarationResults[name]?.annotatedDecl ?? ""
            XCTAssertTrue(
                declaration.contains("usr=\"s:ScM\"") || declaration.contains("usr=\\\"s:ScM\\\""),
                "SourceKit must report effective MainActor isolation for \(name): " +
                    declaration
            )
        }
        XCTAssertTrue(declarationResults["escapedMethod"]?.annotatedDecl?.contains("nonisolated") == true)
        XCTAssertFalse(declarationResults["escapedMethod"]?.annotatedDecl?.contains("s:ScM") == true)
        XCTAssertFalse(declarationResults["closureOwner"]?.annotatedDecl?.contains("s:ScM") == true)

        var callResults: [String: CursorInfoResult] = [:]
        for callName in ["Thread.sleep", "waitUntilExit"] {
            let range = try XCTUnwrap(source.range(of: callName))
            let token = callName.split(separator: ".").last.map(String.init) ?? callName
            let tokenStart = source.index(range.upperBound, offsetBy: -token.count)
            let offset = source.utf8.distance(
                from: source.utf8.startIndex,
                to: try XCTUnwrap(tokenStart.samePosition(in: source.utf8))
            )
            let result = try await context.service.cursorInfo(
                at: Int64(offset),
                in: testFile.path,
                sourceText: source,
                compilerArgs: context.compilerArguments
            )
            callResults[callName] = result
        }
        XCTAssertEqual(callResults["Thread.sleep"]?.name, "sleep(forTimeInterval:)")
        XCTAssertEqual(callResults["Thread.sleep"]?.usr, "c:objc(cs)NSThread(cm)sleepForTimeInterval:")
        XCTAssertEqual(callResults["Thread.sleep"]?.moduleName, "Foundation.NSThread")
        XCTAssertEqual(callResults["waitUntilExit"]?.name, "waitUntilExit()")
        XCTAssertEqual(callResults["waitUntilExit"]?.usr, "c:objc(cs)NSTask")
        XCTAssertEqual(callResults["waitUntilExit"]?.moduleName, "Foundation.NSTask")
    }

    func testSourceKitReportsClosureIsolationContracts() async throws {
        #if !os(macOS)
        throw XCTSkip("SourceKit tests only run on macOS")
        #endif

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClosureIsolationCursor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let testFile = tempDir.appendingPathComponent("Test.swift")
        let source = """
        import Foundation
        func consume(_ body: () -> Void) { body() }
        func consumeSendable(_ body: @Sendable () -> Void) { body() }
        func consumeMain(_ body: @MainActor () -> Void) async { await body() }
        func probe() async {
            consume { FileManager.default.fileExists(atPath: "/tmp") }
            consumeSendable { Thread.sleep(forTimeInterval: 1) }
            await consumeMain { Thread.sleep(forTimeInterval: 1) }
            await MainActor.run { Thread.sleep(forTimeInterval: 1) }
            let explicit = { @MainActor in Thread.sleep(forTimeInterval: 1) }
            _ = explicit
        }
        """
        try source.write(to: testFile, atomically: true, encoding: .utf8)
        let context = try await sourceKitContext(for: testFile, swiftVersion: "6")

        func query(_ needle: String, tokenOffset: Int = 0) async throws -> CursorInfoResult {
            let range = try XCTUnwrap(source.range(of: needle))
            let index = source.index(range.lowerBound, offsetBy: tokenOffset)
            let offset = source.utf8.distance(
                from: source.utf8.startIndex,
                to: try XCTUnwrap(index.samePosition(in: source.utf8))
            )
            return try await context.service.cursorInfo(
                at: Int64(offset),
                in: testFile.path,
                sourceText: source,
                compilerArgs: context.compilerArguments
            )
        }

        let ordinary = try await query("consume {")
        let sendable = try await query("consumeSendable {")
        let main = try await query("consumeMain {")
        let run = try await query("MainActor.run", tokenOffset: "MainActor.".count)
        let explicit = try await query("{ @MainActor", tokenOffset: "{ @".count)

        XCTAssertEqual(ordinary.typeName, "(() -> ()) -> ()")
        XCTAssertFalse(ordinary.annotatedDecl?.contains("s:ScM") == true)
        XCTAssertTrue(sendable.typeName?.contains("@Sendable () -> ()") == true)
        XCTAssertFalse(sendable.annotatedDecl?.contains("s:ScM") == true)
        XCTAssertTrue(main.typeName?.contains("@MainActor") == true)
        XCTAssertTrue(main.annotatedDecl?.contains("s:ScM") == true)
        XCTAssertTrue(run.typeName?.contains("@MainActor @Sendable") == true)
        XCTAssertTrue(run.annotatedDecl?.contains("s:ScM") == true)
        XCTAssertEqual(explicit.usr, "s:ScM")
        XCTAssertTrue(explicit.annotatedDecl?.contains("@globalActor") == true)
    }

    private func sourceKitContext(
        for testFile: URL,
        swiftVersion: String? = nil
    ) async throws -> (service: SourceKitDService, compilerArguments: [String]) {
        let service = SourceKitDService()
        try await service.initialize()
        let sdkPath = try shellOutput("/usr/bin/xcrun", arguments: ["--show-sdk-path"])
        let targetInfo = try shellOutput(
            "/usr/bin/xcrun",
            arguments: ["swift", "-print-target-info"]
        )
        let targetDocument = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(targetInfo.utf8)) as? [String: Any]
        )
        let target = try XCTUnwrap(targetDocument["target"] as? [String: Any])
        let targetTriple = try XCTUnwrap(target["triple"] as? String)
        var compilerArguments = [
            testFile.path, "-sdk", sdkPath, "-target", targetTriple,
        ]
        if let swiftVersion {
            compilerArguments.append(contentsOf: ["-swift-version", swiftVersion])
        }
        return (service, compilerArguments)
    }

    private func shellOutput(_ executable: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            let error = String(data: errorData, encoding: .utf8) ?? "No standard error output"
            throw NSError(
                domain: "SourceKitIntegrationTests.shellOutput",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "\(executable) failed: \(error)"]
            )
        }
        let output = try XCTUnwrap(String(data: outputData, encoding: .utf8))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else {
            throw NSError(
                domain: "SourceKitIntegrationTests.shellOutput",
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: "\(executable) produced no output"]
            )
        }
        return output
    }
}
