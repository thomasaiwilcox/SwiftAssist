import Foundation
import XCTest
@testable import SwiftAssistCore

final class CoordinationScenarioTests: XCTestCase {
    private struct Artifact: Encodable {
        let schema = 1
        let format = "swiftassist-platform-scenario-expectation"
        let variant: String
        let status: String
        let facts: [String]
    }

    func testCoordinationAndPublicationBoundaryScenario() async throws {
        try conflictArtifacts()
        try await dirtyBaselineArtifact()
        try await stalePlanArtifact()
        try recoveryArtifact()
        try await suiteArtifact()
    }

    private func conflictArtifacts() throws {
        let root = temporaryRoot("conflicts")
        defer { try? FileManager.default.removeItem(at: root) }
        let pathA = operation(id: "path-a", path: "Sources/A.swift", symbols: ["A"])
        let pathB = operation(id: "path-b", path: "Sources/A.swift", symbols: ["B"])
        let symbolA = operation(id: "symbol-a", path: "Sources/A.swift", symbols: ["Shared"])
        let symbolB = operation(id: "symbol-b", path: "Sources/B.swift", symbols: ["Shared"])
        let coordinator = TransformationCoordinator()
        let pathReport = coordinator.conflicts(in: [
            plan(root: root, id: "first-path", operations: [pathA]),
            plan(root: root, id: "second-path", operations: [pathB]),
        ])
        XCTAssertEqual(pathReport.conflicts.count, 1)
        XCTAssertEqual(pathReport.conflicts[0].overlappingPaths, ["Sources/A.swift"])
        try assertOrRecord(.init(
            variant: "overlapping-path",
            status: "blocked",
            facts: ["conflicts=1", "paths=Sources/A.swift"]
        ))

        let symbolReport = coordinator.conflicts(in: [
            plan(root: root, id: "first-symbol", operations: [symbolA]),
            plan(root: root, id: "second-symbol", operations: [symbolB]),
        ])
        XCTAssertEqual(symbolReport.conflicts.count, 1)
        XCTAssertEqual(symbolReport.conflicts[0].overlappingPaths, [])
        XCTAssertEqual(symbolReport.conflicts[0].overlappingSymbols, ["Shared"])
        try assertOrRecord(.init(
            variant: "overlapping-symbol",
            status: "blocked",
            facts: ["conflicts=1", "symbols=Shared"]
        ))
    }

    private func dirtyBaselineArtifact() async throws {
        let root = try packageRoot("dirty")
        defer { try? FileManager.default.removeItem(at: root) }
        let dirty = root.appendingPathComponent("Sources/App/Untracked.swift")
        try write("public struct Untracked {}\n", to: dirty)
        let original = try Data(contentsOf: dirty)
        let intent = root.appendingPathComponent("intent.yml")
        try storedPropertyIntent(id: "dirty-plan", name: "note", to: intent)
        let planURL = root.appendingPathComponent("runs/dirty/plan.json")
        _ = try await TransformationEngine().plan(
            intentURL: intent,
            projectRoot: root,
            outputPlanURL: planURL
        )
        let proof = try await TransformationEngine().verifyAndApply(
            planURL: planURL,
            projectRoot: root,
            approvals: ["stored-property-policy"],
            approvalProvenance: ["stored-property-policy": "scenario-SA-SCENARIO-20"]
        )
        XCTAssertEqual(proof.status, .passed)
        XCTAssertEqual(try Data(contentsOf: dirty), original)
        try assertOrRecord(.init(
            variant: "dirty-baseline",
            status: "passed",
            facts: ["dirty-source-preserved", "declared-operation-count=1"]
        ))
    }

