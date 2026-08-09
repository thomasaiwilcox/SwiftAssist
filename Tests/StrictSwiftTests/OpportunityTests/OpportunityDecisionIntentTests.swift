import Foundation
import XCTest
@testable import SwiftAssistCore

final class OpportunityDecisionIntentTests: XCTestCase {
    private let bindingHash = String(repeating: "a", count: 64)
    private let authority = OpportunityDecisionAuthorityContext(
        actor: "reviewer",
        occurredAt: Date(timeIntervalSince1970: 1_786_000_000),
        validUntil: Date(timeIntervalSince1970: 1_786_003_600),
        opportunityPolicySHA256: String(repeating: "b", count: 64),
        recipeTrustPolicySHA256: String(repeating: "c", count: 64)
    )

    func testKindSpecificIntentsBindOnlyTheirSupportedPayloadFields() {
        let merged = OpportunityDecisionIntent.merged(
            id: "EVENT-merge",
            sourceTopics: ["source-b", "source-a"],
            targetTopic: "target",
            rationale: "Merge the exact source topics."
        ).payload(authority: authority)
        XCTAssertEqual(merged.kind, .opportunitiesMerged)
        XCTAssertEqual(merged.topic, "target")
        XCTAssertEqual(merged.sourceTopics, ["source-a", "source-b"])
        XCTAssertEqual(merged.targetTopic, "target")
        assertAuthority(merged, role: .reviewer)

        let assignment = OpportunityObservationAssignment(
            observationSHA256: bindingHash,
            topic: "split-target"
        )
        let split = OpportunityDecisionIntent.split(
            id: "EVENT-split",
            topic: "source-a",
            assignments: [assignment],
            rationale: "Split the bound observation."
        ).payload(authority: authority)
        XCTAssertEqual(split.kind, .opportunitySplit)
        XCTAssertEqual(split.assignments, [assignment])
        assertAuthority(split, role: .reviewer)

        let classified = OpportunityDecisionIntent.classified(
            id: "EVENT-classify",
            topic: "source-a",
            classification: .engineeringSkill,
            rationale: "Classify the bounded opportunity."
        ).payload(authority: authority)
        XCTAssertEqual(classified.kind, .opportunityClassified)
        XCTAssertEqual(classified.classification, .engineeringSkill)
        assertAuthority(classified, role: .reviewer)

        let exemplar = OpportunityDecisionIntent.exemplar(
            id: "EVENT-exemplar",
            topic: "source-a",
            observationSHA256: bindingHash,
            rationale: "Mark the exact implementation evidence."
        ).payload(authority: authority)
        XCTAssertEqual(exemplar.kind, .implementationMarkedExemplary)
        XCTAssertEqual(exemplar.observationSHA256, [bindingHash])
        XCTAssertEqual(exemplar.evidenceGrade, .exemplary)
        assertAuthority(exemplar, role: .reviewer)

        let rejected = OpportunityDecisionIntent.rejected(
            id: "EVENT-reject",
            topic: "source-a",
            rationale: "Reject the bounded opportunity."
        ).payload(authority: authority)
        XCTAssertEqual(rejected.kind, .opportunityRejected)
        XCTAssertNil(rejected.assessmentSHA256)
        XCTAssertNil(rejected.supersedesEventSHA256)
        assertAuthority(rejected, role: .reviewer)
    }

    func testLifecycleIntentDerivesCoreRoleAndPreservesHashBindings() throws {
        let assessmentKinds: [OpportunityEventKind] = [
            .candidateDesignApproved,
            .recipeScaffolded,
            .recipeImplementationReviewed,
            .recipeAdmitted,
            .recipeDeprecated,
            .recipeRevoked,
        ]
        for kind in assessmentKinds {
            let payload = try OpportunityDecisionIntent.lifecycle(
                id: "EVENT-\(kind.rawValue)",
                kind: kind,
                topic: "source-a",
                assessmentSHA256: bindingHash,
                supersedesEventSHA256: nil,
                rationale: "Bind the exact assessment."
            ).payload(authority: authority)
            XCTAssertEqual(payload.kind, kind)
            XCTAssertEqual(payload.assessmentSHA256, bindingHash)
            assertAuthority(payload, role: OpportunityEventDocument.requiredRole(for: kind))
        }

        let superseded = try OpportunityDecisionIntent.lifecycle(
            id: "EVENT-superseded",
            kind: .decisionSuperseded,
            topic: "source-a",
            assessmentSHA256: bindingHash,
            supersedesEventSHA256: bindingHash,
            rationale: "Supersede the exact prior decision."
        ).payload(authority: authority)
        XCTAssertEqual(superseded.assessmentSHA256, bindingHash)
        XCTAssertEqual(superseded.supersedesEventSHA256, bindingHash)
        assertAuthority(superseded, role: .reviewer)
    }

    func testLifecycleIntentRejectsMissingOrUnsupportedBindings() {
        XCTAssertThrowsError(try OpportunityDecisionIntent.lifecycle(
            id: "EVENT-missing-assessment",
            kind: .recipeAdmitted,
            topic: "source-a",
            assessmentSHA256: nil,
            supersedesEventSHA256: nil,
            rationale: "Missing assessment."
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("require an assessment binding"))
        }
        XCTAssertThrowsError(try OpportunityDecisionIntent.lifecycle(
            id: "EVENT-missing-event",
            kind: .decisionSuperseded,
            topic: "source-a",
            assessmentSHA256: nil,
            supersedesEventSHA256: nil,
            rationale: "Missing event."
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("requires an event hash"))
        }
        XCTAssertThrowsError(try OpportunityDecisionIntent.lifecycle(
            id: "EVENT-wrong-kind",
            kind: .opportunitiesMerged,
            topic: "source-a",
            assessmentSHA256: bindingHash,
            supersedesEventSHA256: nil,
            rationale: "Wrong lifecycle kind."
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("not a privileged lifecycle decision"))
        }
    }

    private func assertAuthority(
        _ payload: OpportunityEventPayload,
        role: OpportunityAuthorityRole,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(payload.actor, authority.actor, file: file, line: line)
        XCTAssertEqual(payload.role, role, file: file, line: line)
        XCTAssertEqual(payload.occurredAt, authority.occurredAt, file: file, line: line)
        XCTAssertEqual(payload.validUntil, authority.validUntil, file: file, line: line)
        XCTAssertEqual(
            payload.opportunityPolicySHA256,
            authority.opportunityPolicySHA256,
            file: file,
            line: line
        )
        XCTAssertEqual(
            payload.recipeTrustPolicySHA256,
            authority.recipeTrustPolicySHA256,
            file: file,
            line: line
        )
    }
}
