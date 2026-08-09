import XCTest
@testable import SwiftAssistCore

extension TransformationEngineTests {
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

    func testWorkspaceIndexPreservesDeclarationHeaderMetadata() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public protocol Loadable {}
            public struct Service: Loadable {
                public var count: Int = 0
                public func load(from id: Int) async throws -> String { String(id) }
            }
            """,
            to: root.appendingPathComponent("Sources/App/Service.swift")
        )

        let snapshot = try await WorkspaceLoader().load(projectRoot: root)
        let service = try XCTUnwrap(snapshot.index.declarations.first {
            $0.kind == .struct && $0.name == "Service"
        })
        let count = try XCTUnwrap(snapshot.index.declarations.first {
            $0.kind == .variable && $0.name == "count"
        })
        let load = try XCTUnwrap(snapshot.index.declarations.first {
            $0.kind == .function && $0.name == "load"
        })

        XCTAssertEqual(service.inheritedTypeSpellings, ["Loadable"])
        XCTAssertTrue(count.isMutable)
        XCTAssertEqual(count.returnTypeSpelling, "Int")
        XCTAssertEqual(load.argumentLabels, ["from"])
        XCTAssertTrue(load.isAsync)
        XCTAssertTrue(load.isThrowing)
        XCTAssertEqual(load.returnTypeSpelling, "String")
        XCTAssertEqual(
            load.signature,
            "public func load(from id: Int) async throws -> String"
        )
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
        XCTAssertEqual(context.schemaVersion, 3)
        XCTAssertEqual(context.declaration?.name, "Item")
        XCTAssertFalse(context.excerpts.isEmpty)
        XCTAssertEqual(
            context.recipeCandidates.map(\.id),
            ["add-stored-property", "evolve-codable-model"]
        )
    }

    func testImpactAndContextTreatNegativeItemLimitAsZeroWithoutLosingCounts() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(
            """
            public struct Item {}
            public func makeItem() -> Item { Item() }
            """,
            to: root.appendingPathComponent("Sources/App/Item.swift")
        )
        let snapshot = try await WorkspaceLoader().load(projectRoot: root)

        let impact = ImpactAnalyzer().inspect(
            subject: "Item",
            in: snapshot,
            maximumItemsPerGroup: -1
        )
        XCTAssertTrue(impact.groups.contains { $0.count > 0 })
        XCTAssertTrue(impact.groups.allSatisfy(\.items.isEmpty))
        XCTAssertTrue(impact.truncated)

        let context = ContextAnalyzer().inspect(
            subject: "Item",
            in: snapshot,
            maximumItemsPerGroup: -1
        )
        XCTAssertEqual(context.impact.groups.map(\.count), impact.groups.map(\.count))
        XCTAssertTrue(context.impact.groups.allSatisfy(\.items.isEmpty))
        XCTAssertTrue(context.truncated)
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

}
