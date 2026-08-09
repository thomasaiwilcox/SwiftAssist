import XCTest
@testable import SwiftAssistCore

extension TransformationEngineTests {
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

}
