import Foundation
import XCTest
@testable import SwiftAssistCore

final class OpportunityEvidenceResolverTests: XCTestCase {
    func testExternalEvidenceIsImportedIntoContentAddressedStorage() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let external = fixture.root.appendingPathComponent("external-review.json")
        try Data(contentsOf: fixture.candidate.appendingPathComponent(reviewPath))
            .write(to: external, options: .atomic)
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let observation = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-EXTERNAL-EVIDENCE",
            review: external.path,
            rationale: "The external review is imported by exact content identity."
        ))
        let locator = try XCTUnwrap(observation.value.review.artifact.repositoryRelativePath)
        XCTAssertTrue(locator.hasPrefix(".swiftassist/artifacts/opportunities/"))
        try FileManager.default.removeItem(at: external)
        XCTAssertEqual(try ledger.snapshot().observations.map(\.sha256), [observation.sha256])
    }

    func testRecorderRejectsUnknownKeyAndBrokenReviewContracts() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let reviewURL = fixture.candidate.appendingPathComponent(reviewPath)
        var review = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: reviewURL)) as? [String: Any]
        )
        var metrics = try XCTUnwrap(review["metrics"] as? [String: Any])
        metrics["confidence"] = 1
        review["metrics"] = metrics
        let unknown = try fixture.write(
            ".swiftassist/reviews/opportunity/unknown-review.json",
            in: fixture.candidate,
            data: try JSONSerialization.data(withJSONObject: review, options: [.sortedKeys])
        )
        let unknownRequest = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-REVIEW-UNKNOWN",
            review: WorkspaceLoader.relativePath(unknown, from: fixture.candidate),
            rationale: "Unknown review keys cannot become opportunity evidence."
        )
        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: unknownRequest)
        )

        review = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: reviewURL)) as? [String: Any]
        )
        review["candidateSourceSnapshotSHA256"] = String(repeating: "c", count: 64)
        let broken = try fixture.write(
            ".swiftassist/reviews/opportunity/broken-review.json",
            in: fixture.candidate,
            data: try JSONSerialization.data(withJSONObject: review, options: [.sortedKeys])
        )
        let brokenRequest = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-REVIEW-BROKEN",
            review: WorkspaceLoader.relativePath(broken, from: fixture.candidate),
            rationale: "Broken review hash bindings cannot become evidence.",
            filename: "broken-review.yml"
        )
        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: brokenRequest)
        )
    }

    func testMatchingPlanAssessmentProducesEngineDerivedGapWithoutGrantingOperations() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let intent = try fixture.write(
            ".swiftassist/intent/missing-default.yml",
            in: fixture.before,
            contents: """
            schema: 1
            format: swiftassist-transformation-intent
            id: missing-default
            recipe: add-stored-property@1
            target:
              symbol: Value
            property:
              name: pending
              type: Int
              access: internal
            representations: []
            ownership: in-place
            """ + "\n"
        )
        let originalPlan = fixture.before.appendingPathComponent(
            ".swiftassist/runs/decision-gap/plan.json"
        )
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intent,
            projectRoot: fixture.before,
            outputPlanURL: originalPlan
        )
        XCTAssertEqual(plan.assessment, .decisionsRequired)
        XCTAssertTrue(plan.operations.isEmpty)
        let planPath = ".swiftassist/runs/decision-gap/plan.json"
        _ = try fixture.write(
            planPath,
            in: fixture.candidate,
            data: Data(contentsOf: originalPlan)
        )
        let review = try await fixture.makeReview()
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-DECISION-GAP",
            review: review,
            rationale: "The recipe correctly requires an explicit existing-value decision.",
            filename: "decision-gap.yml",
            plan: planPath,
            category: "decisions-required"
        )

        let stored = try OpportunityLedger(projectRoot: fixture.candidate)
            .recordObservation(requestURL: request)
        XCTAssertEqual(stored.value.gap.origin, .engineDerived)
        XCTAssertEqual(stored.value.plan?.decisionIDs, ["existing-value"])
        XCTAssertTrue(stored.value.plan?.operationIDs.isEmpty == true)
        XCTAssertNil(stored.value.proof)
    }

    func testPlanAndProofBindCanonicalMechanicalLineageToReviewedCandidate() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let evidence = try await fixture.makeTransformationEvidence()
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-PLAN-0001",
            review: evidence.reviewPath,
            rationale: "The recipe performed the bounded property edit but did not cover a later surface.",
            plan: evidence.planPath,
            proof: evidence.proofPath
        )

        let stored = try OpportunityLedger(projectRoot: fixture.candidate)
            .recordObservation(requestURL: request)

        let plan = try XCTUnwrap(stored.value.plan)
        let proof = try XCTUnwrap(stored.value.proof)
        XCTAssertEqual(plan.canonicalPlanSHA256, evidence.canonicalPlanSHA256)
        XCTAssertNotEqual(plan.canonicalPlanSHA256, plan.artifact.contentSHA256)
        XCTAssertTrue(plan.candidateContainsDeclaredOutputs)
        XCTAssertEqual(plan.operationIDs, evidence.plan.operations.map(\.id))
        XCTAssertEqual(proof.planSHA256, plan.canonicalPlanSHA256)
        XCTAssertEqual(proof.beforeSourceSnapshotSHA256, stored.value.review.baseSourceSnapshotSHA256)
        XCTAssertEqual(proof.afterSourceSnapshotSHA256, stored.value.review.candidateSourceSnapshotSHA256)
        XCTAssertTrue(proof.matchesReviewCandidate)
        XCTAssertEqual(proof.status, .passed)
    }

    func testProofCannotAttachToDifferentReviewedCandidate() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let evidence = try await fixture.makeTransformationEvidence()
        let proofURL = fixture.candidate.appendingPathComponent(evidence.proofPath)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: proofURL)) as? [String: Any]
        )
        object["afterSourceSnapshotSHA256"] = String(repeating: "f", count: 64)
        let mismatched = try fixture.write(
            ".swiftassist/runs/opportunity-evidence/mismatched-proof.json",
            in: fixture.candidate,
            data: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-PLAN-0002",
            review: evidence.reviewPath,
            rationale: "This proof is deliberately mismatched.",
            filename: "mismatched-proof-request.yml",
            plan: evidence.planPath,
            proof: WorkspaceLoader.relativePath(mismatched, from: fixture.candidate)
        )

        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: request)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("do not match the review candidate"))
        }
    }

    func testFailedProofBindsToUnchangedBaselineAndBecomesNegativeEngineEvidence() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let evidence = try await fixture.makeTransformationEvidence()
        let proofURL = fixture.candidate.appendingPathComponent(evidence.proofPath)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: proofURL)) as? [String: Any]
        )
        object["status"] = "failed"
        object["afterSourceSnapshotSHA256"] = evidence.plan.sourceSnapshotSHA256
        object["appliedOperations"] = []
        object["checks"] = [[
            "name": "recipe-verifier",
            "status": "failed",
            "detail": "The independent verifier rejected the candidate.",
        ]]
        let failedProof = try fixture.write(
            ".swiftassist/runs/opportunity-evidence/failed-proof.json",
            in: fixture.candidate,
            data: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-FAILED-PROOF",
            review: evidence.reviewPath,
            rationale: "The exact failed proof supplies a verifier refusal case.",
            filename: "failed-proof-request.yml",
            plan: evidence.planPath,
            proof: WorkspaceLoader.relativePath(failedProof, from: fixture.candidate),
            category: "verification-failure"
        )

        let stored = try OpportunityLedger(projectRoot: fixture.candidate)
            .recordObservation(requestURL: request)
        XCTAssertEqual(stored.value.gap.origin, .engineDerived)
        XCTAssertEqual(stored.value.proof?.status, .failed)
        XCTAssertEqual(stored.value.proof?.matchesReviewCandidate, false)
        XCTAssertEqual(stored.value.proof?.afterSourceSnapshotSHA256, stored.value.review.baseSourceSnapshotSHA256)
    }

    func testProofAndPlanRejectNestedUnknownKeysAndBaselineMismatch() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let evidence = try await fixture.makeTransformationEvidence()
        let proofURL = fixture.candidate.appendingPathComponent(evidence.proofPath)
        var proof = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: proofURL)) as? [String: Any]
        )
        var checks = try XCTUnwrap(proof["checks"] as? [[String: Any]])
        checks[0]["confidence"] = 1
        proof["checks"] = checks
        let unknownProof = try fixture.write(
            ".swiftassist/runs/opportunity-evidence/unknown-proof.json",
            in: fixture.candidate,
            data: try JSONSerialization.data(withJSONObject: proof, options: [.sortedKeys])
        )
        let proofRequest = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-PLAN-0003",
            review: evidence.reviewPath,
            rationale: "The proof contains a forbidden unknown key.",
            filename: "unknown-proof-request.yml",
            plan: evidence.planPath,
            proof: WorkspaceLoader.relativePath(unknownProof, from: fixture.candidate)
        )
        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: proofRequest)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("unknown key 'checks[0].confidence'"))
        }

        let planURL = fixture.candidate.appendingPathComponent(evidence.planPath)
        var plan = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: planURL)) as? [String: Any]
        )
        plan["sourceSnapshotSHA256"] = String(repeating: "e", count: 64)
        let mismatchedPlan = try fixture.write(
            ".swiftassist/runs/opportunity-evidence/mismatched-plan.json",
            in: fixture.candidate,
            data: try JSONSerialization.data(withJSONObject: plan, options: [.sortedKeys])
        )
        let planRequest = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-PLAN-0004",
            review: evidence.reviewPath,
            rationale: "The plan does not belong to the review baseline.",
            filename: "mismatched-plan-request.yml",
            plan: WorkspaceLoader.relativePath(mismatchedPlan, from: fixture.candidate)
        )
        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: planRequest)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("do not match the review baseline"))
        }
    }

    func testProofRequiresPlanAndAttemptedRecipeMustMatchPlan() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let evidence = try await fixture.makeTransformationEvidence()
        let proofOnly = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-PLAN-0005",
            review: evidence.reviewPath,
            rationale: "A proof without its plan is not meaningful.",
            filename: "proof-only.yml",
            proof: evidence.proofPath
        )
        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: proofOnly)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("proof requires a bound plan"))
        }

        let wrongRecipe = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-PLAN-0006",
            review: evidence.reviewPath,
            rationale: "The named recipe differs from the exact plan.",
            filename: "wrong-recipe.yml",
            plan: evidence.planPath,
            attemptedRecipe: "add-enum-case@1"
        )
        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: wrongRecipe)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("does not match plan recipe"))
        }
    }

    func testGovernanceOnlyReviewCannotBecomeRecipeGapEvidence() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        _ = try fixture.write(
            "Sources/App/Value.swift",
            in: fixture.candidate,
            contents: "struct Value {}\n"
        )
        _ = try fixture.write(
            ".swiftassist/opportunities/governance-note.json",
            in: fixture.candidate,
            contents: "{\"note\":\"governance only\"}\n"
        )
        let review = try await fixture.makeReview()
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-GOVERNANCE",
            review: review,
            rationale: "Governance metadata is not product occurrence evidence."
        )

        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: request)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("no product change"))
        }
    }

    func testProductAndGovernanceChangesRemainSeparatelyVisible() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        _ = try fixture.write(
            ".swiftassist/opportunities/context.json",
            in: fixture.candidate,
            contents: "{\"context\":\"durable governance\"}\n"
        )
        let review = try await fixture.makeReview()
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-MIXED-SCOPE",
            review: review,
            rationale: "The product occurrence and its governance metadata are distinct evidence scopes."
        )

        let observation = try OpportunityLedger(projectRoot: fixture.candidate)
            .recordObservation(requestURL: request).value
        XCTAssertGreaterThan(observation.change.productPathCount, 0)
        XCTAssertEqual(observation.change.governancePathCount, 1)
        XCTAssertTrue(observation.change.paths.contains {
            $0.path == ".swiftassist/opportunities/context.json" &&
                $0.scope == .opportunityGovernanceChange
        })
    }

    func testTrustAndRecipeMetadataAreGovernanceRatherThanProductChanges() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        _ = try fixture.write(
            "Sources/App/Value.swift",
            in: fixture.candidate,
            contents: "struct Value {}\n"
        )
        _ = try fixture.write(
            ".swiftassist/recipe-trust-policy.json",
            in: fixture.candidate,
            contents: "{\"governance\":true}\n"
        )
        _ = try fixture.write(
            ".swiftassist/recipes/packages/example@1/recipe.json",
            in: fixture.candidate,
            contents: "{\"incomplete\":true}\n"
        )
        let review = try await fixture.makeReview()
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-ALL-GOVERNANCE",
            review: review,
            rationale: "Trust and recipe documents cannot establish a product occurrence."
        )

        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: request)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("no product change"))
        }
    }

    func testLargeDerivedChangeIndexUsesHashBoundOverflowWithoutSilentTruncation() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        for index in 0..<55 {
            _ = try fixture.write(
                "Sources/App/Generated\(index).swift",
                in: fixture.candidate,
                contents: "struct Generated\(index) {}\n"
            )
        }
        let review = try await fixture.makeReview()
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-OVERFLOW",
            review: review,
            rationale: "The exact review exceeds the bounded inline change index."
        )

        let stored = try OpportunityLedger(projectRoot: fixture.candidate)
            .recordObservation(requestURL: request)
        XCTAssertGreaterThan(stored.value.change.productPathCount, 50)
        XCTAssertEqual(stored.value.change.paths.count, 50)
        XCTAssertGreaterThan(stored.value.change.declarationCount, 50)
        XCTAssertEqual(stored.value.change.declarations.count, 50)
        let overflow = try XCTUnwrap(stored.value.change.overflow)
        let relative = try XCTUnwrap(overflow.repositoryRelativePath)
        let bytes = try Data(contentsOf: fixture.candidate.appendingPathComponent(relative))
        XCTAssertEqual(SHA256Digest.hexDigest(bytes), overflow.contentSHA256)
        XCTAssertTrue(relative.hasPrefix(".swiftassist/artifacts/opportunities/"))
        XCTAssertTrue(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .report(topic: "selection-command-propagation")
                .limitations.contains { $0.contains("bounded inline path indexes") }
        )
    }
}

