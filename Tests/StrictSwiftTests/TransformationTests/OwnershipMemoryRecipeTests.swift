import Foundation
@testable import SwiftAssistCore
import XCTest

final class OwnershipMemoryRecipeTests: XCTestCase {
    func testInitialMemoryRecipesAreGovernedAndNeverAutomaticByDefault() {
        let identifiers = [
            "enable-strict-memory-safety@1",
            "reserve-collection-capacity@1",
            "clear-transient-storage-at-lifecycle@1",
            "bound-cache-storage@1",
            "establish-task-ownership@2",
        ]
        for identifier in identifiers {
            let descriptor = TransformationRegistry.builtIn.descriptor(for: identifier)
            XCTAssertNotNil(descriptor, identifier)
            XCTAssertNotEqual(descriptor?.defaultAssessment, .automatic, identifier)
            XCTAssertNotNil(descriptor?.verificationContract.recipeVerifier, identifier)
        }

        let readOnlyMilestones = [
            "adopt-ownership-parameter-contract@1",
            "adopt-noncopyable-resource@1",
            "replace-pointer-count-with-span@1",
            "replace-fixed-buffer-with-inline-array@1",
            "introduce-copy-on-write-storage@1",
            "reuse-working-buffer@1",
            "eliminate-intermediate-collections@1",
            "isolate-unsafe-memory-boundary@1",
        ]
        for identifier in readOnlyMilestones {
            let descriptor = TransformationRegistry.builtIn.descriptor(for: identifier)
            XCTAssertEqual(descriptor?.defaultAssessment, .decisionsRequired, identifier)
            XCTAssertEqual(descriptor?.architectureBudgets.maximumGeneratedBytes, 0, identifier)
            XCTAssertNil(descriptor?.verificationContract.recipeVerifier, identifier)
        }
    }

    func testReserveCapacityPlanUsesOnlyValidatedBoundAndExactAnchor() async throws {
        let fixture = try Fixture(source: """
        func build(_ values: [Int]) -> [Int] {
            var result: [Int] = []
            for value in values { result.append(value) }
            return result
        }
        """)
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let intent = makeIntent(
            id: "reserve-result",
            recipe: "reserve-collection-capacity@1",
            values: [
                "site": .object([
                    "path": .string("Sources/App/Fixture.swift"),
                    "anchor": .string("var result: [Int] = []"),
                    "indentation": .string("        "),
                ]),
                "collection": .object([
                    "name": .string("result"),
                    "bound": .string("values.count"),
                ]),
                "evidence": .array([]),
                "ownership": .string("in-place"),
            ]
        )

        let draft = try BoundedOwnershipMemoryRecipe.reserveCapacity.plan(
            intent: intent,
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )

        XCTAssertEqual(draft.assessment, .review)
        XCTAssertEqual(draft.operations.count, 1)
        XCTAssertTrue(try XCTUnwrap(draft.operations.first?.newContent).contains(
            "result.reserveCapacity(values.count)"
        ))
        XCTAssertTrue(draft.warnings.contains { $0.contains("not established") })
    }

    func testReserveCapacityRejectsStatementInjectionInBound() async throws {
        let fixture = try Fixture(source: "func build() { var result: [Int] = [] }\n")
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let intent = makeIntent(
            id: "unsafe-bound",
            recipe: "reserve-collection-capacity@1",
            values: [
                "site": .object([
                    "path": .string("Sources/App/Fixture.swift"),
                    "anchor": .string("var result: [Int] = []"),
                ]),
                "collection": .object([
                    "name": .string("result"),
                    "bound": .string("1); fatalError("),
                ]),
                "ownership": .string("in-place"),
            ]
        )

        XCTAssertThrowsError(try BoundedOwnershipMemoryRecipe.reserveCapacity.plan(
            intent: intent,
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        ))
    }