    private func stalePlanArtifact() async throws {
        let root = try packageRoot("stale")
        defer { try? FileManager.default.removeItem(at: root) }
        let firstIntent = root.appendingPathComponent("first.yml")
        let secondIntent = root.appendingPathComponent("second.yml")
        try storedPropertyIntent(id: "first", name: "firstValue", to: firstIntent)
        try storedPropertyIntent(id: "second", name: "secondValue", to: secondIntent)
        let firstPlan = root.appendingPathComponent("runs/first/plan.json")
        let secondPlan = root.appendingPathComponent("runs/second/plan.json")
        _ = try await TransformationEngine().plan(intentURL: firstIntent, projectRoot: root, outputPlanURL: firstPlan)
        _ = try await TransformationEngine().plan(intentURL: secondIntent, projectRoot: root, outputPlanURL: secondPlan)
        let firstProof = try await TransformationEngine().verifyAndApply(
            planURL: firstPlan,
            projectRoot: root,
            approvals: ["stored-property-policy"],
            approvalProvenance: ["stored-property-policy": "scenario-SA-SCENARIO-20"]
        )
        XCTAssertEqual(firstProof.status, .passed)
        do {
            _ = try await TransformationEngine().verifyAndApply(
                planURL: secondPlan,
                projectRoot: root,
                approvals: ["stored-property-policy"],
                approvalProvenance: ["stored-property-policy": "scenario-SA-SCENARIO-20"]
            )
            XCTFail("The second plan should be stale after applying the first")
        } catch let error as TransformationError {
            XCTAssertEqual(error, .staleWorkspace)
        }
        try assertOrRecord(.init(
            variant: "stale-after-apply",
            status: "stale-workspace",
            facts: ["second-plan-rejected", "no-cross-plan-rebase"]
        ))
    }

