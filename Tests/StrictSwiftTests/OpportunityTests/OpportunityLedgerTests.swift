import Foundation
import XCTest
@testable import SwiftAssistCore

final class OpportunityLedgerTests: XCTestCase {
    func testAuthorityPolicyRejectsPermissionsAssignedToTheWrongRole() throws {
        let policy = OpportunityAuthorityPolicy(
            observer: .init(identities: ["observer"], permissions: [.recordObservation]),
            reviewer: .init(identities: ["reviewer"], permissions: [.admitRecipe]),
            maintainer: .init(identities: ["maintainer"], permissions: [.admitRecipe])
        )

        XCTAssertThrowsError(try policy.validate()) { error in
            XCTAssertTrue(error.localizedDescription.contains("reserved for another authority level"))
        }
    }

    func testObserverEvidenceCannotSelfAssignPrivilegedGrades() throws {
        for grade in [
            OpportunityEvidenceGrade.exemplary,
            .rejected,
            .superseded,
        ] {
            let event = OpportunityLedgerEvent(payload: OpportunityEventPayload(
                id: "EVENT-\(grade.rawValue)",
                kind: .evidenceAttached,
                topic: "selection-command",
                actor: "observer",
                role: .observer,
                occurredAt: Date(timeIntervalSince1970: 1_786_000_000),
                opportunityPolicySHA256: String(repeating: "a", count: 64),
                observationSHA256: [String(repeating: "b", count: 64)],
                evidenceGrade: grade,
                attachment: .init(
                    repositoryRelativePath: ".swiftassist/reviews/review.json",
                    contentSHA256: String(repeating: "c", count: 64)
                ),
                rationale: "The observer attached bounded evidence."
            ))

            XCTAssertThrowsError(try OpportunityEventDocument.validate(event)) { error in
                XCTAssertTrue(error.localizedDescription.contains("cannot establish"))
            }
        }
    }

    func testEventKindsRejectMissingRequiredPayload() throws {
        let requirements: [(OpportunityEventKind, String)] = [
            (.observationRecorded, "observation-recorded requires an observation"),
            (.evidenceAttached, "evidence-attached requires an attachment and grade"),
            (.candidateProposed, "event requires an assessment binding"),
            (.opportunitiesMerged, "opportunities-merged requires source and target topics"),
            (.opportunitySplit, "opportunity-split requires observation assignments"),
            (.implementationMarkedExemplary, "mark-exemplar requires observations and the exemplary grade"),
            (.candidateDesignApproved, "event requires an assessment binding"),
            (.recipeScaffolded, "event requires an assessment binding"),
            (.recipeImplementationReviewed, "event requires an assessment binding"),
            (.recipeAdmitted, "recipe lifecycle events require an assessment binding"),
            (.recipeDeprecated, "recipe lifecycle events require an assessment binding"),
            (.recipeRevoked, "recipe lifecycle events require an assessment binding"),
            (.opportunityClassified, "classification event requires a destination"),
            (.decisionSuperseded, "decision-superseded requires an event hash"),
        ]

        for (kind, expectedMessage) in requirements {
            let event = OpportunityLedgerEvent(payload: OpportunityEventPayload(
                id: "EVENT-\(kind.rawValue)",
                kind: kind,
                topic: "validation-boundary",
                actor: "validator",
                role: OpportunityEventDocument.requiredRole(for: kind),
                occurredAt: Date(timeIntervalSince1970: 1_786_000_000),
                rationale: "Validate the payload requirements for this event kind."
            ))

            XCTAssertThrowsError(try OpportunityEventDocument.validate(event), kind.rawValue) { error in
                XCTAssertTrue(
                    error.localizedDescription.contains(expectedMessage),
                    "\(kind.rawValue): \(error.localizedDescription)"
                )
            }
        }

        let selfMergingEvent = OpportunityLedgerEvent(payload: OpportunityEventPayload(
            id: "EVENT-self-merge",
            kind: .opportunitiesMerged,
            topic: "shared-topic",
            actor: "validator",
            role: .reviewer,
            occurredAt: Date(timeIntervalSince1970: 1_786_000_000),
            sourceTopics: ["shared-topic"],
            targetTopic: "shared-topic",
            rationale: "A merge target must remain distinct from its source topics."
        ))
        XCTAssertThrowsError(try OpportunityEventDocument.validate(selfMergingEvent)) { error in
            XCTAssertTrue(error.localizedDescription.contains("merge target must differ"))
        }
    }