    func testStrictMemorySafetyPlansExactNonSwiftProjectFileEdit() async throws {
        let fixture = try Fixture(source: "struct Fixture {}\n")
        defer { fixture.remove() }
        let projectURL = fixture.root.appendingPathComponent("App.xcodeproj/project.pbxproj")
        try FileManager.default.createDirectory(
            at: projectURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "SWIFT_VERSION = 6.0;\n".write(to: projectURL, atomically: true, encoding: .utf8)
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let intent = makeIntent(
            id: "strict-memory",
            recipe: "enable-strict-memory-safety@1",
            values: [
                "target": .object(["name": .string("App")]),
                "site": .object([
                    "path": .string("App.xcodeproj/project.pbxproj"),
                    "anchor": .string("SWIFT_VERSION = 6.0;"),
                    "indentation": .string("                "),
                ]),
                "ownership": .string("in-place"),
            ]
        )

        let draft = try BoundedOwnershipMemoryRecipe.strictMemorySafety.plan(
            intent: intent,
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )

        XCTAssertEqual(draft.operations.count, 1)
        XCTAssertEqual(draft.operations.first?.path, "App.xcodeproj/project.pbxproj")
        XCTAssertEqual(draft.operations.first?.expectedSHA256, SHA256Digest.hexDigest("SWIFT_VERSION = 6.0;\n"))
        XCTAssertTrue(try XCTUnwrap(draft.operations.first?.newContent).contains(
            "SWIFT_STRICT_MEMORY_SAFETY = YES;"
        ))
    }

    func testClearTransientStorageValidatesAndRendersDeclaredLifecyclePolicy() async throws {
        let fixture = try Fixture(source: """
        final class Importer {
            var importBuffer: [Int] = []
            func importFinished() {}
        }
        """)
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)
        func intent(action: String, capacity: String) -> TransformationIntent {
            makeIntent(
                id: "clear-import-buffer",
                recipe: "clear-transient-storage-at-lifecycle@1",
                values: [
                    "site": .object([
                        "path": .string("Sources/App/Fixture.swift"),
                        "anchor": .string("func importFinished() {"),
                        "indentation": .string("        "),
                    ]),
                    "storage": .object([
                        "property": .string("importBuffer"),
                        "action": .string(action),
                        "capacity": .string(capacity),
                    ]),
                    "lifecycle": .object(["event": .string("importFinished")]),
                    "ownership": .string("in-place"),
                ]
            )
        }

        let draft = try BoundedOwnershipMemoryRecipe.clearTransientStorage.plan(
            intent: intent(action: "remove-all", capacity: "retain"),
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )
        XCTAssertTrue(try XCTUnwrap(draft.operations.first?.newContent).contains(
            "importBuffer.removeAll(keepingCapacity: true)"
        ))

        assertInvalidIntent("storage.action must be 'nil' or 'remove-all'") {
            try BoundedOwnershipMemoryRecipe.clearTransientStorage.plan(
                intent: intent(action: "discard", capacity: "release"),
                snapshot: snapshot,
                configuration: .default,
                policy: TransformationPolicy()
            )
        }
        assertInvalidIntent("storage.capacity must be 'release' or 'retain'") {
            try BoundedOwnershipMemoryRecipe.clearTransientStorage.plan(
                intent: intent(action: "remove-all", capacity: "reuse"),
                snapshot: snapshot,
                configuration: .default,
                policy: TransformationPolicy()
            )
        }
    }

    func testBoundCacheStorageRequiresCompletePolicyAndRendersDeclaredLimits() async throws {
        let fixture = try Fixture(source: """
        final class SearchStore {
            let searchCache = NSCache<NSString, NSData>()
            init() {}
        }
        """)
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)
        func intent(includePolicy: Bool) -> TransformationIntent {
            var cache: [String: IntentValue] = [
                "property": .string("searchCache"),
                "maximumCount": .integer(100),
                "maximumCostBytes": .integer(4096),
            ]
            if includePolicy {
                cache["eviction"] = .string("cost-and-count")
                cache["memoryPressure"] = .string("clear")
            }
            return makeIntent(
                id: "bound-search-cache",
                recipe: "bound-cache-storage@1",
                values: [
                    "site": .object([
                        "path": .string("Sources/App/Fixture.swift"),
                        "anchor": .string("init() {"),
                        "indentation": .string("        "),
                    ]),
                    "cache": .object(cache),
                    "ownership": .string("in-place"),
                ]
            )
        }

        assertInvalidIntent(
            "cache.property, cache.eviction, and cache.memoryPressure are required"
        ) {
            try BoundedOwnershipMemoryRecipe.boundCacheStorage.plan(
                intent: intent(includePolicy: false),
                snapshot: snapshot,
                configuration: .default,
                policy: TransformationPolicy()
            )
        }