private struct OpportunityTransformationEvidence {
    let reviewPath: String
    let planPath: String
    let proofPath: String
    let canonicalPlanSHA256: String
    let plan: TransformationPlan
}

private extension OpportunityFixture {
    func makeTransformationEvidence() async throws -> OpportunityTransformationEvidence {
        let intent = try write(
            ".swiftassist/intent/add-count.yml",
            in: before,
            contents: """
            schema: 1
            format: swiftassist-transformation-intent
            id: add-count
            recipe: add-stored-property@1
            target:
              symbol: Value
            property:
              name: count
              type: Int
              default: "0"
              access: internal
            representations: []
            ownership: in-place
            """ + "\n"
        )
        let originalPlan = before.appendingPathComponent(
            ".swiftassist/runs/opportunity-evidence/plan.json"
        )
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intent,
            projectRoot: before,
            outputPlanURL: originalPlan
        )
        let operation = try XCTUnwrap(plan.operations.first)
        let blob = try XCTUnwrap(operation.blobSHA256)
        let output = try Data(contentsOf: originalPlan.deletingLastPathComponent()
            .appendingPathComponent("blobs/\(blob)"))
        _ = try write(operation.path, in: candidate, data: output)
        let planPath = ".swiftassist/runs/opportunity-evidence/plan.json"
        _ = try write(planPath, in: candidate, data: Data(contentsOf: originalPlan))
        let reviewPath = try await makeReview()
        let review = try ReviewArtifactLoader.loadChangeReview(
            from: candidate.appendingPathComponent(reviewPath)
        )
        let planHash = try TransformationEngine().canonicalPlanSHA256(plan)
        let proof = TransformationProofBundle(
            schemaVersion: 1,
            format: "swiftassist-transformation-proof",
            planSHA256: planHash,
            recipe: plan.recipe,
            intentID: plan.intentID,
            approved: Dictionary(uniqueKeysWithValues: plan.approvals.map {
                ($0.id, "opportunity evidence test")
            }),
            checks: [
                TransformationCheck(
                    name: "plan-bindings",
                    status: .passed,
                    detail: "Exact plan and snapshot bindings were checked."
                ),
                TransformationCheck(
                    name: "idempotence",
                    status: .passed,
                    detail: "The same intent plans no further operation after the declared output."
                ),
            ],
            commands: [],
            appliedOperations: plan.operations.map(\.id),
            beforeSourceSnapshotSHA256: plan.sourceSnapshotSHA256,
            afterSourceSnapshotSHA256: review.candidateSourceSnapshotSHA256,
            status: .passed,
            metrics: plan.metrics
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let proofPath = ".swiftassist/runs/opportunity-evidence/proof.json"
        _ = try write(proofPath, in: candidate, data: encoder.encode(proof))
        return OpportunityTransformationEvidence(
            reviewPath: reviewPath,
            planPath: planPath,
            proofPath: proofPath,
            canonicalPlanSHA256: planHash,
            plan: plan
        )
    }
}