    func testExpiredAndSupersededMergeEventsDoNotChangeEffectiveMembership() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let observation = try OpportunityLedger(projectRoot: fixture.candidate).recordObservation(
            requestURL: fixture.writeObservationRequest(
                id: "NORTHSTAR-OBS-MEMBERSHIP",
                review: reviewPath,
                rationale: "The exact occurrence starts in its repository-owned topic."
            )
        )
        let mergePayload = OpportunityEventPayload(
            id: "NORTHSTAR-MERGE-MEMBERSHIP",
            kind: .opportunitiesMerged,
            topic: "merged-selection-command",
            actor: "reviewer",
            role: .reviewer,
            occurredAt: Date(timeIntervalSince1970: 1_786_000_000),
            validUntil: Date(timeIntervalSince1970: 1_786_000_100),
            sourceTopics: [observation.value.topic],
            targetTopic: "merged-selection-command",
            rationale: "Merge the exact topic membership while this decision remains live."
        )
        let merge = OpportunityStoredEvent(
            path: "merge.json",
            sha256: String(repeating: "d", count: 64),
            value: OpportunityLedgerEvent(payload: mergePayload)
        )
        let baseSnapshot = OpportunityLedgerSnapshot(
            observations: [observation], assessments: [], events: [merge], validationFailures: []
        )
        let intelligence = OpportunityIntelligence()
        XCTAssertEqual(
            intelligence.state(
                topic: "merged-selection-command",
                snapshot: baseSnapshot,
                now: Date(timeIntervalSince1970: 1_786_000_050)
            )?.observationSHA256,
            [observation.sha256]
        )
        XCTAssertEqual(
            intelligence.state(
                topic: observation.value.topic,
                snapshot: baseSnapshot,
                now: Date(timeIntervalSince1970: 1_786_000_101)
            )?.observationSHA256,
            [observation.sha256]
        )

