import Foundation
import XCTest
@testable import SwiftAssistCore

extension OpportunityLedgerTests {
    func testAssessmentRequiresCompleteTopicCoverageAndReportsStaleness() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let first = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-0010",
            review: reviewPath,
            rationale: "The first occurrence."
        ))
        let incomplete = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-0010",
            version: 1,
            coverage: []
        )
        XCTAssertThrowsError(try ledger.recordAssessment(requestURL: incomplete))

        let assessmentRequest = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-0010",
            version: 1,
            coverage: [(first.sha256, "supporting", "This occurrence exhibits the bounded mechanic.")],
            selectedExemplars: [first.sha256]
        )
        let assessment = try ledger.recordAssessment(requestURL: assessmentRequest)
        XCTAssertEqual(assessment.value.observationCoverage.count, 1)
        XCTAssertEqual(assessment.value.selectedExemplarSHA256, [first.sha256])
        XCTAssertEqual(assessment.value.ownershipModes, [.inPlace])
        XCTAssertEqual(assessment.value.changeContract, .additive)
        XCTAssertEqual(assessment.value.intentSchema?.rejectsUnknownKeys, true)
        XCTAssertEqual(assessment.value.architectureBudgets?.maximumFilesCreated, 4)
        let initialSnapshot = try ledger.snapshot()
        let checklist = try OpportunityReporter().authoringChecklist(
            assessment: assessment,
            snapshot: initialSnapshot
        )
        XCTAssertEqual(checklist.binding.assessmentSHA256, assessment.sha256)
        XCTAssertEqual(checklist.binding.observationSHA256, [first.sha256])
        XCTAssertFalse(checklist.binding.outdatedForCurrentTopic)
        XCTAssertTrue(checklist.authorityNotice.contains("grants no"))
        XCTAssertTrue(checklist.scenarioRequirements.contains {
            $0.hasSuffix("-idempotence")
        })
        let checklistMarkdown = OpportunityReporter().markdown(checklist)
        XCTAssertTrue(checklistMarkdown.contains(
            "implement TransformationRecipe and register its exact version"
        ))
        XCTAssertTrue(checklistMarkdown.contains(
            "signed maintainer admission and publish a signed chained custom registry"
        ))

        _ = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-0011",
            review: reviewPath,
            rationale: "The second occurrence.",
            filename: "second-observation.yml"
        ))
        let cherryPicked = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-0010",
            version: 2,
            coverage: [(first.sha256, "supporting", "Only the convenient occurrence was selected.")],
            selectedExemplars: [first.sha256]
        )
        XCTAssertThrowsError(try ledger.recordAssessment(requestURL: cherryPicked)) { error in
            XCTAssertTrue(error.localizedDescription.contains("coverage is incomplete"))
        }
        let report = try ledger.report(topic: "selection-command-propagation")
        XCTAssertEqual(report.observations.count, 2)
        XCTAssertEqual(report.assessments.first?.coveredObservationCount, 1)
        XCTAssertEqual(report.assessments.first?.currentObservationCount, 2)
        XCTAssertEqual(report.assessments.first?.newValidObservationCount, 1)
        XCTAssertEqual(report.assessments.first?.outdatedForCurrentTopic, true)
        XCTAssertTrue(report.limitations.contains { $0.contains("only a stable grouping label") })
        let outdatedChecklist = try OpportunityReporter().authoringChecklist(
            assessment: assessment,
            snapshot: try ledger.snapshot()
        )
        XCTAssertTrue(outdatedChecklist.binding.outdatedForCurrentTopic)
    }

    func testAssessmentExposesEveryObservationDisposition() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let dispositions = [
            "supporting", "negative-refusal", "contradictory", "invalid-evidence", "irrelevant",
        ]
        var coverage: [(String, String, String)] = []
        for (index, disposition) in dispositions.enumerated() {
            let observation = try ledger.recordObservation(
                requestURL: fixture.writeObservationRequest(
                    id: "NORTHSTAR-OBS-002\(index)",
                    review: reviewPath,
                    rationale: "Occurrence \(index) is retained for assessment.",
                    filename: "observation-\(index).yml"
                )
            )
            coverage.append((
                observation.sha256,
                disposition,
                "The reviewer explicitly classified occurrence \(index)."
            ))
        }
        let request = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-0020",
            version: 1,
            coverage: coverage,
            selectedExemplars: [coverage[0].0]
        )

        let assessment = try ledger.recordAssessment(requestURL: request)
        XCTAssertEqual(
            Set(assessment.value.observationCoverage.map(\.disposition)),
            Set(AssessmentObservationDisposition.allCases)
        )
    }

    func testInvalidLedgerArtifactBlocksAssessmentCompletenessClaim() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let observation = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-0030",
            review: reviewPath,
            rationale: "A valid occurrence."
        ))
        _ = try fixture.write(
            ".swiftassist/opportunities/observations/tampered.json",
            in: .candidate,
            contents: "{\"schema\":1,\"format\":\"swiftassist-recipe-opportunity-observation\",\"unknown\":true}"
        )
        let request = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-0030",
            version: 1,
            coverage: [(observation.sha256, "supporting", "The valid observation supports the mechanic.")],
            selectedExemplars: [observation.sha256]
        )

        XCTAssertThrowsError(try ledger.recordAssessment(requestURL: request)) { error in
            XCTAssertTrue(error.localizedDescription.contains("fully valid ledger"))
            XCTAssertTrue(error.localizedDescription.contains("tampered.json"))
        }
    }

    func testSnapshotTransitivelyRejectsSupersessionChainsWithMissingHistory() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let first = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-CHAIN-1",
            review: reviewPath,
            rationale: "The original immutable occurrence."
        ))
        let second = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-CHAIN-2",
            review: reviewPath,
            rationale: "The first superseding occurrence.",
            filename: "chain-2.yml",
            supersedes: [first.sha256]
        ))
        _ = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-CHAIN-3",
            review: reviewPath,
            rationale: "The transitive superseding occurrence.",
            filename: "chain-3.yml",
            supersedes: [second.sha256]
        ))

        try FileManager.default.removeItem(at: fixture.candidate.appendingPathComponent(first.path))
        let snapshot = try ledger.snapshot()

        XCTAssertTrue(snapshot.observations.isEmpty)
        XCTAssertEqual(snapshot.validationFailures.count, 2)
        XCTAssertTrue(snapshot.validationFailures.allSatisfy {
            $0.detail.contains("supersedes absent observation")
        })
    }

    func testStoredObservationRejectsUnknownNestedKeys() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let stored = try OpportunityLedger(projectRoot: fixture.candidate).recordObservation(
            requestURL: fixture.writeObservationRequest(
                id: "NORTHSTAR-OBS-0040",
                review: reviewPath,
                rationale: "A valid occurrence."
            )
        )
        let url = fixture.candidate.appendingPathComponent(stored.path)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: url)) as? [String: Any]
        )
        var gap = try XCTUnwrap(object["gap"] as? [String: Any])
        gap["confidence"] = 0.99
        object["gap"] = gap
        let tampered = try fixture.write(
            "tampered-observation.json",
            in: .candidate,
            data: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )

        XCTAssertThrowsError(try OpportunityDocumentLoader.loadObservation(from: tampered)) { error in
            XCTAssertTrue(error.localizedDescription.contains("unknown key 'gap.confidence'"))
        }
    }

    func testSnapshotRejectsHandAuthoredDerivedEvidence() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let stored = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-FORGED-DERIVATION",
            review: reviewPath,
            rationale: "The recorder derives the exact change index from review evidence."
        ))
        let url = fixture.candidate.appendingPathComponent(stored.path)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: url)) as? [String: Any]
        )
        var change = try XCTUnwrap(object["change"] as? [String: Any])
        change["reviewFindingCount"] = 999
        object["change"] = change
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            .write(to: url, options: .atomic)

        let snapshot = try ledger.snapshot()
        XCTAssertTrue(snapshot.observations.isEmpty)
        XCTAssertTrue(snapshot.validationFailures.contains {
            $0.path == stored.path && $0.detail.contains("does not match its bound artifacts")
        })
    }

    func testObservationAndAssessmentSupersessionRetainImmutableHistory() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let first = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-SUPERSEDE-1",
            review: reviewPath,
            rationale: "The original observation remains historically relevant."
        ))
        let second = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-SUPERSEDE-2",
            review: reviewPath,
            rationale: "This corrected observation supersedes the first without deleting it.",
            filename: "superseding-observation.yml",
            supersedes: [first.sha256]
        ))
        let coverage = [first, second].map {
            ($0.sha256, "supporting", "The immutable occurrence is explicitly covered.")
        }
        let firstAssessment = try ledger.recordAssessment(requestURL: fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-SUPERSEDE",
            version: 1,
            coverage: coverage,
            selectedExemplars: [second.sha256]
        ))
        let secondAssessment = try ledger.recordAssessment(requestURL: fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-SUPERSEDE",
            version: 2,
            coverage: coverage,
            selectedExemplars: [second.sha256],
            supersedes: firstAssessment.sha256
        ))

        let snapshot = try ledger.snapshot()
        XCTAssertEqual(snapshot.observations.count, 2)
        XCTAssertEqual(snapshot.assessments.count, 2)
        XCTAssertEqual(second.value.supersedesObservationSHA256, [first.sha256])
        XCTAssertEqual(secondAssessment.value.supersedesAssessmentSHA256, firstAssessment.sha256)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: fixture.candidate.appendingPathComponent(first.path).path
        ))
    }

    func testAssessmentCannotMislabelExemplarOrClaimRecipeClassForBespokeWork() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let observation = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-CLASSIFICATION",
            review: reviewPath,
            rationale: "This occurrence requires explicit classification."
        ))
        let invalidExemplar = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-INVALID-EXEMPLAR",
            version: 1,
            coverage: [(
                observation.sha256,
                "contradictory",
                "The occurrence contradicts the proposed generalisation."
            )],
            selectedExemplars: [observation.sha256]
        )
        XCTAssertThrowsError(try ledger.recordAssessment(requestURL: invalidExemplar)) { error in
            XCTAssertTrue(error.localizedDescription.contains("selected exemplars must be supporting"))
        }

        let incompleteRecipe = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-INCOMPLETE-RECIPE",
            version: 1,
            coverage: [(
                observation.sha256,
                "supporting",
                "The occurrence supports a recipe but its execution contract is incomplete."
            )],
            transformationClass: nil
        )
        XCTAssertThrowsError(try ledger.recordAssessment(requestURL: incompleteRecipe)) { error in
            XCTAssertTrue(error.localizedDescription.contains("recipe assessments require class"))
        }

        let invalidClass = try fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-INVALID-CLASS",
            version: 1,
            coverage: [(
                observation.sha256,
                "supporting",
                "The occurrence supports continued bespoke work."
            )],
            disposition: "bespoke"
        )
        XCTAssertThrowsError(try ledger.recordAssessment(requestURL: invalidClass)) { error in
            XCTAssertTrue(error.localizedDescription.contains("non-recipe dispositions"))
        }

        let bespoke = try ledger.recordAssessment(requestURL: fixture.writeAssessmentRequest(
            id: "NORTHSTAR-ASSESS-BESPOKE",
            version: 1,
            coverage: [(
                observation.sha256,
                "supporting",
                "Product meaning dominates this occurrence."
            )],
            disposition: "bespoke",
            transformationClass: nil
        ))
        XCTAssertEqual(bespoke.value.disposition, .bespoke)
        XCTAssertThrowsError(try OpportunityReporter().authoringChecklist(
            assessment: bespoke,
            snapshot: ledger.snapshot()
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("require a recipe candidate"))
        }
    }
}
