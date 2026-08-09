import Foundation
@testable import SwiftAssistCore
import XCTest

final class MemoryPolicyTests: XCTestCase {
    func testRejectsOversizedPolicyBeforeYAMLDecoding() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent("memory.yml")
        try writeSparseFile(
            at: policyURL,
            byteCount: StructuredDocumentLimits.control + 1
        )

        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) {
            XCTAssertEqual(
                $0 as? MemoryPolicyError,
                .invalidDocument("policy exceeds 2 MiB")
            )
        }
    }

    func testLoadsStrictPolicyWithDocumentedDefaultsAndLifecycleRoots() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent(".swiftassist/memory.yml")
        try FileManager.default.createDirectory(
            at: policyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try write(
            """
            schema: 1
            format: swiftassist-memory-policy
            strictMemorySafety:
              requiredTargets: [App]
              permittedUnsafeBoundaries:
                - id: sqlite-row-buffer
                  symbol: Persistence.SQLiteRowBuffer
                  rationale: Bounds-checked adapter.
                  approvedBy: architecture-review-221
                  reviewAfter: 2027-02-01
            hotPaths:
              - id: task-availability
                symbols: [Domain.TaskAvailabilityEvaluator.evaluate]
                compilerBudgets:
                  maximumHeapAllocationSiteDelta: 0
            lifecycles:
              - owner: Features.TaskImportViewModel
                member: importTask
                kind: stored-task
                cancellation: [cancelImport, deinit]
            uniqueResources:
              - type: Persistence.WriteTransaction
                terminalOperations: [commit, rollback]
            caches:
              - symbol: Search.SearchIndexCache
                maximumCostBytes: 67108864
                eviction: cost-and-memory-pressure
            runtimeBudgets:
              - scenario: northstar-availability-20000
                minimumSamples: 7
                maximumRelativeRegression: 0.05
            """,
            to: policyURL
        )

        let loaded = try XCTUnwrap(MemoryPolicyLoader.discover(in: root))

        XCTAssertEqual(loaded.policy.strictMemorySafety?.permittedUnsafeBoundaries.count, 1)
        XCTAssertEqual(loaded.policy.hotPaths[0].runtimeScenarios, [])
        XCTAssertFalse(loaded.policy.uniqueResources[0].transferable)
        XCTAssertEqual(loaded.policy.runtimeBudgets[0].metric, "peak-footprint-bytes")
        XCTAssertEqual(loaded.policy.runtimeBudgets[0].statistic, .median)
        XCTAssertEqual(loaded.policy.lifecycleRoots[0].id, "features-taskimportviewmodel-importtask")
        XCTAssertEqual(loaded.sourceSHA256.count, 64)
    }

    func testRejectsUnknownNestedKey() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent("memory.yml")
        try write(
            """
            schema: 1
            format: swiftassist-memory-policy
            hotPaths:
              - id: task-availability
                symbols: [Domain.evaluate]
                compilerBudgets:
                  maximumHeapAllocationSiteDelta: 0
                  inventedBudget: 7
            """,
            to: policyURL
        )

        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) { error in
            XCTAssertTrue(
                error.localizedDescription.contains(
                    "hotPaths[].compilerBudgets.inventedBudget"
                ),
                error.localizedDescription
            )
        }
    }

    func testRejectsInvalidCalendarDateAndEmptyTarget() throws {
        let invalidDate = MemoryPolicy(
            strictMemorySafety: StrictMemorySafetyPolicy(
                requiredTargets: ["App"],
                permittedUnsafeBoundaries: [
                    PermittedUnsafeBoundary(
                        id: "unsafe-boundary",
                        symbol: "App.UnsafeBoundary",
                        rationale: "C adapter",
                        approvedBy: "review-1",
                        reviewAfter: "2027-02-31"
                    ),
                ]
            )
        )
        XCTAssertThrowsError(try MemoryPolicyLoader.validate(invalidDate))

        let emptyTarget = MemoryPolicy(
            strictMemorySafety: StrictMemorySafetyPolicy(requiredTargets: [" "])
        )
        XCTAssertThrowsError(try MemoryPolicyLoader.validate(emptyTarget))
    }

    func testRejectsPolicyPathOutsideProjectRoot() throws {
        let root = try makeRoot()
        let outside = try makeRoot()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        let policyURL = outside.appendingPathComponent("memory.yml")
        try write(
            "schema: 1\nformat: swiftassist-memory-policy\n",
            to: policyURL
        )

        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) { error in
            XCTAssertTrue(error.localizedDescription.contains("escapes the project root"))
        }
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-memory-policy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ value: String, to url: URL) throws {
        try value.write(to: url, atomically: true, encoding: .utf8)
    }
}