        let draft = try BoundedOwnershipMemoryRecipe.boundCacheStorage.plan(
            intent: intent(includePolicy: true),
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )
        let source = try XCTUnwrap(draft.operations.first?.newContent)
        XCTAssertTrue(source.contains("searchCache.countLimit = 100"))
        XCTAssertTrue(source.contains("searchCache.totalCostLimit = 4096"))
    }

    func testTaskOwnershipRecipeAddsOnlyDeclaredLifecycleStatements() async throws {
        let fixture = try Fixture(source: """
        final class Importer {
            var task: Task<Void, Never>?

            func start() {
                task = Task { self.finished() }
            }

            func cancel() {}
            func finished() {}
            func failed() {}
        }
        """)
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let intent = completeTaskIntent()

        let draft = try EstablishTaskOwnershipRecipe().plan(
            intent: intent,
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )

        XCTAssertEqual(draft.assessment, .review)
        let source = try XCTUnwrap(draft.operations.first?.newContent)
        XCTAssertEqual(source.components(separatedBy: "task?.cancel()").count - 1, 2)
        XCTAssertEqual(source.components(separatedBy: "task = nil").count - 1, 2)
        XCTAssertTrue(source.contains("Task { self.finished() }"))
        XCTAssertFalse(source.contains("[weak self]"))
        XCTAssertEqual(draft.approvals.map(\.id), ["task-ownership-policy"])
    }

    func testTaskOwnershipRecipeRefusesCaptureDecisionMismatch() async throws {
        let fixture = try Fixture(source: """
        final class Importer {
            var task: Task<Void, Never>?
            func start() { task = Task { [weak self] in self?.finished() } }
            func cancel() {}
            func finished() {}
            func failed() {}
        }
        """)
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)

        let draft = try EstablishTaskOwnershipRecipe().plan(
            intent: completeTaskIntent(),
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )

        XCTAssertEqual(draft.assessment, .blocked)
        XCTAssertTrue(draft.operations.isEmpty)
        XCTAssertTrue(draft.blockers.first?.contains("capture") == true)
    }

    func testTaskOwnershipRecipeReturnsTypedMissingDecisions() async throws {
        let fixture = try Fixture(source: "struct Unrelated {}\n")
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let intent = makeIntent(
            id: "task-decisions",
            recipe: "establish-task-ownership@2",
            values: [
                "task": .object([
                    "owner": .object(["symbol": .string("Importer")]),
                    "property": .string("task"),
                    "creationSite": .string("start"),
                ]),
                "lifecycle": .object([:]),
                "execution": .object([:]),
                "capture": .object([:]),
                "verification": .object([:]),
                "ownership": .string("in-place"),
            ]
        )

        let draft = try EstablishTaskOwnershipRecipe().plan(
            intent: intent,
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )

        XCTAssertEqual(draft.assessment, .decisionsRequired)
        XCTAssertTrue(draft.operations.isEmpty)
        XCTAssertEqual(draft.decisions.map(\.id), [
            "lifecycle.cancellationSites",
            "lifecycle.clearingSites",
            "lifecycle.replacementPolicy",
            "execution.detached",
            "execution.inheritActor",
            "execution.resultConsumer",
            "execution.errorConsumer",
            "capture.self",
            "capture.rationale",
            "verification.tests",
            "verification.requireRetentionChainReview",
        ])
    }

    func testTaskOwnershipRecipeIsAnAutomaticNoOpWhenLifecycleStatementsExist() async throws {
        let fixture = try Fixture(source: """
        final class Importer {
            var task: Task<Void, Never>?

            func start() {
                task?.cancel()
                task = Task { self.finished() }
            }

            func cancel() { task?.cancel() }
            func finished() { task = nil }
            func failed() { task = nil }
        }
        """)
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)

        let draft = try EstablishTaskOwnershipRecipe().plan(
            intent: completeTaskIntent(),
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )

        XCTAssertEqual(draft.assessment, .automatic)
        XCTAssertTrue(draft.operations.isEmpty)
        XCTAssertTrue(draft.approvals.isEmpty)
    }

    func testModernOwnershipMilestoneReturnsDecisionsThenRemainsReadOnly() async throws {
        let fixture = try Fixture(source: "struct Job {}\n")
        defer { fixture.remove() }
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.root)
        let incomplete = makeIntent(
            id: "noncopyable-job",
            recipe: "adopt-noncopyable-resource@1",
            values: [
                "target": .object(["symbol": .string("Job")]),
                "decisions": .object([:]),
                "evidence": .array([]),
                "ownership": .string("in-place"),
            ]
        )

        let requested = try OwnershipMemoryMilestoneRecipe.noncopyableResource.plan(
            intent: incomplete,
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )
        XCTAssertEqual(requested.assessment, .decisionsRequired)
        XCTAssertTrue(requested.operations.isEmpty)
        XCTAssertEqual(Set(requested.decisions.map(\.id)), Set([
            "terminalOperations", "destructionFallback", "transfer", "compatibility",
        ]))

        let complete = makeIntent(
            id: "noncopyable-job",
            recipe: "adopt-noncopyable-resource@1",
            values: [
                "target": .object(["symbol": .string("Job")]),
                "decisions": .object([
                    "terminalOperations": .string("finish"),
                    "destructionFallback": .string("finish"),
                    "transfer": .string("transferable"),
                    "compatibility": .string("internal-only"),
                ]),
                "evidence": .array([
                    .string("resource-policy:sha256:1"),
                    .string("semantic-call-sites:sha256:2"),
                    .string("compiler-ownership:sha256:3"),
                    .string("behavior-tests:sha256:4"),
                ]),
                "ownership": .string("in-place"),
            ]
        )
        let refused = try OwnershipMemoryMilestoneRecipe.noncopyableResource.plan(
            intent: complete,
            snapshot: snapshot,
            configuration: .default,
            policy: TransformationPolicy()
        )
        XCTAssertEqual(refused.assessment, .blocked)
        XCTAssertTrue(refused.operations.isEmpty)
        XCTAssertTrue(refused.gaps.contains { $0.category == .verificationUnavailable })
    }

    private func completeTaskIntent() -> TransformationIntent {
        makeIntent(
            id: "task-ownership",
            recipe: "establish-task-ownership@2",
            values: [
                "task": .object([
                    "owner": .object(["symbol": .string("Importer")]),
                    "property": .string("task"),
                    "creationSite": .string("start"),
                ]),
                "lifecycle": .object([
                    "ownerKind": .string("service"),
                    "cancellationSites": .array([.string("cancel")]),
                    "clearingSites": .array([.string("finished"), .string("failed")]),
                    "replacementPolicy": .string("cancel-before-replace"),
                ]),
                "execution": .object([
                    "detached": .boolean(false),
                    "inheritActor": .boolean(true),
                    "resultConsumer": .string("finished"),
                    "errorConsumer": .string("failed"),
                ]),
                "capture": .object([
                    "self": .string("strong"),
                    "rationale": .string("Required work intentionally keeps the owner alive."),
                ]),
                "verification": .object([
                    "tests": .array([.string("ImporterTests/completes"), .string("ImporterTests/cancels")]),
                    "requireRetentionChainReview": .boolean(true),
                ]),
                "ownership": .string("in-place"),
            ]
        )
    }

    private func makeIntent(
        id: String,
        recipe: String,
        values: [String: IntentValue]
    ) -> TransformationIntent {
        var all = values
        all["schema"] = .integer(1)
        all["format"] = .string("swiftassist-transformation-intent")
        all["id"] = .string(id)
        all["recipe"] = .string(recipe)
        return TransformationIntent(
            schema: 1,
            format: "swiftassist-transformation-intent",
            id: id,
            recipe: recipe,
            values: all
        )
    }

    private func assertInvalidIntent<T>(
        _ expectedDetail: String,
        operation: () throws -> T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            _ = try operation()
            XCTFail("Expected invalid intent: \(expectedDetail)", file: file, line: line)
        } catch let error as TransformationError {
            XCTAssertEqual(error, .invalidIntent(expectedDetail), file: file, line: line)
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }
}

private struct Fixture {
    let root: URL

    init(source: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-memory-recipe-\(UUID().uuidString)")
        let url = root.appendingPathComponent("Sources/App/Fixture.swift")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try source.write(to: url, atomically: true, encoding: .utf8)
    }

    func remove() {
        // best-effort: fixture teardown must not replace the test result
        try? FileManager.default.removeItem(at: root)
    }
}
