import XCTest
@testable import SwiftAssistCore

final class TransformationEngineTests: XCTestCase {
    func temporaryProject(withPackage: Bool = true) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if withPackage {
            try write(
                """
                // swift-tools-version:6.0
                import PackageDescription
                let package = Package(
                    name: "Fixture",
                    targets: [
                        .target(name: "App"),
                        .testTarget(name: "AppTests", dependencies: ["App"]),
                    ]
                )
                """,
                to: root.appendingPathComponent("Package.swift")
            )
            try write(
                "enum FixturePlaceholder {}\n",
                to: root.appendingPathComponent("Tests/AppTests/Placeholder.swift")
            )
        }
        return root
    }

    func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func codableEvolutionIntent(
        in root: URL,
        typeYAML: String = "String?"
    ) throws -> URL {
        try write(
            "{\"id\":1}\n",
            to: root.appendingPathComponent("Tests/AppTests/Fixtures/task-v1.json")
        )
        try write(
            "{\"id\":2,\"note\":\"migration\"}\n",
            to: root.appendingPathComponent("Tests/AppTests/Fixtures/task-v2.json")
        )
        try write(
            """
            import Foundation
            import Testing
            @testable import App

            @Test func codableCompatibilityEvidence() throws {
                let task = try JSONDecoder().decode(Task.self, from: Data())
                _ = try JSONEncoder().encode(task)
                _ = "task-v1.json"
                _ = "task-v2.json"
                _ = "note"
            }
            """ + "\n",
            to: root.appendingPathComponent("Tests/AppTests/TaskCodableCompatibilityTests.swift")
        )
        let intentURL = root.appendingPathComponent("codable-intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: codable-task-note
            recipe: evolve-codable-model@1
            target: { symbol: Task }
            property:
              name: note
              type: \(typeYAML)
              codingKey: note
              missingKeyDefault: 'nil'
              access: public
            encodingPolicy: synthesized-omit-nil
            historicalFixtures: [Tests/AppTests/Fixtures/task-v1.json]
            newPayloadFixtures: [Tests/AppTests/Fixtures/task-v2.json]
            compatibilityTests: [Tests/AppTests/TaskCodableCompatibilityTests.swift]
            unknownEnumPolicy: not-applicable
            ownership: in-place
            """,
            to: intentURL
        )
        return intentURL
    }

    func benchmarkMetrics(
        tokens: Int,
        visibleBytes: Int,
        repairTurns: Int
    ) -> AgentBenchmarkMetrics {
        AgentBenchmarkMetrics(
            uncachedInputTokens: tokens,
            cachedInputTokens: 0,
            outputTokens: 0,
            reasoningTokens: 0,
            agentTurns: 1,
            toolCalls: 1,
            agentVisibleSourceBytes: visibleBytes,
            filesOpened: 1,
            compileAttempts: repairTurns,
            compileRepairTurns: repairTurns,
            elapsedValidationMilliseconds: 1,
            acceptedChangedLines: 1,
            reviewCorrections: 0,
            laterDefects: 0
        )
    }

    func transactionFixturePlan(
        root: URL,
        operations: [TransformationOperation]
    ) -> TransformationPlan {
        TransformationPlan(
            toolVersion: TransformationEngine.toolVersion,
            recipe: "add-stored-property@1",
            recipeRegistrySHA256: TransformationRegistry.builtIn.fingerprint,
            intentID: "transaction-fixture",
            intentSHA256: String(repeating: "a", count: 64),
            projectRootSHA256: SHA256Digest.hexDigest(root.path),
            sourceSnapshotSHA256: String(repeating: "b", count: 64),
            topologySHA256: String(repeating: "c", count: 64),
            sources: [],
            assessment: .review,
            changeContract: .additive,
            ownership: .inPlace,
            operations: operations,
            decisions: [],
            approvals: [],
            manualExtensionPoints: [],
            warnings: [],
            blockers: [],
            budgets: ArchitectureBudgets(),
            metrics: TransformationMetrics(
                filesCreated: operations.count,
                filesReplaced: 0,
                filesDeleted: 0,
                generatedLines: 2,
                generatedBytes: 32,
                typesIntroduced: 2,
                protocolsIntroduced: 0,
                intentBytes: 1
            )
        )
    }

    func writeTransactionJournal(
        status: String,
        entries: [[String: Any]],
        backups: [String: Data] = [:],
        in root: URL
    ) throws -> URL {
        let journalRoot = root.appendingPathComponent(".swiftassist/transactions/active")
        let backupRoot = journalRoot.appendingPathComponent("backups")
        // strictswift:ignore test-isolation -- Every caller passes its UUID-scoped temporaryProject root.
        try FileManager.default.createDirectory(at: backupRoot, withIntermediateDirectories: true)
        for (name, data) in backups {
            try data.write(to: backupRoot.appendingPathComponent(name))
        }
        let journal: [String: Any] = [
            "schema": 1,
            "projectRoot": root.path,
            "projectRootSHA256": SHA256Digest.hexDigest(root.path),
            "createdAt": "1970-01-01T00:00:00Z",
            "status": status,
            "entries": entries,
        ]
        let journalData = try JSONSerialization.data(withJSONObject: journal, options: [.sortedKeys])
        try journalData.write(to: journalRoot.appendingPathComponent("journal.json"))
        return journalRoot
    }

    func write(_ value: String, to url: URL) throws {
        // strictswift:ignore test-isolation -- Callers derive every URL from a UUID-scoped temporaryProject root.
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try value.write(to: url, atomically: true, encoding: .utf8)
    }
}

struct FixtureTransformationRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "fixture-recipe",
        version: 1,
        title: "Fixture",
        summary: "Public recipe registration fixture.",
        transformationClass: .equivalent,
        requiredPlanningCapabilities: [.syntax],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .automatic,
        supportedSourceRoles: Set(SourceRole.allCases),
        verificationContract: VerificationContractDescriptor(
            changeContract: .equivalent,
            requiresBuild: false
        ),
        intentExample: "recipe: fixture-recipe@1"
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        TransformationDraft(
            assessment: .automatic,
            ownership: .inPlace,
            operations: []
        )
    }
}

struct SemanticVerifierFixtureRecipe: TransformationRecipe {
    let boundVerifier: Bool

    var descriptor: TransformationDescriptor {
        TransformationDescriptor(
            id: "unsafe-refactor-fixture",
            version: 1,
            title: "Semantic verifier fixture",
            summary: "Exercises semantic verifier admission.",
            transformationClass: .explicitPolicy,
            requiredPlanningCapabilities: [.syntax],
            supportedOwnershipModes: [.inPlace],
            defaultAssessment: .review,
            supportedSourceRoles: [.production],
            verificationContract: VerificationContractDescriptor(
                changeContract: .refactor,
                recipeVerifier: boundVerifier ? "fixture-required-verifier" : nil,
                requiresBuild: false,
                requiresTests: false
            ),
            intentExample: "recipe: unsafe-refactor-fixture@1"
        )
    }

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        TransformationDraft(
            assessment: .review,
            ownership: .inPlace,
            operations: [.init(
                kind: .create,
                path: "Sources/New.swift",
                newContent: "public struct New {}\n",
                affectedSymbols: ["New"]
            )],
            introducedTypes: 1
        )
    }
}
