import XCTest
import SwiftParser
@testable import SwiftAssistCore

final class TransformationEngineTests: XCTestCase {
    func testWorkspaceSnapshotAndImpactAreDeterministicAndEvidenceLabelled() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public protocol Store {
                func load() async -> Item
            }
            public struct Item { public let id: Int }
            public struct LiveStore: Store {
                public func load() async -> Item { Item(id: 1) }
            }
            """,
            to: root.appendingPathComponent("Sources/App/Models.swift")
        )
        try write(
            """
            func exercise(_ store: Store) async { _ = await store.load() }
            """,
            to: root.appendingPathComponent("Tests/AppTests/StoreTests.swift")
        )

        let first = try await WorkspaceLoader().load(projectRoot: root)
        let second = try await WorkspaceLoader().load(projectRoot: root)
        XCTAssertEqual(first.sourceSnapshotSHA256, second.sourceSnapshotSHA256)
        XCTAssertEqual(first.topologySHA256, second.topologySHA256)
        XCTAssertEqual(first.index.conformers(of: "Store").map(\.typeName), ["LiveStore"])

        let packet = ImpactAnalyzer().inspect(subject: "Store", in: first)
        XCTAssertEqual(packet.format, "agent-impact")
        XCTAssertEqual(packet.canonicalDeclaration?.name, "Store")
        XCTAssertEqual(
            packet.groups.first(where: { $0.name == "references" })?.completeness,
            .conservative
        )
        XCTAssertTrue(packet.skipped.contains { $0.dimension == "index" })
    }

    func testQualifiedReferenceQueryExcludesUnrelatedLeafNameMatches() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public struct ChangeReviewEngine {
                public func review() {}
                public func callReview() { review() }
                private func runVerificationCommands() {}
                public func verifyAndApply() { runVerificationCommands() }
            }

            public struct ProjectEvidenceStore {
                private static func validateJSONShape() {}
                public static func load() { validateJSONShape() }
            }

            struct OtherReview {
                let review = 0

                func use() {
                    _ = review
                    _ = self.review
                }
            }

            func exercise() {
                ChangeReviewEngine().review()
                let engine: ChangeReviewEngine = ChangeReviewEngine()
                engine.review()
            }
            """,
            to: root.appendingPathComponent("Sources/App/Review.swift")
        )
        try write(
            """
            final class ChangeReviewEngineTests {
                func testCallsReview() {
                    ChangeReviewEngine().review()
                }

                func testUnrelatedReviewState() {
                    let review = 0
                    _ = review
                }

                func testVerificationCommandsCannotEscape() {
                    ChangeReviewEngine().verifyAndApply()
                }

                func verificationCommandsHelper() {}
            }

            final class ProjectEvidenceTests {
                func testProjectEvidenceStoreValidateJSONShapeRejectsDuplicateKeys() {
                    ProjectEvidenceStore.load()
                }
            }
            """,
            to: root.appendingPathComponent("Tests/AppTests/ReviewTests.swift")
        )
        let snapshot = try await WorkspaceLoader().load(projectRoot: root)

        let qualified = snapshot.index.references(to: "ChangeReviewEngine.review")

        XCTAssertEqual(
            qualified.map(\.expression),
            ["review", "ChangeReviewEngine().review", "engine.review", "ChangeReviewEngine().review"]
        )
        XCTAssertGreaterThan(snapshot.index.references(to: "review").count, qualified.count)
        XCTAssertEqual(
            snapshot.index.tests(relatedTo: "ChangeReviewEngine.review").map(\.qualifiedName),
            ["ChangeReviewEngineTests.testCallsReview"]
        )
        let impact = ImpactAnalyzer().inspect(subject: "ChangeReviewEngine.review", in: snapshot)
        XCTAssertEqual(impact.groups.first { $0.name == "references" }?.count, 4)
        XCTAssertEqual(impact.groups.first { $0.name == "construction-sites" }?.count, 0)
        XCTAssertEqual(impact.groups.first { $0.name == "related-tests" }?.count, 1)
        XCTAssertEqual(
            snapshot.index.tests(
                relatedTo: "ChangeReviewEngine.runVerificationCommands"
            ).map(\.qualifiedName),
            ["ChangeReviewEngineTests.testVerificationCommandsCannotEscape"]
        )
        XCTAssertEqual(
            snapshot.index.tests(
                relatedTo: "ProjectEvidenceStore.validateJSONShape"
            ).map(\.qualifiedName),
            ["ProjectEvidenceTests.testProjectEvidenceStoreValidateJSONShapeRejectsDuplicateKeys"]
        )
    }

    func testImpactResolvesLabelQualifiedInitializerAndFindsSites() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public final class SuppressionTracker {
                public init(source: String) {}
                convenience init(source: String, tree: Int) {
                    self.init(source: source)
                }
                private convenience init(suppressions: [String]) {
                    self.init(source: suppressions.joined())
                }
            }
            """,
            to: root.appendingPathComponent("Sources/App/SuppressionTracker.swift")
        )
        try write(
            """
            final class SuppressionTrackerTests {
                func testSuppressionTrackerUsesSourceInitializer() {
                    _ = SuppressionTracker(source: "")
                }
            }
            """,
            to: root.appendingPathComponent("Tests/AppTests/SuppressionTrackerTests.swift")
        )
        let snapshot = try await WorkspaceLoader().load(projectRoot: root)

        let ambiguous = ImpactAnalyzer().inspect(subject: "SuppressionTracker.init", in: snapshot)
        XCTAssertNil(ambiguous.canonicalDeclaration)
        XCTAssertEqual(ambiguous.ambiguousDeclarations.count, 3)

        let impact = ImpactAnalyzer().inspect(
            subject: "SuppressionTracker.init(source:)",
            in: snapshot
        )

        XCTAssertEqual(impact.canonicalDeclaration?.accessibility, .public)
        XCTAssertEqual(impact.canonicalDeclaration?.argumentLabels, ["source"])
        XCTAssertTrue(impact.ambiguousDeclarations.isEmpty)
        XCTAssertEqual(
            impact.groups.first { $0.name == "construction-sites" }?.count,
            1
        )
        XCTAssertEqual(
            impact.groups.first { $0.name == "related-tests" }?.items,
            [
                "SuppressionTrackerTests.testSuppressionTrackerUsesSourceInitializer — " +
                    "Tests/AppTests/SuppressionTrackerTests.swift:2"
            ]
        )
    }

    func testWorkspaceSnapshotUsesSwiftPMTargetMembershipAndBindsManifest() async throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = root.appendingPathComponent("Package.swift")
        try write(
            """
            // swift-tools-version:6.0
            import PackageDescription
            let package = Package(
                name: "Fixture",
                targets: [.target(name: "Feature", path: "Modules/Feature")]
            )
            """,
            to: manifest
        )
        try write("public struct FeatureModel {}\n", to: root.appendingPathComponent("Modules/Feature/Model.swift"))

        let first = try await WorkspaceLoader().load(projectRoot: root)
        XCTAssertEqual(first.sources.first?.target, "Feature")
        XCTAssertEqual(first.sources.first?.classificationSource, .swiftPackage)
        XCTAssertEqual(first.capability(.projectGraph)?.availability, .available)

        try write(try String(contentsOf: manifest, encoding: .utf8) + "\n", to: manifest)
        let second = try await WorkspaceLoader().load(projectRoot: root)
        XCTAssertNotEqual(first.topologySHA256, second.topologySHA256)
    }

    func testConventionalLayoutDoesNotAuthorizeProjectGraphTransforms() async throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Item {}\n", to: root.appendingPathComponent("Sources/App/Item.swift"))
        let snapshot = try await WorkspaceLoader().load(projectRoot: root)
        XCTAssertEqual(snapshot.capability(.projectGraph)?.availability, .degraded)
        XCTAssertEqual(snapshot.capability(.projectGraph)?.authoritative, false)

        let intent = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: conventional-item
            recipe: actor-backed-repository@1
            repository: { name: ItemRepository, entity: Item, identifier: Int }
            output: Sources/App/ItemRepository.swift
            ownership: managed
            """,
            to: intent
        )
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intent,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("plan.json")
        )
        XCTAssertEqual(plan.assessment, .blocked)
        XCTAssertTrue(plan.operations.isEmpty)
    }

    func testContextPacketSelectsOnlySyntaxApplicableRecipes() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            "public struct Item: Codable { public let id: Int }\n",
            to: root.appendingPathComponent("Sources/App/Item.swift")
        )
        let snapshot = try await WorkspaceLoader().load(projectRoot: root)
        let impact = ImpactAnalyzer().inspect(subject: "Item", in: snapshot)
        let context = ContextAnalyzer().inspect(subject: "Item", in: snapshot)
        XCTAssertEqual(impact.format, "agent-impact")
        XCTAssertEqual(context.format, "agent-context")
        XCTAssertEqual(context.schemaVersion, 2)
        XCTAssertEqual(context.declaration?.name, "Item")
        XCTAssertFalse(context.excerpts.isEmpty)
        XCTAssertEqual(
            context.recipeCandidates.map(\.id),
            ["add-stored-property", "evolve-codable-model"]
        )
    }

    func testContextPacketDoesNotTreatWriteRolesAsSubjectRoles() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            "public protocol Loader { func load() async -> String }\n",
            to: root.appendingPathComponent("Sources/App/Loader.swift")
        )
        let snapshot = try await WorkspaceLoader().load(projectRoot: root)
        let context = ContextAnalyzer().inspect(subject: "Loader", in: snapshot)
        XCTAssertEqual(context.declaration?.sourceRole, .production)
        XCTAssertEqual(context.recipeCandidates.map(\.id), ["derive-test-double"])
    }

    func testContextPacketOmitsRecipesWithoutSufficientSubjectEvidence() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            "struct Engine { private func makePlan() {} }\n",
            to: root.appendingPathComponent("Sources/App/Engine.swift")
        )
        let snapshot = try await WorkspaceLoader().load(projectRoot: root)
        let context = ContextAnalyzer().inspect(subject: "Engine.makePlan", in: snapshot)
        XCTAssertEqual(context.declaration?.kind, .function)
        XCTAssertTrue(context.recipeCandidates.isEmpty)
    }

    func testDescriptorWithoutContextApplicabilityRemainsDecodable() throws {
        let descriptor = FixtureTransformationRecipe().descriptor
        let data = try JSONEncoder().encode(descriptor)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "contextApplicability")
        let legacyData = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let decoded = try JSONDecoder().decode(TransformationDescriptor.self, from: legacyData)
        XCTAssertNil(decoded.contextApplicability)
    }

    func testIntentRejectsIdentifiersThatCouldEscapeThePlanBundle() throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: ../../outside
            recipe: add-stored-property@1
            """,
            to: intentURL
        )

        XCTAssertThrowsError(try TransformationIntent.load(from: intentURL)) { error in
            guard case TransformationError.invalidIntent = error else {
                return XCTFail("Expected invalid intent, got \(error)")
            }
        }
    }

    func testBoundedReportWritesContentAddressedContinuationArtifact() throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let rendered = try BoundedReportWriter().render(
            ["payload": String(repeating: "x", count: 8_000)],
            budgetBytes: 512,
            projectRoot: root
        )
        let report = try JSONDecoder().decode(
            BoundedArtifactReport.self,
            from: Data(rendered.utf8)
        )
        XCTAssertTrue(report.truncated)
        XCTAssertEqual(report.artifact.sha256.count, 64)
        let artifact = root.appendingPathComponent(report.artifact.path)
        let data = try Data(contentsOf: artifact)
        XCTAssertEqual(data.count, report.artifact.byteCount)
        XCTAssertEqual(SHA256Digest.hexDigest(data), report.artifact.sha256)
    }

    func testRegistryIsVersionedDeterministicAndComplete() throws {
        let registry = TransformationRegistry.builtIn
        XCTAssertFalse(registry.descriptors.isEmpty)
        XCTAssertEqual(
            Set(registry.descriptors.map(\.versionedID)).count,
            registry.descriptors.count
        )
        XCTAssertEqual(registry.fingerprint.count, 64)
        XCTAssertNotNil(registry.descriptor(for: "derive-test-double@1"))
        XCTAssertNotNil(registry.descriptor(for: "strictswift-recompose@1"))
        XCTAssertNotNil(registry.descriptor(for: "propagate-dependency@1"))
        XCTAssertNotNil(registry.descriptor(for: "add-navigation-destination@1"))
        XCTAssertNotNil(registry.descriptor(for: "migrate-callback-to-async@1"))
    }

    func testPublicRegistryAcceptsCustomRecipesAndRejectsDuplicates() throws {
        let recipe = FixtureTransformationRecipe()
        let registry = try TransformationRegistry(recipes: [recipe])
        XCTAssertEqual(registry.descriptors.map(\.versionedID), ["fixture-recipe@1"])
        XCTAssertThrowsError(try TransformationRegistry(recipes: [recipe, recipe]))
        XCTAssertEqual(
            try TransformationRegistry.builtIn.adding([recipe]).descriptors.count,
            TransformationRegistry.builtIn.descriptors.count + 1
        )
    }

    func testSchemaOnePlanRemainsReadableWithoutEmbeddedVerificationContract() throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let plan = transactionFixturePlan(root: root, operations: [])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(plan)) as? [String: Any]
        )
        object["schema"] = 1
        object.removeValue(forKey: "verificationContract")
        let planURL = root.appendingPathComponent("plan-v1.json")
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            .write(to: planURL)

        let decoded = try TransformationEngine.readPlan(from: planURL)
        XCTAssertEqual(decoded.schema, 1)
        XCTAssertNil(decoded.verificationContract)
        XCTAssertNoThrow(try decoded.validateContract())
    }

    func testPlanRejectsNonCanonicalBlobIdentitiesBeforeResolvingPaths() throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let operation = TransformationOperation(
            id: "unsafe-blob",
            kind: .create,
            path: "Sources/Item.swift",
            expectedSHA256: nil,
            outputSHA256: "../../outside",
            blobSHA256: "../../outside",
            affectedSymbols: ["Item"]
        )
        let plan = transactionFixturePlan(root: root, operations: [operation])

        XCTAssertThrowsError(try plan.validateContract()) { error in
            XCTAssertEqual(
                error as? TransformationError,
                .invalidPlan("operation 'unsafe-blob' contains a non-canonical SHA-256 digest")
            )
        }
    }

    func testEquivalentContractRejectsChangedDeclarationSurface() async throws {
        let beforeRoot = try temporaryProject(withPackage: false)
        let afterRoot = try temporaryProject(withPackage: false)
        defer {
            try? FileManager.default.removeItem(at: beforeRoot)
            try? FileManager.default.removeItem(at: afterRoot)
        }
        try write("public struct Item { public let id: Int }\n", to: beforeRoot.appendingPathComponent("Sources/Item.swift"))
        try write("public struct Item { public let name: String }\n", to: afterRoot.appendingPathComponent("Sources/Item.swift"))
        let before = try await WorkspaceLoader().load(projectRoot: beforeRoot)
        let after = try await WorkspaceLoader().load(projectRoot: afterRoot)
        let descriptor = FixtureTransformationRecipe().descriptor
        let result = ChangeContractVerifier.verify(
            plan: transactionFixturePlan(root: beforeRoot, operations: []),
            descriptor: descriptor,
            before: before,
            after: after,
            policy: TransformationPolicy(
                verification: TransformationVerificationPolicy(
                    build: false,
                    test: false,
                    strictSwiftCheck: false
                )
            )
        )

        XCTAssertTrue(result.failed)
        XCTAssertEqual(
            result.checks.first(where: { $0.name == "declaration-preservation" })?.status,
            .failed
        )
        XCTAssertEqual(
            result.checks.first(where: { $0.name == "public-api-equivalence" })?.status,
            .failed
        )
    }

    func testStoredPropertyPlanUsesBlobsAndAppliesAtomically() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write(
            """
            public struct Task {
                public let id: Int
            }
            """ + "\n",
            to: sourceURL
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: task-environment
            recipe: add-stored-property@1
            target:
              symbol: Task
            property:
              name: environment
              type: String?
              default: nil
              access: public
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/task-environment/plan.json")
        let (plan, summary) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.operations.count, 1)
        XCTAssertEqual(plan.operations[0].blobSHA256, plan.operations[0].outputSHA256)
        XCTAssertFalse(String(decoding: try Data(contentsOf: planURL), as: UTF8.self).contains("newContent"))
        XCTAssertEqual(summary.operationCount, 1)
        let blobURL = planURL.deletingLastPathComponent()
            .appendingPathComponent("blobs/\(try XCTUnwrap(plan.operations[0].blobSHA256))")
        XCTAssertTrue(FileManager.default.fileExists(atPath: blobURL.path))

        let proof = try await TransformationEngine().verifyAndApply(
            planURL: planURL,
            projectRoot: root,
            approvals: ["stored-property-policy"],
            approvalProvenance: ["stored-property-policy": "unit-test"]
        )
        let baselineLog = try? String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("logs/baseline-build.log"),
            encoding: .utf8
        )
        XCTAssertEqual(proof.status, .passed, "\(proof.checks)\n\(baselineLog ?? "no baseline log")")
        XCTAssertEqual(proof.appliedOperations.count, 1)
        XCTAssertTrue(try String(contentsOf: sourceURL, encoding: .utf8).contains("public var environment: String? = nil"))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(".swiftassist/transactions/active").path
            )
        )
    }

    func testVerificationCommandsCannotWriteToActiveWorkspace() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let escapedWrite = root.appendingPathComponent("verification-escaped.txt")
        try write(
            """
            // swift-tools-version:6.0
            import Foundation
            import PackageDescription

            _ = try? "escaped".write(
                toFile: "\(escapedWrite.path)",
                atomically: true,
                encoding: .utf8
            )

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
            "public struct Task { public let id: Int }\n",
            to: root.appendingPathComponent("Sources/App/Task.swift")
        )
        try write(
            """
            schema: 1
            format: swiftassist-transformation-policy
            verification:
              build: true
              test: true
              strictSwiftCheck: false
              commandTimeoutSeconds: 120
            """,
            to: root.appendingPathComponent(".swiftassist/transform.yml")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: confined-verification
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: note, type: String?, default: nil, access: public }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/confined-verification/plan.json")
        _ = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: escapedWrite.path))

        let proof = try await TransformationEngine().verifyAndApply(
            planURL: planURL,
            projectRoot: root,
            approvals: ["stored-property-policy"],
            approvalProvenance: ["stored-property-policy": "unit-test"]
        )

        XCTAssertEqual(proof.status, .passed, "\(proof.checks)")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: escapedWrite.path),
            "Verification commands must not write into the active workspace."
        )
    }

    func testStoredPropertyUsesExplicitRepresentationRegistryWithoutNameGuessing() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            "struct Task { let id: Int }\n",
            to: root.appendingPathComponent("Sources/App/Task.swift")
        )
        try write(
            "struct DatabaseRow { let id: Int }\n",
            to: root.appendingPathComponent("Sources/App/DatabaseRow.swift")
        )
        try write(
            """
            schema: 1
            format: swiftassist-representation-registry
            families:
              - id: task
                canonical: { module: App, symbol: Task }
                projections:
                  - { module: App, symbol: DatabaseRow, policy: lossless }
            """,
            to: root.appendingPathComponent(".swiftassist/representations.yml")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: represented-task
            recipe: add-stored-property@1
            target: { symbol: Task }
            property:
              name: title
              type: String
              default: '""'
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/represented-task/plan.json")
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(Set(plan.operations.flatMap(\.affectedSymbols)), [
            "Task", "Task.title", "DatabaseRow", "DatabaseRow.title",
        ])
        XCTAssertEqual(plan.operations.count, 2)
        XCTAssertEqual(plan.operations, plan.operations.sorted { $0.id < $1.id })
        XCTAssertNoThrow(try plan.validateContract())
        XCTAssertTrue(plan.warnings.contains { $0.contains("Representation family 'task'") })
        let contents = try plan.operations.map { operation in
            let hash = try XCTUnwrap(operation.blobSHA256)
            return try String(
                contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
                encoding: .utf8
            )
        }
        XCTAssertTrue(contents.allSatisfy {
            $0.components(separatedBy: "var title: String = \"\"").count - 1 == 1
        })
    }

    func testStoredPropertyDoesNotInferCanonicalFamilyFromProjectionTarget() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            struct Task { let id: Int }
            struct DatabaseRow { let id: Int }
            """ + "\n",
            to: root.appendingPathComponent("Sources/App/Models.swift")
        )
        try write(
            """
            schema: 1
            format: swiftassist-representation-registry
            families:
              - id: task
                canonical: { symbol: Task }
                projections:
                  - { symbol: DatabaseRow, policy: lossless }
            """,
            to: root.appendingPathComponent(".swiftassist/representations.yml")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: projection-only
            recipe: add-stored-property@1
            target: { symbol: DatabaseRow }
            property: { name: title, type: String, default: '\"\"' }
            ownership: in-place
            """,
            to: intentURL
        )

        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("plan.json")
        )

        XCTAssertEqual(plan.operations.flatMap(\.affectedSymbols), ["DatabaseRow", "DatabaseRow.title"])
        XCTAssertFalse(plan.warnings.contains { $0.contains("Representation family") })
    }

    func testStoredPropertyRejectsIntentStringsThatEscapeOneDeclaration() async throws {
        let maliciousPropertyBodies = [
            "  type: |\n    Int = 0\n    var injected: Int\n  default: \"0\"",
            "  type: Int\n  default: |\n    0\n    var injected: Int = 1",
        ]
        for (index, propertyBody) in maliciousPropertyBodies.enumerated() {
            let root = try temporaryProject()
            defer { try? FileManager.default.removeItem(at: root) }
            try write("struct Task {}\n", to: root.appendingPathComponent("Sources/App/Task.swift"))
            let intentURL = root.appendingPathComponent("intent.yml")
            try write(
                """
                schema: 1
                format: swiftassist-transformation-intent
                id: escaped-property-\(index)
                recipe: add-stored-property@1
                target: { symbol: Task }
                property:
                  name: value
                \(propertyBody)
                ownership: in-place
                """,
                to: intentURL
            )

            do {
                _ = try await TransformationEngine().plan(
                    intentURL: intentURL,
                    projectRoot: root,
                    outputPlanURL: root.appendingPathComponent("plan.json")
                )
                XCTFail("Expected declaration-shape validation to reject malicious field \(index)")
            } catch let error as TransformationError {
                guard case .invalidIntent(let detail) = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
                XCTAssertTrue(detail.contains("exactly one stored Swift property declaration"))
            }
        }
    }

    func testCodableEvolutionUsesSyntaxForMultilineDirectConformance() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public struct Task:
                Sendable,
                Codable
            {
                public var id: Int
            }
            """ + "\n",
            to: root.appendingPathComponent("Sources/App/Task.swift")
        )
        let intentURL = try codableEvolutionIntent(in: root)
        let planURL = root.appendingPathComponent(".swiftassist/runs/codable-plan/plan.json")

        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )

        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.operations.flatMap(\.affectedSymbols), ["Task", "Task.note"])
        let hash = try XCTUnwrap(plan.operations.first?.blobSHA256)
        let content = try String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
            encoding: .utf8
        )
        XCTAssertTrue(content.contains("public var note: String?"))
    }

    func testCodableEvolutionRefusesCustomCodingAndSourceShapeInjection() async throws {
        let customRoot = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: customRoot) }
        try write(
            """
            struct Task: Codable {
                var id: Int
                enum CodingKeys: String, CodingKey { case id }
            }
            """ + "\n",
            to: customRoot.appendingPathComponent("Sources/App/Task.swift")
        )
        let customIntent = try codableEvolutionIntent(in: customRoot)
        let (customPlan, _) = try await TransformationEngine().plan(
            intentURL: customIntent,
            projectRoot: customRoot,
            outputPlanURL: customRoot.appendingPathComponent("custom-plan.json")
        )
        XCTAssertEqual(customPlan.assessment, .decisionsRequired)
        XCTAssertEqual(customPlan.decisions.map(\.id), ["coding-keys"])
        XCTAssertTrue(customPlan.operations.isEmpty)

        let injectionRoot = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: injectionRoot) }
        try write(
            "struct Task: Codable { var id: Int }\n",
            to: injectionRoot.appendingPathComponent("Sources/App/Task.swift")
        )
        let injectionIntent = try codableEvolutionIntent(
            in: injectionRoot,
            typeYAML: "|\n      String?\n      var injected: Int?"
        )
        do {
            _ = try await TransformationEngine().plan(
                intentURL: injectionIntent,
                projectRoot: injectionRoot,
                outputPlanURL: injectionRoot.appendingPathComponent("injection-plan.json")
            )
            XCTFail("Expected synthesized declaration shape validation to reject source injection")
        } catch let error as TransformationError {
            guard case .invalidIntent(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(detail.contains("exactly one stored Swift property declaration"))
        }
    }

    func testCodableEvolutionBindsPayloadShapesAndExactExistingDeclaration() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write(
            "struct Task: Codable { let id: Int; public let note: String? }\n",
            to: sourceURL
        )
        let intentURL = try codableEvolutionIntent(in: root)
        let (incompatible, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("incompatible-plan.json")
        )
        XCTAssertEqual(incompatible.assessment, .blocked)
        XCTAssertTrue(incompatible.blockers.contains { $0.contains("exact requested stored declaration") })

        try write(
            "struct Task: Codable { let id: Int; public var note: String? }\n",
            to: sourceURL
        )
        let (satisfied, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("satisfied-plan.json")
        )
        XCTAssertEqual(satisfied.assessment, .automatic)
        XCTAssertTrue(satisfied.operations.isEmpty)

        try write(
            "{\"id\":1,\"note\":\"already-new\"}\n",
            to: root.appendingPathComponent("Tests/AppTests/Fixtures/task-v1.json")
        )
        let (badHistory, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("bad-history-plan.json")
        )
        XCTAssertEqual(badHistory.assessment, .blocked)
        XCTAssertTrue(badHistory.blockers.contains { $0.contains("already contains new key") })
    }

    func testLossyRepresentationRequiresExplicitLossPolicy() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let registryURL = root.appendingPathComponent("representations.yml")
        try write(
            """
            schema: 1
            format: swiftassist-representation-registry
            families:
              - id: task
                canonical: { symbol: Task }
                projections:
                  - { symbol: Summary, policy: lossy }
            """,
            to: registryURL
        )
        XCTAssertThrowsError(try RepresentationRegistry.load(from: registryURL))
    }

    func testStalePlanIsRejectedBeforePublication() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write("struct Task { let id: Int }\n", to: sourceURL)
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: stale-task
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: String, default: '\"\"' }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/stale-task/plan.json")
        _ = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        try write("struct Task { let id: Int; let changed: Bool }\n", to: sourceURL)
        do {
            _ = try await TransformationEngine().verifyAndApply(
                planURL: planURL,
                projectRoot: root,
                approvals: ["stored-property-policy"],
                approvalProvenance: [:]
            )
            XCTFail("Expected stale workspace rejection")
        } catch let error as TransformationError {
            XCTAssertEqual(error, .staleWorkspace)
        }
        XCTAssertFalse(try String(contentsOf: sourceURL, encoding: .utf8).contains("var title"))
    }

    func testTestDoubleRecipeGeneratesManagedActorIntoTestsOnly() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public protocol Loader: Sendable {
                func load(id: Int) async throws -> String
                func reset() async
            }
            """ + "\n",
            to: root.appendingPathComponent("Sources/App/Loader.swift")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: loader-double
            recipe: derive-test-double@1
            target: { symbol: Loader }
            testDouble: { name: LoaderTestDouble }
            output: Tests/AppTests/Generated/LoaderTestDouble.swift
            ownership: managed
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/loader-double/plan.json")
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.changeContract, .managedGeneration)
        let hash = try XCTUnwrap(plan.operations.first?.blobSHA256)
        let generated = try String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
            encoding: .utf8
        )
        XCTAssertTrue(generated.contains("public actor LoaderTestDouble: Loader"))
        XCTAssertTrue(generated.contains("invocationCounts"))
        XCTAssertTrue(generated.contains("try await loadHandler(id)"))
    }

    func testTestDoubleRejectsProtocolShapesItCannotReproduceExactly() async throws {
        let protocolSources = [
            "protocol Loader { func load() async }",
            "public protocol Parent { func inherited() async }\npublic protocol Loader: Parent { func load() async }",
            "public protocol Loader { init(); func load() async }",
            "public protocol Loader { static func load() async }",
            "public protocol Loader { func load() async throws(any Error) }",
            "public protocol Loader { func load() async -> Self }",
            "public protocol Loader { func load(value _: Int) async }",
        ]
        for (index, source) in protocolSources.enumerated() {
            let root = try temporaryProject()
            defer { try? FileManager.default.removeItem(at: root) }
            try write(
                source + "\n",
                to: root.appendingPathComponent("Sources/App/Loader.swift")
            )
            let intentURL = root.appendingPathComponent("intent.yml")
            try write(
                """
                schema: 1
                format: swiftassist-transformation-intent
                id: unsupported-loader-\(index)
                recipe: derive-test-double@1
                target: { symbol: Loader }
                testDouble: { name: LoaderDouble }
                output: Tests/AppTests/Generated/LoaderDouble.swift
                ownership: managed
                """,
                to: intentURL
            )

            let (plan, _) = try await TransformationEngine().plan(
                intentURL: intentURL,
                projectRoot: root,
                outputPlanURL: root.appendingPathComponent("plan.json")
            )
            XCTAssertEqual(plan.assessment, .blocked, "shape \(index)")
            XCTAssertTrue(plan.operations.isEmpty, "shape \(index)")
            XCTAssertFalse(plan.blockers.isEmpty, "shape \(index)")
        }
    }

    func testEnumRecipeRequestsDecisionInsteadOfGuessingSwitchPolicy() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            enum Status { case active }
            func label(_ status: Status) -> String {
                switch status { case .active: "Active" }
            }
            """,
            to: root.appendingPathComponent("Sources/App/Status.swift")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: status-archived
            recipe: add-enum-case@1
            target: { symbol: Status }
            enumCase: { name: archived }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/status-archived/plan.json")
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.assessment, .decisionsRequired)
        XCTAssertEqual(plan.decisions.map(\.id), ["unproven-switch-completeness"])
        XCTAssertTrue(plan.operations.isEmpty)
    }

    func testEnumRecipeBindsExistingCaseToExactTargetAndAssociatedValueShape() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Status.swift")
        try write(
            """
            enum Status { case active }
            enum OtherStatus { case archived(value: Int) }
            """ + "\n",
            to: sourceURL
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: status-archived
            recipe: add-enum-case@1
            target: { symbol: Status }
            enumCase:
              name: archived
              associatedValues: ['value: Int']
            switchPolicy: { unprovenCompleteness: review }
            ownership: in-place
            """,
            to: intentURL
        )

        let planURL = root.appendingPathComponent(".swiftassist/runs/status-archived/plan.json")
        let (addition, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(addition.assessment, .review)
        let hash = try XCTUnwrap(addition.operations.first?.blobSHA256)
        let content = try String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
            encoding: .utf8
        )
        XCTAssertTrue(content.contains("case archived(value: Int)"))

        try write(
            """
            enum Status { case active; case archived(String) }
            enum OtherStatus { case archived(value: Int) }
            """ + "\n",
            to: sourceURL
        )
        let (mismatch, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("mismatch-plan.json")
        )
        XCTAssertEqual(mismatch.assessment, .blocked)
        XCTAssertTrue(mismatch.operations.isEmpty)
        XCTAssertTrue(mismatch.blockers.contains { $0.contains("associated-value shape") })

        try write(
            """
            enum Status { case active; case archived(value: Int) }
            enum OtherStatus { case archived(value: Int) }
            """ + "\n",
            to: sourceURL
        )
        let (satisfied, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("satisfied-plan.json")
        )
        XCTAssertEqual(satisfied.assessment, .automatic)
        XCTAssertTrue(satisfied.operations.isEmpty)
    }

    func testEnumRecipeRejectsAssociatedValueSourceShapeInjection() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            "enum Status { case active }\n",
            to: root.appendingPathComponent("Sources/App/Status.swift")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: escaped-enum-case
            recipe: add-enum-case@1
            target: { symbol: Status }
            enumCase:
              name: archived
              associatedValues:
                - |
                  Int)
                  case injected
            switchPolicy: { unprovenCompleteness: review }
            ownership: in-place
            """,
            to: intentURL
        )

        do {
            _ = try await TransformationEngine().plan(
                intentURL: intentURL,
                projectRoot: root,
                outputPlanURL: root.appendingPathComponent("plan.json")
            )
            XCTFail("Expected declaration-shape validation to reject associated-value injection")
        } catch let error as TransformationError {
            guard case .invalidIntent(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(detail.contains("exactly one Swift enum-case declaration"))
        }
    }

    func testRecipeRejectsEscapingOutputPath() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Item: Sendable {}\n", to: root.appendingPathComponent("Sources/App/Item.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: unsafe-repository
            recipe: actor-backed-repository@1
            repository: { name: ItemRepository, entity: Item, identifier: Int }
            output: ../Escaped.swift
            ownership: managed
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/unsafe/plan.json")
        do {
            _ = try await TransformationEngine().plan(
                intentURL: intentURL,
                projectRoot: root,
                outputPlanURL: planURL
            )
            XCTFail("Expected unsafe path rejection")
        } catch let error as TransformationError {
            XCTAssertEqual(error, .unsafePath("../Escaped.swift"))
        }
    }

    func testAtomicTransactionRollsBackWhenPublicationFailsMidCampaign() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("not a directory", to: root.appendingPathComponent("Sources/blocker"))
        let planURL = root.appendingPathComponent("bundle/plan.json")
        let store = TransformationContentStore(planURL: planURL)
        try store.prepare()
        let firstHash = try store.writeBlob("struct First {}\n")
        let secondHash = try store.writeBlob("struct Second {}\n")
        let operations = [
            TransformationOperation(
                id: "first", kind: .create, path: "Sources/First.swift",
                expectedSHA256: nil, outputSHA256: firstHash,
                blobSHA256: firstHash, affectedSymbols: ["First"]
            ),
            TransformationOperation(
                id: "second", kind: .create, path: "Sources/blocker/Second.swift",
                expectedSHA256: nil, outputSHA256: secondHash,
                blobSHA256: secondHash, affectedSymbols: ["Second"]
            ),
        ]
        let plan = transactionFixturePlan(root: root, operations: operations)

        XCTAssertThrowsError(
            try AtomicWorkspaceTransaction.commit(
                plan: plan,
                contentStore: store,
                projectRoot: root
            )
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/First.swift").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".swiftassist/transactions/active").path))
    }

    func testRecoveryRestoresHashBoundBackupFromInterruptedJournal() throws {
        let root = try temporaryProject()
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
                "operationID": "replace-value",
                "path": "Sources/Value.swift",
                "existed": true,
                "originalSHA256": SHA256Digest.hexDigest(original),
                "backupFile": "0.source",
                "permissions": 420,
            ]],
        ]
        let journalData = try JSONSerialization.data(withJSONObject: journal, options: [.sortedKeys])
        try journalData.write(to: journalRoot.appendingPathComponent("journal.json"))

        XCTAssertTrue(try TransformationEngine().recover(projectRoot: root))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testRecoveryDiscardsPreparedJournalWithoutDeletingSubsequentWork() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sources/New.swift")
        let journalRoot = try writeTransactionJournal(
            status: "prepared",
            entries: [[
                "operationID": "create-new",
                "path": "Sources/New.swift",
                "existed": false,
            ]],
            in: root
        )
        try write("struct SubsequentWork {}\n", to: source)

        XCTAssertTrue(try TransformationEngine().recover(projectRoot: root))
        XCTAssertEqual(
            try String(contentsOf: source, encoding: .utf8),
            "struct SubsequentWork {}\n"
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testRecoveryKeepsCompletedPublicationAndDiscardsJournal() throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Sources/Value.swift")
        let original = Data("struct Value {}\n".utf8)
        let published = Data("struct Value { let published: Bool }\n".utf8)
        try write(String(decoding: published, as: UTF8.self), to: source)
        let journalRoot = try writeTransactionJournal(
            status: "complete",
            entries: [[
                "operationID": "replace-value",
                "path": "Sources/Value.swift",
                "existed": true,
                "originalSHA256": SHA256Digest.hexDigest(original),
                "backupFile": "0.source",
                "permissions": 420,
            ]],
            backups: ["0.source": original],
            in: root
        )

        XCTAssertTrue(try TransformationEngine().recover(projectRoot: root))
        XCTAssertEqual(try Data(contentsOf: source), published)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalRoot.path))
    }

    func testTransactionRejectsSymlinkParentEscape() throws {
        let root = try temporaryProject()
        let outside = try temporaryProject()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Sources/Escape"),
            withDestinationURL: outside
        )
        XCTAssertThrowsError(
            try AtomicWorkspaceTransaction.containedURL(
                "Sources/Escape/Value.swift",
                root: root,
                allowMissing: true
            )
        )
    }

    func testPlansAreByteDeterministicAcrossOutputBundles() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Model {}\n", to: root.appendingPathComponent("Sources/App/Model.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: deterministic-model
            recipe: add-stored-property@1
            target: { symbol: Model }
            property: { name: value, type: Int, default: "0" }
            ownership: in-place
            """,
            to: intentURL
        )
        let firstURL = root.appendingPathComponent("plans/first/plan.json")
        let secondURL = root.appendingPathComponent("plans/second/plan.json")
        let engine = TransformationEngine()
        let (first, _) = try await engine.plan(intentURL: intentURL, projectRoot: root, outputPlanURL: firstURL)
        let (second, _) = try await engine.plan(intentURL: intentURL, projectRoot: root, outputPlanURL: secondURL)
        XCTAssertEqual(try engine.canonicalPlanSHA256(first), try engine.canonicalPlanSHA256(second))
        XCTAssertEqual(try Data(contentsOf: firstURL), try Data(contentsOf: secondURL))
    }

    func testTamperedBlobIsRejectedBeforeShadowVerification() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Model {}\n", to: root.appendingPathComponent("Sources/App/Model.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: tampered-model
            recipe: add-stored-property@1
            target: { symbol: Model }
            property: { name: value, type: Int, default: "0" }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/tampered-model/plan.json")
        let (plan, _) = try await TransformationEngine().plan(intentURL: intentURL, projectRoot: root, outputPlanURL: planURL)
        let hash = try XCTUnwrap(plan.operations.first?.blobSHA256)
        try write("tampered", to: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"))
        do {
            _ = try await TransformationEngine().verifyAndApply(
                planURL: planURL,
                projectRoot: root,
                approvals: ["stored-property-policy"],
                approvalProvenance: [:]
            )
            XCTFail("Expected blob tampering rejection")
        } catch let error as TransformationError {
            XCTAssertEqual(error, .tamperedBlob(hash))
        }
    }

    func testStateMachineRecipeValidatesReachabilityAndGeneratesDecisionTable() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Anchor {}\n", to: root.appendingPathComponent("Sources/App/Anchor.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: sync-machine
            recipe: state-machine@1
            stateMachine: { name: SyncMachine, initial: idle }
            states: [idle, running, complete]
            events: [start, finish, reset]
            transitions:
              - { from: idle, event: start, to: running }
              - { from: running, event: finish, to: complete }
              - { from: complete, event: reset, to: idle }
            output: Sources/Generated/SwiftAssist/SyncMachine.swift
            ownership: managed
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/sync-machine/plan.json")
        let (plan, _) = try await TransformationEngine().plan(intentURL: intentURL, projectRoot: root, outputPlanURL: planURL)
        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.operations.count, 1)
        let hash = try XCTUnwrap(plan.operations.first?.blobSHA256)
        let content = try String(
            contentsOf: planURL.deletingLastPathComponent().appendingPathComponent("blobs/\(hash)"),
            encoding: .utf8
        )
        XCTAssertTrue(content.contains("case (.idle, .start):"))
        XCTAssertTrue(content.contains("throw InvalidTransition"))
        XCTAssertFalse(Parser.parse(source: content).hasError)
    }

    func testBuiltInRecipeSchemasRejectUnknownIntentKeys() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("struct Task {}\n", to: root.appendingPathComponent("Sources/App/Task.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: strict-property
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: String, default: '""' }
            unknownChoice: silently-ignored-before-strict-schemas
            ownership: in-place
            """,
            to: intentURL
        )
        do {
            _ = try await TransformationEngine().plan(
                intentURL: intentURL,
                projectRoot: root,
                outputPlanURL: root.appendingPathComponent("plan.json")
            )
            XCTFail("Expected unknown intent key rejection")
        } catch let error as TransformationError {
            guard case .invalidIntent(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(detail.contains("unknown intent key"))
        }
    }

    func testStoredPropertyRequiresExactExistingDeclarationForSatisfaction() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write("struct Task { var title: Int = 0 }\n", to: sourceURL)
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: exact-property
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: String, default: '""' }
            ownership: in-place
            """,
            to: intentURL
        )
        let (blocked, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("blocked/plan.json")
        )
        XCTAssertEqual(blocked.assessment, .blocked)
        XCTAssertTrue(blocked.operations.isEmpty)
        XCTAssertTrue(blocked.blockers.contains { $0.contains("does not exactly match") })

        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: exact-property
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: Int, default: "0" }
            ownership: in-place
            """,
            to: intentURL
        )
        let (satisfied, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("satisfied/plan.json")
        )
        XCTAssertEqual(satisfied.assessment, .automatic)
        XCTAssertTrue(satisfied.operations.isEmpty)
    }

    func testTestDoubleRejectsOverloadedRequirementNames() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public protocol Loader: Sendable {
                func load(id: Int) async -> String
                func load(name: String) async -> String
            }
            """ + "\n",
            to: root.appendingPathComponent("Sources/App/Loader.swift")
        )
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: overloaded-loader
            recipe: derive-test-double@1
            target: { symbol: Loader }
            testDouble: { name: LoaderDouble }
            output: Tests/AppTests/Generated/LoaderDouble.swift
            ownership: managed
            """,
            to: intentURL
        )
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("plan.json")
        )
        XCTAssertEqual(plan.assessment, .blocked)
        XCTAssertTrue(plan.operations.isEmpty)
        XCTAssertTrue(plan.blockers.contains { $0.contains("unique function names") })
    }

    func testManagedRepositoryDetectsExactDriftAndSourceRoleViolations() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("public struct Item: Sendable {}\n", to: root.appendingPathComponent("Sources/App/Item.swift"))
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: item-repository
            recipe: actor-backed-repository@1
            repository: { name: ItemRepository, entity: Item, identifier: Int }
            output: Sources/App/ItemRepository.swift
            ownership: managed
            """,
            to: intentURL
        )
        let firstPlanURL = root.appendingPathComponent("first/plan.json")
        let (first, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: firstPlanURL
        )
        let blob = try XCTUnwrap(first.operations.first?.blobSHA256)
        let generated = try String(
            contentsOf: firstPlanURL.deletingLastPathComponent().appendingPathComponent("blobs/\(blob)"),
            encoding: .utf8
        )
        try write(generated + "// manual drift\n", to: root.appendingPathComponent("Sources/App/ItemRepository.swift"))

        let (drift, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("drift/plan.json")
        )
        XCTAssertEqual(drift.operations.map(\.kind), [.replace])
        XCTAssertEqual(drift.approvals.map(\.id), ["managed-repository-regeneration"])

        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: invalid-test-repository
            recipe: actor-backed-repository@1
            repository: { name: TestRepository, entity: Item, identifier: Int }
            output: Tests/AppTests/TestRepository.swift
            ownership: managed
            """,
            to: intentURL
        )
        let (roleBlocked, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: root.appendingPathComponent("role/plan.json")
        )
        XCTAssertEqual(roleBlocked.assessment, .blocked)
        XCTAssertTrue(roleBlocked.operations.isEmpty)
        XCTAssertTrue(roleBlocked.blockers.contains { $0.contains("source role 'test'") })
    }

    func testGeneratedTransformationReferenceMatchesExecutableRegistry() throws {
        let reference = try String(
            contentsOf: repositoryRoot()
                .appendingPathComponent("Documentation/TransformationReference.generated.md"),
            encoding: .utf8
        )
        XCTAssertEqual(reference, TransformationRegistry.builtIn.markdownReference)
    }

    func testMatchedAgentBenchmarkComparisonEnforcesAdoptionGates() throws {
        let digest = String(repeating: "a", count: 64)
        let baseline = AgentBenchmarkRun(
            pairID: "property-impact-001",
            taskID: "property-impact",
            method: .baseline,
            sourceSnapshotSHA256: digest,
            model: "fixture-model",
            reasoningSetting: "high",
            metrics: benchmarkMetrics(tokens: 1_000, visibleBytes: 10_000, repairTurns: 4)
        )
        let assisted = AgentBenchmarkRun(
            pairID: "property-impact-001",
            taskID: "property-impact",
            method: .swiftAssist,
            sourceSnapshotSHA256: digest,
            model: "fixture-model",
            reasoningSetting: "high",
            metrics: benchmarkMetrics(tokens: 600, visibleBytes: 6_000, repairTurns: 2)
        )

        let comparison = try AgentBenchmarkComparator.compare(
            baseline: baseline,
            assisted: assisted
        )
        XCTAssertTrue(comparison.passed)
        XCTAssertEqual(comparison.totalTokenReductionPercent, 40, accuracy: 0.001)
        XCTAssertEqual(comparison.visibleByteReductionPercent, 40, accuracy: 0.001)
        XCTAssertEqual(comparison.compileRepairTurnReductionPercent, 50, accuracy: 0.001)
    }

    func testSemanticOperationsRequireAndExecuteBoundRecipeVerifier() async throws {
        let root = try temporaryProject(withPackage: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try write("public struct Existing {}\n", to: root.appendingPathComponent("Sources/Existing.swift"))
        let intent = root.appendingPathComponent("intent.yml")
        try write("""
        schema: 1
        format: swiftassist-transformation-intent
        id: semantic-fixture
        recipe: unsafe-refactor-fixture@1
        """, to: intent)

        let unboundRegistry = try TransformationRegistry(recipes: [
            SemanticVerifierFixtureRecipe(boundVerifier: false),
        ])
        let unboundPlanURL = root.appendingPathComponent("unbound/plan.json")
        let (unbound, _) = try await TransformationEngine(registry: unboundRegistry).plan(
            intentURL: intent,
            projectRoot: root,
            outputPlanURL: unboundPlanURL
        )
        XCTAssertEqual(unbound.assessment, .blocked)
        XCTAssertTrue(unbound.operations.isEmpty)
        XCTAssertTrue(unbound.blockers.contains { $0.contains("without a bound recipe verifier") })

        let boundRegistry = try TransformationRegistry(recipes: [
            SemanticVerifierFixtureRecipe(boundVerifier: true),
        ])
        let boundPlanURL = root.appendingPathComponent("bound/plan.json")
        let (bound, _) = try await TransformationEngine(registry: boundRegistry).plan(
            intentURL: intent,
            projectRoot: root,
            outputPlanURL: boundPlanURL
        )
        XCTAssertEqual(bound.assessment, .review)
        XCTAssertEqual(bound.operations.count, 1)
        let proof = try await TransformationEngine(registry: boundRegistry).verifyAndApply(
            planURL: boundPlanURL,
            projectRoot: root,
            approvals: [],
            approvalProvenance: [:]
        )
        XCTAssertEqual(proof.status, .failed)
        XCTAssertEqual(
            proof.checks.first(where: { $0.name == "fixture-required-verifier" })?.status,
            .failed
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/New.swift").path)
        )
    }

    private func temporaryProject(withPackage: Bool = true) throws -> URL {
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

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func codableEvolutionIntent(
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

    private func benchmarkMetrics(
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

    private func transactionFixturePlan(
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

    private func writeTransactionJournal(
        status: String,
        entries: [[String: Any]],
        backups: [String: Data] = [:],
        in root: URL
    ) throws -> URL {
        let journalRoot = root.appendingPathComponent(".swiftassist/transactions/active")
        let backupRoot = journalRoot.appendingPathComponent("backups")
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

    private func write(_ value: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try value.write(to: url, atomically: true, encoding: .utf8)
    }
}

private struct FixtureTransformationRecipe: TransformationRecipe {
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

private struct SemanticVerifierFixtureRecipe: TransformationRecipe {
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