    private func recoveryArtifact() throws {
        let root = temporaryRoot("recovery")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sources/Value.swift")
        let original = Data("struct Value {}\n".utf8)
        try write(String(decoding: original, as: UTF8.self), to: source)
        let journalRoot = root.appendingPathComponent(".swiftassist/transactions/active")
        let backup = journalRoot.appendingPathComponent("backups/0.source")
        try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: backup)
        try write("struct Value { let changed: Bool }\n", to: source)
        let journal: [String: Any] = [
            "schema": 1,
            "projectRoot": root.path,
            "projectRootSHA256": SHA256Digest.hexDigest(root.path),
            "createdAt": "1970-01-01T00:00:00Z",
            "status": "publishing",
            "entries": [[
                "operationID": "replace-value", "path": "Sources/Value.swift",
                "existed": true, "originalSHA256": SHA256Digest.hexDigest(original),
                "backupFile": "0.source", "permissions": 420,
            ]],
        ]
        try JSONSerialization.data(withJSONObject: journal, options: [.sortedKeys])
            .write(to: journalRoot.appendingPathComponent("journal.json"))
        XCTAssertTrue(try TransformationEngine().recover(projectRoot: root))
        XCTAssertEqual(try Data(contentsOf: source), original)
        try assertOrRecord(.init(
            variant: "recovery",
            status: "recovered",
            facts: ["hash-bound-backup-restored", "active-journal-removed"]
        ))
    }

    private func suiteArtifact() async throws {
        let container = temporaryRoot("suite")
        defer { try? FileManager.default.removeItem(at: container) }
        let core = try planOnlyRepository(at: container.appendingPathComponent("Core"), id: "core-intent")
        let app = try planOnlyRepository(at: container.appendingPathComponent("App"), id: "app-intent")
        let coreBefore = try Data(contentsOf: core.appendingPathComponent("Sources/App/Task.swift"))
        let appBefore = try Data(contentsOf: app.appendingPathComponent("Sources/App/Task.swift"))
        let manifest = TransformationSuiteManifest(
            schema: 1,
            format: "swiftassist-transformation-suite",
            id: "scenario-suite",
            repositories: [
                .init(id: "app", path: app.path, intents: ["intent.yml"]),
                .init(id: "core", path: core.path, intents: ["intent.yml"]),
            ]
        )
        let manifestURL = container.appendingPathComponent("suite.json")
        try JSONEncoder().encode(manifest).write(to: manifestURL)
        let result = try await TransformationCoordinator().planSuite(
            manifestURL: manifestURL,
            outputRoot: container.appendingPathComponent("plans")
        )
        XCTAssertEqual(result.repositoryCount, 2)
        XCTAssertEqual(result.intentCount, 2)
        XCTAssertTrue(result.conflicts.conflicts.isEmpty)
        XCTAssertEqual(try Data(contentsOf: core.appendingPathComponent("Sources/App/Task.swift")), coreBefore)
        XCTAssertEqual(try Data(contentsOf: app.appendingPathComponent("Sources/App/Task.swift")), appBefore)
        try assertOrRecord(.init(
            variant: "suite-plan",
            status: "review",
            facts: ["repositories=2", "source-publications=0", "atomic-cross-repository-apply=false"]
        ))
    }

    private func packageRoot(_ id: String) throws -> URL {
        let root = temporaryRoot(id)
        try write("""
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(
            name: "Scenario",
            targets: [.target(name: "App"), .testTarget(name: "AppTests", dependencies: ["App"])]
        )
        """ + "\n", to: root.appendingPathComponent("Package.swift"))
        try write("public struct Task { public var id: Int = 0 }\n", to: root.appendingPathComponent("Sources/App/Task.swift"))
        try write("""
        import Testing
        @testable import App
        @Test func taskBaseline() { #expect(Task().id == 0) }
        """ + "\n", to: root.appendingPathComponent("Tests/AppTests/AppTests.swift"))
        return root
    }

    private func planOnlyRepository(at root: URL, id: String) throws -> URL {
        try write("public struct Task { public var id: Int = 0 }\n", to: root.appendingPathComponent("Sources/App/Task.swift"))
        try storedPropertyIntent(id: id, name: "note", to: root.appendingPathComponent("intent.yml"))
        return root
    }

    private func storedPropertyIntent(id: String, name: String, to url: URL) throws {
        try write("""
        schema: 1
        format: swiftassist-transformation-intent
        id: \(id)
        recipe: add-stored-property@1
        target: { symbol: Task }
        property: { name: \(name), type: String?, default: nil, access: public }
        ownership: in-place
        """ + "\n", to: url)
    }

    private func operation(id: String, path: String, symbols: [String]) -> TransformationOperation {
        let digest = SHA256Digest.hexDigest(id)
        return .init(
            id: id,
            kind: .create,
            path: path,
            expectedSHA256: nil,
            outputSHA256: digest,
            blobSHA256: digest,
            affectedSymbols: symbols
        )
    }

    private func plan(root: URL, id: String, operations: [TransformationOperation]) -> TransformationPlan {
        let digest = SHA256Digest.hexDigest("fixture")
        return TransformationPlan(
            toolVersion: TransformationEngine.toolVersion,
            recipe: "add-stored-property@1",
            recipeRegistrySHA256: digest,
            intentID: id,
            intentSHA256: digest,
            projectRootSHA256: SHA256Digest.hexDigest(root.path),
            sourceSnapshotSHA256: digest,
            topologySHA256: digest,
            sources: [],
            assessment: .review,
            changeContract: .additive,
            ownership: .inPlace,
            operations: operations,
            decisions: [], approvals: [], manualExtensionPoints: [], warnings: [], blockers: [],
            budgets: ArchitectureBudgets(),
            metrics: .init(
                filesCreated: operations.count, filesReplaced: 0, filesDeleted: 0,
                generatedLines: 0, generatedBytes: 0, typesIntroduced: 0,
                protocolsIntroduced: 0, intentBytes: 0
            )
        )
    }

    private func assertOrRecord(_ artifact: Artifact) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(artifact) + Data("\n".utf8)
        let url = repositoryRoot.appendingPathComponent(
            "Acceptance/Scenarios/20-coordinate-saved-plans/Expected/\(artifact.variant).json"
        )
        if ProcessInfo.processInfo.environment["SWIFTASSIST_UPDATE_SCENARIO_ARTIFACTS"] == "1" {
            // strictswift:ignore test-isolation -- Opt-in recorder intentionally updates checked-in canonical artifacts.
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } else {
            XCTAssertEqual(try Data(contentsOf: url), data, artifact.variant)
        }
    }

    private func write(_ value: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try value.write(to: url, atomically: true, encoding: .utf8)
    }

    private func temporaryRoot(_ label: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("swiftassist-\(label)-\(UUID().uuidString)")
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }
}
