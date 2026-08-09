@testable import SwiftAssistCore
import XCTest

final class CompilerResolvedCallExporterTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/tmp/ResolvedCallExporter")
    private let buildHash = String(repeating: "a", count: 64)

    func testBuildsHashBoundMainActorBlockingArtifactFromExactSourceKitFacts() throws {
        let source = makeSource(
            """
            import Foundation
            @MainActor func render() { Thread.sleep(forTimeInterval: 1) }
            """
        )
        let candidates = try CompilerResolvedCallExporter.collectCandidates([source], projectRoot: root)
        let candidate = try XCTUnwrap(candidates.first)
        let artifact = try CompilerResolvedCallExporter.buildArtifact(
            projectRoot: root,
            sourceFiles: [source],
            candidates: candidates,
            resolutions: [
                candidate.callLocation: threadSleepInfo(),
                candidate.contextLocation: mainActorDeclarationInfo(),
            ],
            swiftVersion: "Swift version 6.3",
            buildMetadataSHA256: buildHash
        )

        XCTAssertEqual(artifact.schema, 3)
        XCTAssertEqual(
            artifact.coveredRuleIds,
            ["critical-section-await", "main-actor-blocking"]
        )
        XCTAssertEqual(artifact.provenance?.engine, CompilerResolvedCallExportProvenance.sourceKitEngine)
        XCTAssertEqual(artifact.provenance?.buildMetadataSHA256, buildHash)
        XCTAssertEqual(artifact.sources, [
            CompilerEvidenceSource(path: "Sources/App.swift", sha256: source.contentSHA256),
        ])
        XCTAssertEqual(artifact.calls.count, 1)
        XCTAssertEqual(artifact.calls.first?.ruleId, "main-actor-blocking")
        XCTAssertEqual(artifact.calls.first?.supportingContext["knownBlockingAPI"], "true")
        XCTAssertEqual(artifact.calls.first?.supportingContext["isMainActorIsolated"], "true")
    }

    func testResolvedProjectShadowDoesNotBecomeCompilerEvidence() throws {
        let source = makeSource(
            "@MainActor func render() { Thread.sleep(forTimeInterval: 1) }"
        )
        let candidates = try CompilerResolvedCallExporter.collectCandidates([source], projectRoot: root)
        let candidate = try XCTUnwrap(candidates.first)
        let customCall = SourceKitClient.CursorInfo(
            name: "sleep(forTimeInterval:)",
            usr: "s:3App6ThreadV5sleep15forTimeIntervalySd_tFZ",
            isInternal: true,
            moduleName: "App",
            declaration: "static func sleep(forTimeInterval: Double)"
        )
        let artifact = try CompilerResolvedCallExporter.buildArtifact(
            projectRoot: root,
            sourceFiles: [source],
            candidates: candidates,
            resolutions: [
                candidate.callLocation: customCall,
                candidate.contextLocation: mainActorDeclarationInfo(),
            ],
            swiftVersion: "Swift version 6.3",
            buildMetadataSHA256: buildHash
        )

        XCTAssertTrue(artifact.calls.isEmpty)
    }

    func testMissingSourceKitResolutionRefusesCompleteness() throws {
        let source = makeSource(
            "@MainActor func render() { Thread.sleep(forTimeInterval: 1) }"
        )
        let candidates = try CompilerResolvedCallExporter.collectCandidates([source], projectRoot: root)

        XCTAssertThrowsError(
            try CompilerResolvedCallExporter.buildArtifact(
                projectRoot: root,
                sourceFiles: [source],
                candidates: candidates,
                resolutions: [:],
                swiftVersion: "Swift version 6.3",
                buildMetadataSHA256: buildHash
            )
        ) { error in
            guard case CompilerResolvedCallExportError.incomplete = error else {
                return XCTFail("Expected incomplete export, got \(error)")
            }
        }
    }

    func testMainActorClosureParameterProducesBlockingEvidence() throws {
        let source = makeSource(
            """
            func render() async {
                await MainActor.run { Thread.sleep(forTimeInterval: 1) }
            }
            """
        )
        let candidates = try CompilerResolvedCallExporter.collectCandidates([source], projectRoot: root)
        let candidate = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate.isolationContexts.count, 2)
        let closureContext = candidate.isolationContexts[1].location

        let artifact = try CompilerResolvedCallExporter.buildArtifact(
            projectRoot: root,
            sourceFiles: [source],
            candidates: candidates,
            resolutions: [
                candidate.callLocation: threadSleepInfo(),
                candidate.contextLocation: nonisolatedDeclarationInfo(),
                closureContext: mainActorRunInfo(),
            ],
            swiftVersion: "Swift version 6.3",
            buildMetadataSHA256: buildHash
        )

        XCTAssertEqual(artifact.calls.count, 1)
        XCTAssertEqual(artifact.calls.first?.supportingContext["isolationDeclarationUSR"], "s:ScM")
    }

    func testSendableClosureParameterClearsInheritedMainActorIsolation() throws {
        let source = makeSource(
            """
            @MainActor func render() {
                consumeSendable { Thread.sleep(forTimeInterval: 1) }
            }
            """
        )
        let candidates = try CompilerResolvedCallExporter.collectCandidates([source], projectRoot: root)
        let candidate = try XCTUnwrap(candidates.first)

        let artifact = try CompilerResolvedCallExporter.buildArtifact(
            projectRoot: root,
            sourceFiles: [source],
            candidates: candidates,
            resolutions: [
                candidate.callLocation: threadSleepInfo(),
                candidate.contextLocation: mainActorDeclarationInfo(),
                candidate.isolationContexts[1].location: sendableConsumerInfo(),
            ],
            swiftVersion: "Swift version 6.3",
            buildMetadataSHA256: buildHash
        )

        XCTAssertTrue(artifact.calls.isEmpty)
    }

    func testCompilerAdaptedXCTestTeardownClosureRetainsMainActorIsolation() throws {
        let source = makeSource(
            "func render() { addTeardownBlock { FileManager.default.removeItem(atPath: \"/tmp/probe\") } }"
        )
        let candidates = try CompilerResolvedCallExporter.collectCandidates([source], projectRoot: root)
        let candidate = try XCTUnwrap(candidates.first)
        let teardown = SourceKitClient.CursorInfo(
            name: "addTeardownBlock(_:)",
            typeName: "(XCTestCase) -> (@escaping @MainActor @Sendable () throws -> ()) -> ()",
            usr: "s:So10XCTestCaseC0A0E16addTeardownBlockyyyyYaYbKcF",
            isInternal: false,
            moduleName: "XCTest",
            declaration: "addTeardownBlock(_: @escaping @Sendable () async throws -> Void)"
        )

        let artifact = try CompilerResolvedCallExporter.buildArtifact(
            projectRoot: root,
            sourceFiles: [source],
            candidates: candidates,
            resolutions: [
                candidate.callLocation: fileManagerRemoveInfo(),
                candidate.contextLocation: nonisolatedDeclarationInfo(),
                candidate.isolationContexts[1].location: teardown,
            ],
            swiftVersion: "Swift version 6.3",
            buildMetadataSHA256: buildHash
        )

        XCTAssertEqual(artifact.calls.count, 1)
        XCTAssertEqual(artifact.calls.first?.supportingContext["isolationDeclarationUSR"], "s:ScM")
    }

    func testAmbiguousMultipleClosureParametersRefuseCompleteness() throws {
        let source = makeSource(
            "func render() { choose { Thread.sleep(forTimeInterval: 1) } alternate: {} }"
        )
        let candidates = try CompilerResolvedCallExporter.collectCandidates([source], projectRoot: root)
        let candidate = try XCTUnwrap(candidates.first)
        let ambiguousOwner = SourceKitClient.CursorInfo(
            name: "choose(_:alternate:)",
            typeName: "(() -> Void, @MainActor () -> Void) -> Void",
            usr: "s:3App6choose_9alternateyyyyXE_yyYcXEtF",
            isInternal: true,
            moduleName: "App",
            declaration: "func choose(_ body: () -> Void, alternate: @<Type usr=\"s:ScM\">MainActor</Type> () -> Void)"
        )

        XCTAssertThrowsError(try CompilerResolvedCallExporter.buildArtifact(
            projectRoot: root,
            sourceFiles: [source],
            candidates: candidates,
            resolutions: [
                candidate.callLocation: threadSleepInfo(),
                candidate.contextLocation: nonisolatedDeclarationInfo(),
                candidate.isolationContexts[1].location: ambiguousOwner,
            ],
            swiftVersion: "Swift version 6.3",
            buildMetadataSHA256: buildHash
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("exactly one unambiguous closure parameter"))
        }
    }

    func testBuildsCriticalSectionAwaitFromResolvedLockAndInstance() throws {
        let source = makeSource(
            """
            import Foundation
            final class Worker {
                private let lock = NSLock()
                func run() async {
                    lock.lock()
                    defer { lock.unlock() }
                    await refresh()
                }
                func refresh() async {}
            }
            """
        )
        let model = try CriticalSectionAwaitExporter.collect([source], projectRoot: root)
        XCTAssertEqual(model.lockCandidates.count, 2)
        XCTAssertEqual(model.awaitCandidates.count, 1)

        var resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo] = [:]
        for candidate in model.lockCandidates {
            resolutions[candidate.apiLocation] = candidate.spelling == "lock"
                ? foundationLockInfo(action: "lock")
                : foundationLockInfo(action: "unlock")
            try resolutions[XCTUnwrap(candidate.instanceLocation)] = lockInstanceInfo()
        }
        let awaited = try XCTUnwrap(model.awaitCandidates.first?.declarationLocation)
        resolutions[awaited] = refreshInfo()

        let calls = try model.resolvedCalls(resolutions: resolutions)

        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.ruleId, "critical-section-await")
        XCTAssertEqual(calls.first?.declarationUSR, "s:3App6WorkerC7refreshyyYaF")
        XCTAssertEqual(calls.first?.supportingContext["knownCriticalSectionAPI"], "true")
        XCTAssertEqual(calls.first?.supportingContext["lockInstanceUSR"], "s:3App6WorkerC4lock33_instance")
    }

    func testCustomLockNameDoesNotBecomeCriticalSectionEvidence() throws {
        let source = makeSource(
            """
            func run() async {
                custom.lock()
                await refresh()
            }
            """
        )
        let model = try CriticalSectionAwaitExporter.collect([source], projectRoot: root)
        let candidate = try XCTUnwrap(model.lockCandidates.first)
        let custom = SourceKitClient.CursorInfo(
            name: "lock()",
            usr: "s:3App10CustomLockC4lockyyF",
            isInternal: true,
            moduleName: "App",
            declaration: "func lock()"
        )

        XCTAssertTrue(try model.secondaryQueryLocations(
            primaryResolutions: [candidate.apiLocation: custom],
            activeReferenceLocations: []
        ).isEmpty)
        XCTAssertTrue(try model.resolvedCalls(
            resolutions: [candidate.apiLocation: custom]
        ).isEmpty)
    }

    func testNestedCriticalSectionControlFlowRefusesCompleteness() throws {
        let source = makeSource(
            """
            import Foundation
            func run(ready: Bool) async {
                lock.lock()
                defer { lock.unlock() }
                if ready {
                    await refresh()
                }
            }
            """
        )
        let model = try CriticalSectionAwaitExporter.collect([source], projectRoot: root)
        var resolutions: [SourceKitClient.Location: SourceKitClient.CursorInfo] = [:]
        for candidate in model.lockCandidates {
            resolutions[candidate.apiLocation] = candidate.spelling == "lock"
                ? foundationLockInfo(action: "lock")
                : foundationLockInfo(action: "unlock")
            try resolutions[XCTUnwrap(candidate.instanceLocation)] = lockInstanceInfo()
        }
        let awaited = try XCTUnwrap(model.awaitCandidates.first?.declarationLocation)
        resolutions[awaited] = refreshInfo()

        XCTAssertThrowsError(try model.resolvedCalls(resolutions: resolutions)) { error in
            XCTAssertTrue(error.localizedDescription.contains("provably linear code block"))
        }
    }

    func testConditionalCompilationMarksInactiveLockCandidates() throws {
        let source = makeSource(
            """
            #if canImport(os)
            os_unfair_lock_lock(&lock)
            #else
            lock.lock()
            #endif
            """
        )

        let model = try CriticalSectionAwaitExporter.collect([source], projectRoot: root)

        XCTAssertEqual(model.lockCandidates.count, 2)
        XCTAssertTrue(model.lockCandidates.allSatisfy(\.conditionallyCompiled))
        let active = try XCTUnwrap(model.lockCandidates.first {
            $0.spelling == "os_unfair_lock_lock"
        })
        XCTAssertEqual(
            model.primaryQueryLocations(activeReferenceLocations: [active.apiLocation]),
            [active.apiLocation]
        )
    }

    func testSourceKitIndexSelectsOnlyActiveConditionalLockAPI() async throws {
        #if os(macOS)
            let temporaryRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("ConditionalLockIndex-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let sourceURL = temporaryRoot.appendingPathComponent("Probe.swift")
            let source = """
            import Foundation
            import os
            private var unfair = os_unfair_lock()
            private let fallback = NSLock()
            #if os(macOS)
            func selected() { os_unfair_lock_lock(&unfair) }
            #else
            func rejected() { fallback.lock() }
            #endif
            """
            try source.write(to: sourceURL, atomically: true, encoding: .utf8)
            let client = SourceKitClient(
                projectRoot: temporaryRoot,
                compilerArguments: ["-module-name", "ConditionalLockIndex"]
            )

            let references = try await client.indexedReferences(in: sourceURL.path)
            let sourceFile = try SourceFile(url: sourceURL, moduleName: "ConditionalLockIndex")
            let model = try CriticalSectionAwaitExporter.collect(
                [sourceFile],
                projectRoot: temporaryRoot
            )
            let activeLocations = Set(references.map {
                SourceKitClient.Location(file: sourceURL.path, line: $0.line, column: $0.column)
            })
            let primaryLocations = model.primaryQueryLocations(
                activeReferenceLocations: activeLocations
            )
            let resolutions = try await client.batchCursorInfo(locations: primaryLocations)

            let names = references.map(\.name).sorted()
            XCTAssertTrue(
                references.contains { $0.name.contains("os_unfair_lock_lock") },
                "Indexed references: \(names)"
            )
            XCTAssertFalse(
                references.contains { $0.name == "lock()" },
                "Indexed references: \(names)"
            )
            XCTAssertEqual(try model.knownLockCandidateCount(
                resolutions: resolutions,
                activeReferenceLocations: activeLocations
            ), 1)
        #endif
    }

    func testSourceKitResolvesFoundationLockFamily() async throws {
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoundationLockCursor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }
        let sourceURL = temporaryRoot.appendingPathComponent("Probe.swift")
        let source = """
        import Foundation
        private let lock = NSLock()
        func selected() {
            lock.lock()
            lock.unlock()
        }
        """
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        let sourceFile = try SourceFile(url: sourceURL, moduleName: "FoundationLockCursor")
        let model = try CriticalSectionAwaitExporter.collect(
            [sourceFile],
            projectRoot: temporaryRoot
        )
        let client = SourceKitClient(
            projectRoot: temporaryRoot,
            compilerArguments: ["-module-name", "FoundationLockCursor"]
        )
        let locations = model.primaryQueryLocations(activeReferenceLocations: [])
        let resolutions = try await client.batchCursorInfo(locations: locations)

        XCTAssertEqual(try model.knownLockCandidateCount(resolutions: resolutions), 2)
    }

    func testSourceKitProducesCriticalSectionAwaitFactEndToEnd() async throws {
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CriticalAwaitCursor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }
        let sourceURL = temporaryRoot.appendingPathComponent("Probe.swift")
        let source = """
        import Foundation
        private let lock = NSLock()
        func refresh() async {}
        func selected() async {
            lock.lock()
            defer { lock.unlock() }
            await refresh()
        }
        """
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        let sourceFile = try SourceFile(url: sourceURL, moduleName: "CriticalAwaitCursor")
        let model = try CriticalSectionAwaitExporter.collect(
            [sourceFile],
            projectRoot: temporaryRoot
        )
        let client = SourceKitClient(
            projectRoot: temporaryRoot,
            compilerArguments: ["-module-name", "CriticalAwaitCursor"]
        )
        var resolutions = try await client.batchCursorInfo(
            locations: model.primaryQueryLocations(activeReferenceLocations: [])
        )
        let secondary = try model.secondaryQueryLocations(
            primaryResolutions: resolutions,
            activeReferenceLocations: []
        )
        let secondaryResolutions = try await client.batchCursorInfo(locations: secondary)
        resolutions.merge(secondaryResolutions) { _, newest in newest }

        let calls = try model.resolvedCalls(resolutions: resolutions)

        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.ruleId, "critical-section-await")
        XCTAssertEqual(calls.first?.supportingContext["knownCriticalSectionAPI"], "true")
        XCTAssertNotNil(calls.first?.supportingContext["lockInstanceUSR"])
    }

    private func makeSource(_ text: String) -> SourceFile {
        SourceFile(url: root.appendingPathComponent("Sources/App.swift"), source: text)
    }

    private func threadSleepInfo() -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "sleep(forTimeInterval:)",
            usr: "c:objc(cs)NSThread(cm)sleepForTimeInterval:",
            isInternal: false,
            moduleName: "Foundation.NSThread",
            declaration: "static func sleep(forTimeInterval ti: TimeInterval)"
        )
    }

    private func mainActorDeclarationInfo() -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "render()",
            usr: "s:3App6renderyyF",
            isInternal: true,
            moduleName: "App",
            declaration: "@<Type usr=\"s:ScM\">MainActor</Type> func render()"
        )
    }

    private func nonisolatedDeclarationInfo() -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "render()",
            usr: "s:3App6renderyyF",
            isInternal: true,
            moduleName: "App",
            declaration: "func render()"
        )
    }

    private func mainActorRunInfo() -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "run(resultType:body:)",
            typeName: "<T where T : Sendable> (MainActor.Type) -> (T.Type, @MainActor @Sendable () throws -> T) async throws -> T",
            usr: "s:ScM3run10resultType4bodyxxm_xyYbKScMYcXEtYaKlFZ",
            isInternal: false,
            moduleName: "_Concurrency",
            declaration: "run<T>(resultType: T.Type = T.self, body: @<Type usr=\"s:ScM\">MainActor</Type> @Sendable () throws -> T) async rethrows -> T"
        )
    }

    private func sendableConsumerInfo() -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "consumeSendable(_:)",
            typeName: "(@Sendable () -> Void) -> Void",
            usr: "s:3App15consumeSendableyyyyYbXEF",
            isInternal: true,
            moduleName: "App",
            declaration: "func consumeSendable(_ body: @Sendable () -> Void)"
        )
    }

    private func fileManagerRemoveInfo() -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "removeItem(atPath:)",
            usr: "c:objc(cs)NSFileManager(im)removeItemAtPath:error:",
            isInternal: false,
            moduleName: "Foundation.NSFileManager",
            declaration: "func removeItem(atPath path: String) throws"
        )
    }

    private func foundationLockInfo(action: String) -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "\(action)()",
            usr: "c:objc(cs)NSLock(im)\(action)",
            isInternal: false,
            moduleName: "Foundation.NSLock",
            declaration: "func \(action)()"
        )
    }

    private func lockInstanceInfo() -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "lock",
            usr: "s:3App6WorkerC4lock33_instance",
            isInternal: true,
            moduleName: "App",
            declaration: "let lock: NSLock"
        )
    }

    private func refreshInfo() -> SourceKitClient.CursorInfo {
        SourceKitClient.CursorInfo(
            name: "refresh()",
            usr: "s:3App6WorkerC7refreshyyYaF",
            isInternal: true,
            moduleName: "App",
            declaration: "func refresh() async"
        )
    }
}
