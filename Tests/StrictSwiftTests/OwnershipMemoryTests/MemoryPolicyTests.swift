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

    func testSchemaOneRejectsSchemaTwoKeys() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent("memory.yml")
        try write(
            """
            schema: 1
            format: swiftassist-memory-policy
            ownershipZones: []
            """,
            to: policyURL
        )

        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) {
            XCTAssertTrue($0.localizedDescription.contains("unknown key 'ownershipZones'"))
        }
    }

    func testLoadsSchemaTwoAndNormalizesSpecializedContracts() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent("memory.yml")
        try write(
            """
            schema: 2
            format: swiftassist-memory-policy
            ownershipZones:
              - id: persistence-resources
                paths: [Sources/Persistence/**]
                mode: resource-strict
                requirements:
                  compilerOwnershipEvidenceOnChange: required
            ownershipContracts:
              - id: write-transaction
                subject:
                  module: Persistence
                  symbol: WriteTransaction
                  kind: type
                model: unique
                transfer:
                  mode: permitted
                escape:
                  storedClosure: forbidden
                  detachedTask: forbidden
                lifetime: explicit-terminal-operation
            uniqueResources:
              - type: Persistence.WriteTransaction
                terminalOperations: [rollback, commit]
                transferable: true
            lifecycles:
              - id: import-task
                owner: Features.ImportViewModel
                member: importTask
                kind: stored-task
                cancellation: [deinit, cancelImport]
                clearing: [importFailed, importFinished]
            """,
            to: policyURL
        )

        let loaded = try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)
        XCTAssertEqual(loaded.sourceSchemaVersion, 2)
        XCTAssertEqual(loaded.normalizedSHA256.count, 64)
        XCTAssertEqual(loaded.normalizedPolicy.contractRegistry.zones.count, 1)
        XCTAssertEqual(loaded.normalizedPolicy.contractRegistry.contracts.count, 2)
        let resource = try XCTUnwrap(
            loaded.normalizedPolicy.contractRegistry.contracts.first {
                $0.subject.qualifiedSymbol == "Persistence.WriteTransaction"
            }
        )
        XCTAssertEqual(resource.id, "write-transaction")
        XCTAssertEqual(resource.origins, [.general, .uniqueResource])
        XCTAssertEqual(resource.contributingPolicyIDs, [
            "unique-resource-persistence-writetransaction", "write-transaction",
        ])
        XCTAssertEqual(resource.resourceRequirements?.terminalOperations, ["commit", "rollback"])
        XCTAssertEqual(resource.escape.storedClosure, .forbidden)
        let lifecycle = try XCTUnwrap(
            loaded.normalizedPolicy.contractRegistry.contracts.first {
                $0.id == "import-task"
            }
        )
        XCTAssertEqual(lifecycle.subject.module, "")
        XCTAssertEqual(lifecycle.subject.symbol, "Features.ImportViewModel.importTask")
    }

    func testSchemaTwoRejectsUnknownNestedKeysAndDuplicateIDs() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent("memory.yml")
        try write(
            """
            schema: 2
            format: swiftassist-memory-policy
            ownershipContracts:
              - id: service-owner
                subject:
                  module: App
                  symbol: Service
                  kind: service
                  inventedSelector: nope
                model: shared
            """,
            to: policyURL
        )
        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) {
            XCTAssertTrue($0.localizedDescription.contains("inventedSelector"))
        }

        try write(
            """
            schema: 2
            format: swiftassist-memory-policy
            ownershipZones:
              - id: duplicate-id
                paths: [Sources/A/**]
                mode: arc-normal
            ownershipContracts:
              - id: duplicate-id
                subject: { module: App, symbol: Service, kind: service }
                model: shared
            """,
            to: policyURL
        )
        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) {
            XCTAssertTrue($0.localizedDescription.contains("policy IDs must be unique"))
        }
    }

    func testSchemaTwoRejectsInvalidSubjectsTransfersAndZonePaths() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent("memory.yml")
        try write(
            """
            schema: 2
            format: swiftassist-memory-policy
            ownershipZones:
              - id: escaped-zone
                paths: [../Sources/**]
                mode: ownership-aware
            ownershipContracts:
              - id: invalid-parameter
                subject: { module: App, symbol: save, kind: parameter }
                model: unique
                transfer:
                  mode: target-only
                  operations: [App.save]
            """,
            to: policyURL
        )
        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) {
            XCTAssertTrue($0.localizedDescription.contains("ownership zones"))
        }
    }

    func testSchemaTwoRejectsContradictoryLifetimeEscapeAndReplacementCombinations() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent("memory.yml")
        try write(
            """
            schema: 2
            format: swiftassist-memory-policy
            ownershipContracts:
              - id: invalid-external
                subject: { module: App, symbol: Service, kind: service }
                model: shared
                lifetime: external
                escape:
                  objectiveC: external
            lifecycles:
              - id: invalid-replacement
                owner: App.Owner
                member: task
                kind: stored-task
                replacementPolicy: silently-replace
            """,
            to: policyURL
        )

        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) {
            XCTAssertTrue($0.localizedDescription.contains("ownership contracts"))
        }
    }

    func testContradictoryGeneralAndSpecializedContractsAreRejected() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let policyURL = root.appendingPathComponent("memory.yml")
        try write(
            """
            schema: 2
            format: swiftassist-memory-policy
            ownershipContracts:
              - id: shared-transaction
                subject: { module: Persistence, symbol: WriteTransaction, kind: type }
                model: shared
            uniqueResources:
              - type: Persistence.WriteTransaction
                terminalOperations: [commit, rollback]
            """,
            to: policyURL
        )

        XCTAssertThrowsError(try MemoryPolicyLoader.load(from: policyURL, projectRoot: root)) {
            XCTAssertTrue($0.localizedDescription.contains("contradictory ownership model"))
        }
    }

    func testNormalizedHashIgnoresYAMLKeyAndCollectionOrder() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let firstURL = root.appendingPathComponent("first.yml")
        let secondURL = root.appendingPathComponent("second.yml")
        try write(
            """
            schema: 2
            format: swiftassist-memory-policy
            ownershipContracts:
              - id: service-owner
                subject: { module: App, symbol: Service, kind: service }
                model: repository-root
                forbiddenOwners: [Features.Detail, Features.List]
                permittedOwners: [App.Container, App.Application]
            """,
            to: firstURL
        )
        try write(
            """
            format: swiftassist-memory-policy
            ownershipContracts:
              - permittedOwners: [App.Application, App.Container]
                model: repository-root
                subject:
                  kind: service
                  symbol: Service
                  module: App
                forbiddenOwners: [Features.List, Features.Detail]
                id: service-owner
            schema: 2
            """,
            to: secondURL
        )

        let first = try MemoryPolicyLoader.load(from: firstURL, projectRoot: root)
        let second = try MemoryPolicyLoader.load(from: secondURL, projectRoot: root)
        XCTAssertNotEqual(first.sourceSHA256, second.sourceSHA256)
        XCTAssertEqual(first.normalizedSHA256, second.normalizedSHA256)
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
