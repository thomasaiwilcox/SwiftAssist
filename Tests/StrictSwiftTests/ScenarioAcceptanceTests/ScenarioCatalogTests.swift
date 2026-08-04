import XCTest
@testable import SwiftAssistCore

final class ScenarioCatalogTests: XCTestCase {
    func testCatalogRejectsImplementedScenarioBackedOnlyByProposedRecipe() throws {
        let descriptor = EngineeringScenarioDescriptor(
            id: "future-recipe",
            proposalReference: "SA-SCENARIO-99",
            title: "Future recipe",
            summary: "A recipe that has not been installed.",
            availability: .implemented,
            execution: .documentationOnly,
            kind: .proposedRecipe,
            proposedRecipe: "future-recipe@1",
            transformationClass: .explicitPolicy,
            changeContract: .additive,
            ownership: [.inPlace]
        )

        XCTAssertThrowsError(try EngineeringScenarioCatalog(descriptors: [descriptor])) { error in
            XCTAssertTrue(error.localizedDescription.contains("cannot be implemented"))
        }
    }

    func testBuiltInCatalogHasStableEngineeringAndOwnershipMemoryReferences() throws {
        let catalog = EngineeringScenarioCatalog.builtIn
        XCTAssertEqual(catalog.descriptors.count, 41)
        let references = Set(catalog.descriptors.map(\.proposalReference))
        XCTAssertEqual(
            references.filter { $0.hasPrefix("SA-SCENARIO-") },
            Set((1...21).map { String(format: "SA-SCENARIO-%02d", $0) })
        )
        XCTAssertEqual(
            references.filter { $0.hasPrefix("SA-MEM-") },
            Set((1...20).map { String(format: "SA-MEM-%02d", $0) })
        )

        for descriptor in catalog.descriptors {
            switch descriptor.kind {
            case .recipe:
                XCTAssertNotNil(descriptor.recipe)
                XCTAssertNotNil(
                    descriptor.recipe.flatMap { TransformationRegistry.builtIn.descriptor(for: $0) },
                    "\(descriptor.proposalReference) must resolve to an installed recipe"
                )
            case .proposedRecipe:
                XCTAssertNil(descriptor.recipe)
                XCTAssertNotNil(descriptor.proposedRecipe)
                XCTAssertEqual(descriptor.execution, .documentationOnly)
                XCTAssertNil(
                    descriptor.proposedRecipe.flatMap { TransformationRegistry.builtIn.descriptor(for: $0) },
                    "\(descriptor.proposalReference) must not imply executable recipe authority"
                )
            case .platform:
                XCTAssertNil(descriptor.recipe)
                XCTAssertNil(descriptor.proposedRecipe)
                XCTAssertEqual(descriptor.execution, .platform)
            }
        }
    }

    func testOwnershipMemoryScenariosCarryPositiveNegativeAndRefusalContracts() {
        let scenarios = EngineeringScenarioCatalog.builtIn.descriptors.filter {
            $0.proposalReference.hasPrefix("SA-MEM-")
        }
        XCTAssertEqual(scenarios.count, 20)
        for scenario in scenarios {
            XCTAssertEqual(scenario.kind, .platform, scenario.proposalReference)
            XCTAssertEqual(scenario.execution, .platform, scenario.proposalReference)
            XCTAssertEqual(Set(scenario.variants.map(\.id)), Set(["positive", "negative", "refusal"]))
            XCTAssertFalse(scenario.proves.isEmpty, scenario.proposalReference)
        }
    }

    func testNoSemanticJudgementScenarioAllowsAutomaticAssessment() {
        let semantic = EngineeringScenarioCatalog.builtIn.descriptors.filter {
            $0.transformationClass == .semanticJudgement
        }
        XCTAssertFalse(semantic.isEmpty)
        XCTAssertTrue(semantic.allSatisfy { !$0.allowedAssessments.contains(.automatic) })
    }

    func testGeneratedScenarioReferenceMatchesExecutableCatalog() throws {
        let repositoryRoot = repositoryRoot()
        let reference = repositoryRoot.appendingPathComponent(
            "Documentation/ScenarioReference.generated.md"
        )
        XCTAssertEqual(
            try String(contentsOf: reference, encoding: .utf8),
            EngineeringScenarioCatalog.builtIn.markdownReference
        )
    }

