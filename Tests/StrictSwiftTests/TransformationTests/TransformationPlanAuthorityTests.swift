import Foundation
import XCTest
@testable import SwiftAssistCore

final class TransformationPlanAuthorityTests: XCTestCase {
    func testContractRejectsDuplicateAuthorityRequirementIDs() throws {
        let duplicateDecisions = makePlan(
            decisions: [
                .init(id: "policy-choice", prompt: "Choose.", allowedValues: ["one"], impact: "Impact."),
                .init(id: "policy-choice", prompt: "Choose again.", allowedValues: ["two"], impact: "Impact."),
            ]
        )
        XCTAssertThrowsError(try duplicateDecisions.validateContract()) { error in
            XCTAssertEqual(
                error as? TransformationError,
                .invalidPlan("decision IDs are invalid, duplicated, or unsorted")
            )
        }

        let duplicateApprovals = makePlan(
            approvals: [
                .init(id: "policy-approval", reason: "First."),
                .init(id: "policy-approval", reason: "Second."),
            ]
        )
        XCTAssertThrowsError(try duplicateApprovals.validateContract()) { error in
            XCTAssertEqual(
                error as? TransformationError,
                .invalidPlan("approval IDs are invalid, duplicated, or unsorted")
            )
        }
    }

    func testApplyRejectsPlanWithRemovedApprovalRequirement() async throws {
        let root = try temporaryProject()
        defer { try? FileManager.default.removeItem(at: root) }
        let sourceURL = root.appendingPathComponent("Sources/App/Task.swift")
        try write("public struct Task { public let id: Int }\n", to: sourceURL)
        let intentURL = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: approval-binding
            recipe: add-stored-property@1
            target: { symbol: Task }
            property: { name: title, type: String, default: '\"\"', access: public }
            ownership: in-place
            """,
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/approval-binding/plan.json")
        let engine = TransformationEngine()
        let (plan, _) = try await engine.plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.approvals.map(\.id), ["stored-property-policy"])

        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: planURL)) as? [String: Any]
        )
        object["approvals"] = []
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            .write(to: planURL, options: .atomic)

        do {
            _ = try await engine.verifyAndApply(
                planURL: planURL,
                projectRoot: root,
                approvals: [],
                approvalProvenance: [:]
            )
            XCTFail("Expected apply-time plan recreation to reject removed approval authority")
        } catch let error as TransformationError {
            XCTAssertEqual(
                error,
                .invalidPlan("saved plan authority does not match a fresh deterministic planning pass")
            )
        }
        XCTAssertFalse(try String(contentsOf: sourceURL, encoding: .utf8).contains("var title"))
    }

    private func makePlan(
        decisions: [TransformationDecisionRequest] = [],
        approvals: [TransformationApprovalRequirement] = []
    ) -> TransformationPlan {
        TransformationPlan(
            toolVersion: "test",
            recipe: "fixture@1",
            recipeRegistrySHA256: String(repeating: "a", count: 64),
            intentID: "fixture",
            intentSHA256: String(repeating: "b", count: 64),
            projectRootSHA256: String(repeating: "c", count: 64),
            sourceSnapshotSHA256: String(repeating: "d", count: 64),
            topologySHA256: String(repeating: "e", count: 64),
            sources: [],
            assessment: .review,
            changeContract: .additive,
            ownership: .inPlace,
            operations: [],
            decisions: decisions,
            approvals: approvals,
            manualExtensionPoints: [],
            warnings: [],
            blockers: [],
            budgets: ArchitectureBudgets(),
            metrics: .init(
                filesCreated: 0,
                filesReplaced: 0,
                filesDeleted: 0,
                generatedLines: 0,
                generatedBytes: 0,
                typesIntroduced: 0,
                protocolsIntroduced: 0,
                intentBytes: 1
            )
        )
    }

    private func temporaryProject() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-plan-authority-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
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
        return root
    }

    private func write(_ value: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try value.write(to: url, atomically: true, encoding: .utf8)
    }
}