        let supersession = OpportunityStoredEvent(
            path: "supersession.json",
            sha256: String(repeating: "e", count: 64),
            value: OpportunityLedgerEvent(payload: OpportunityEventPayload(
                id: "NORTHSTAR-SUPERSEDE-MERGE",
                kind: .decisionSuperseded,
                topic: "merged-selection-command",
                actor: "reviewer",
                role: .reviewer,
                occurredAt: Date(timeIntervalSince1970: 1_786_000_060),
                validUntil: Date(timeIntervalSince1970: 1_786_000_100),
                rationale: "Withdraw the earlier grouping decision.",
                supersedesEventSHA256: merge.sha256
            ))
        )
        let supersededSnapshot = OpportunityLedgerSnapshot(
            observations: [observation],
            assessments: [],
            events: [merge, supersession],
            validationFailures: []
        )
        XCTAssertEqual(
            intelligence.state(
                topic: observation.value.topic,
                snapshot: supersededSnapshot,
                now: Date(timeIntervalSince1970: 1_786_000_070)
            )?.observationSHA256,
            [observation.sha256]
        )
    }

    func testSplitAssignmentsCreateDiscoverableStateAndRetainAuditEvent() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let observation = try OpportunityLedger(projectRoot: fixture.candidate).recordObservation(
            requestURL: fixture.writeObservationRequest(
                id: "NORTHSTAR-OBS-SPLIT-MEMBERSHIP",
                review: reviewPath,
                rationale: "A reviewer may split this exact occurrence into a narrower topic."
            ),
            recordedAt: Date(timeIntervalSince1970: 1_786_000_000)
        )
        let destinationTopic = "selection-command-title-propagation"
        let splitDate = Date(timeIntervalSince1970: 1_786_000_040)
        let split = OpportunityStoredEvent(
            path: "split.json",
            sha256: String(repeating: "f", count: 64),
            value: OpportunityLedgerEvent(payload: OpportunityEventPayload(
                id: "NORTHSTAR-SPLIT-MEMBERSHIP",
                kind: .opportunitySplit,
                topic: observation.value.topic,
                actor: "reviewer",
                role: .reviewer,
                occurredAt: splitDate,
                validUntil: Date(timeIntervalSince1970: 1_786_000_100),
                assignments: [OpportunityObservationAssignment(
                    observationSHA256: observation.sha256,
                    topic: destinationTopic
                )],
                rationale: "Move the exact observation into its narrower reviewed topic."
            ))
        )
        let snapshot = OpportunityLedgerSnapshot(
            observations: [observation], assessments: [], events: [split], validationFailures: []
        )
        let intelligence = OpportunityIntelligence()

        let destination = try XCTUnwrap(intelligence.states(
            snapshot: snapshot,
            now: Date(timeIntervalSince1970: 1_786_000_050)
        ).first { $0.topic == destinationTopic })
        XCTAssertEqual(destination.observationSHA256, [observation.sha256])
        XCTAssertEqual(destination.eventSHA256, [split.sha256])
        XCTAssertEqual(destination.updatedAt, splitDate)
    }

    func testObserverEventsRemainNonAuthoritativeAndIntelligenceReportsVisibleDimensions() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let observation = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-GOVERNANCE-1",
            review: reviewPath,
            rationale: "One exact surface remains outside the installed recipe."
        ))
        let policy = try fixture.writeOpportunityPolicy()
        let comment = OpportunityLedgerEvent(payload: OpportunityEventPayload(
            id: "NORTHSTAR-EVENT-COMMENT-1",
            kind: .commentAppended,
            topic: observation.value.topic,
            actor: "routine-agent",
            role: .observer,
            occurredAt: Date(timeIntervalSince1970: 1_786_000_000),
            opportunityPolicySHA256: policy.sha256,
            rationale: "This comment adds context but grants no recipe authority."
        ))
        _ = try ledger.recordEvent(comment, now: Date(timeIntervalSince1970: 1_786_000_000))
        let snapshot = try ledger.snapshot()
        XCTAssertEqual(snapshot.events.count, 1)
        let state = try XCTUnwrap(OpportunityIntelligence().state(
            topic: observation.value.topic,
            snapshot: snapshot
        ))
        XCTAssertEqual(state.status, .observed)
        XCTAssertEqual(state.evidenceGrades[OpportunityEvidenceGrade.reviewed.rawValue], 1)
        XCTAssertEqual(OpportunityIntelligence().gaps(snapshot: snapshot).gaps.count, 1)
        XCTAssertEqual(OpportunityIntelligence().value(snapshot: snapshot).entries.count, 1)
        XCTAssertEqual(OpportunityIntelligence().unresolved(snapshot: snapshot).entries.count, 1)

        let attemptedEscalation = OpportunityLedgerEvent(payload: OpportunityEventPayload(
            id: "NORTHSTAR-EVENT-ESCALATE-1",
            kind: .implementationMarkedExemplary,
            topic: observation.value.topic,
            actor: "routine-agent",
            role: .observer,
            occurredAt: Date(timeIntervalSince1970: 1_786_000_001),
            opportunityPolicySHA256: policy.sha256,
            observationSHA256: [observation.sha256],
            evidenceGrade: .exemplary,
            rationale: "An observer must not be able to establish an exemplar."
        ))
        XCTAssertThrowsError(try ledger.recordEvent(
            attemptedEscalation,
            now: Date(timeIntervalSince1970: 1_786_000_001)
        ))
    }
}