    func testAcceptanceCatalogExactlyCoversAllDescriptors() throws {
        let catalogURL = repositoryRoot().appendingPathComponent(
            "Acceptance/Scenarios/catalog.yml"
        )
        let manifest = try ScenarioCatalogManifest.load(from: catalogURL)
        let scenarios = try manifest.loadAndValidateScenarios(
            catalogURL: catalogURL,
            against: .builtIn
        )
        XCTAssertEqual(scenarios.count, 41)
        XCTAssertEqual(
            Set(scenarios.map(\.proposalReference)),
            Set(EngineeringScenarioCatalog.builtIn.descriptors.map(\.proposalReference))
        )
        let acceptanceRoot = catalogURL.deletingLastPathComponent()
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: repositoryRoot().appendingPathComponent(manifest.proposal).path
            )
        )
        for relativeManifest in manifest.scenarios {
            let directory = acceptanceRoot.appendingPathComponent(relativeManifest)
                .deletingLastPathComponent()
            let scenario = try ScenarioManifest.load(
                from: acceptanceRoot.appendingPathComponent(relativeManifest)
            )
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: directory.appendingPathComponent("README.md").path),
                "\(scenario.proposalReference) is missing README.md"
            )
            for relative in ([scenario.fixture].compactMap { $0 } + scenario.variants.flatMap {
                [$0.intent, $0.expected, $0.overlay].compactMap { $0 }
            }) {
                XCTAssertTrue(
                    FileManager.default.fileExists(atPath: directory.appendingPathComponent(relative).path),
                    "\(scenario.proposalReference) is missing \(relative)"
                )
            }
        }
    }

    func testManifestStrictlyMatchesExecutableDescriptor() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifestURL = root.appendingPathComponent("scenario.yml")
        try write(
            """
            schema: 1
            format: swiftassist-acceptance-scenario
            id: add-stored-property
            proposalReference: SA-SCENARIO-01
            availability: implemented
            execution: plan-apply
            kind: recipe
            recipe: add-stored-property@1
            variants:
              - id: incompatible-existing-property
                intent: Intent/incompatible-existing-property.yml
                expected: Expected/incompatible-existing-property.plan.json
              - id: lossless-success
                intent: Intent/lossless-success.yml
                expected: Expected/lossless-success.plan.json
              - id: missing-default
                intent: Intent/missing-default.yml
                expected: Expected/missing-default.plan.json
              - id: protected-target
                intent: Intent/protected-target.yml
                expected: Expected/protected-target.plan.json
            admissionGates: [SA-GATE-STRICT-INTENT]
            """,
            to: manifestURL
        )
        let manifest = try ScenarioManifest.load(from: manifestURL)
        let descriptor = try XCTUnwrap(
            EngineeringScenarioCatalog.builtIn.descriptor(for: "SA-SCENARIO-01")
        )
        XCTAssertNoThrow(try manifest.validate(against: descriptor))
    }

    func testManifestRejectsUnknownKeysAndAcceptsReadOnlyEvidenceMilestones() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let unknownURL = root.appendingPathComponent("unknown.yml")
        try write(
            """
            schema: 1
            format: swiftassist-acceptance-scenario
            id: add-stored-property
            proposalReference: SA-SCENARIO-01
            availability: implemented
            execution: plan-apply
            kind: recipe
            recipe: add-stored-property@1
            misspelledRecipe: ignored-is-unsafe
            """,
            to: unknownURL
        )
        XCTAssertThrowsError(try ScenarioManifest.load(from: unknownURL)) { error in
            XCTAssertTrue(error.localizedDescription.contains("unknown scenario key"))
        }

        let roadmapURL = root.appendingPathComponent("roadmap.yml")
        try write(
            """
            schema: 1
            format: swiftassist-acceptance-scenario
            id: migrate-callback-to-async
            proposalReference: SA-SCENARIO-09
            availability: evidence-milestone
            execution: plan-only
            kind: recipe
            recipe: migrate-callback-to-async@1
            fixture: Fixture
            variants:
              - id: complete-packet
                intent: Intent/complete-packet.yml
                expected: Expected/complete-packet.plan.json
              - id: decision-packet
                intent: Intent/decision-packet.yml
                expected: Expected/decision-packet.plan.json
            admissionGates:
              - SA-GATE-STRICT-INTENT
              - SA-GATE-COMPILER-IDENTITY
              - SA-GATE-RECIPE-VERIFIER
              - SA-GATE-CANCELLATION
            """,
            to: roadmapURL
        )
        let roadmap = try ScenarioManifest.load(from: roadmapURL)
        let descriptor = try XCTUnwrap(
            EngineeringScenarioCatalog.builtIn.descriptor(for: "SA-SCENARIO-09")
        )
        XCTAssertNoThrow(try roadmap.validate(against: descriptor))
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-scenario-catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func write(_ value: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try value.write(to: url, atomically: true, encoding: .utf8)
    }
}
