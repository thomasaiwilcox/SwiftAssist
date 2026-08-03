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
            )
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

    func testEvidenceAttachmentRejectsParentSymlinkEscape() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let observation = try ledger.recordObservation(requestURL: fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-ATTACHMENT-SYMLINK",
            review: reviewPath,
            rationale: "Evidence locators must remain confined to the repository."
        ))
        let policy = try fixture.writeOpportunityPolicy()
        let admitted = try fixture.write(
            "Evidence/admitted.txt",
            in: .candidate,
            contents: "repository evidence\n"
        )
        let admittedEvent = OpportunityLedgerEvent(payload: OpportunityEventPayload(
            id: "NORTHSTAR-EVENT-ATTACHMENT-ADMITTED",
            kind: .evidenceAttached,
            topic: observation.value.topic,
            actor: "routine-agent",
            role: .observer,
            occurredAt: Date(timeIntervalSince1970: 1_786_000_000),
            opportunityPolicySHA256: policy.sha256,
            observationSHA256: [observation.sha256],
            evidenceGrade: .reviewed,
            attachment: .init(
                repositoryRelativePath: "Evidence/admitted.txt",
                contentSHA256: SHA256Digest.hexDigest(try Data(contentsOf: admitted))
            ),
            rationale: "A regular repository-owned evidence file remains admissible."
        ))
        let admittedStored = try ledger.recordEvent(
            admittedEvent,
            now: Date(timeIntervalSince1970: 1_786_000_000)
        )
        XCTAssertEqual(
            admittedStored.value.payload.attachment?.repositoryRelativePath,
            "Evidence/admitted.txt"
        )

        let outside = try fixture.write(
            "outside-evidence.txt",
            in: .root,
            contents: "outside repository evidence\n"
        )
        try FileManager.default.createSymbolicLink(
            at: fixture.candidate.appendingPathComponent("escaped-evidence"),
            withDestinationURL: fixture.root
        )
        let event = OpportunityLedgerEvent(payload: OpportunityEventPayload(
            id: "NORTHSTAR-EVENT-ATTACHMENT-SYMLINK",
            kind: .evidenceAttached,
            topic: observation.value.topic,
            actor: "routine-agent",
            role: .observer,
            occurredAt: Date(timeIntervalSince1970: 1_786_000_000),
            opportunityPolicySHA256: policy.sha256,
            observationSHA256: [observation.sha256],
            evidenceGrade: .reviewed,
            attachment: .init(
                repositoryRelativePath: "escaped-evidence/outside-evidence.txt",
                contentSHA256: SHA256Digest.hexDigest(try Data(contentsOf: outside))
            ),
            rationale: "A parent symlink must not make external bytes admissible."
        ))

        XCTAssertThrowsError(try ledger.recordEvent(
            event,
            now: Date(timeIntervalSince1970: 1_786_000_000)
        )) { error in
            let escapedPath = fixture.candidate
                .appendingPathComponent("escaped-evidence/outside-evidence.txt")
                .standardizedFileURL.path
            XCTAssertEqual(error as? OpportunityDocumentError, .unsafePath(escapedPath))
        }
    }

    func testRecordBindsExactReviewAndIsIdempotentByHumanIDAndContent() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let requestPath = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-0001",
            review: reviewPath,
            rationale: "The installed recipe did not cover the declared command surface."
        )

        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        let recordedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try ledger.recordObservation(
            requestURL: requestPath,
            recordedAt: recordedAt
        )
        let second = try ledger.recordObservation(
            requestURL: requestPath,
            recordedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        XCTAssertEqual(first.sha256, second.sha256)
        XCTAssertEqual(first.value.recordedAt, recordedAt)
        XCTAssertEqual(first.value.id, "NORTHSTAR-OBS-0001")
        XCTAssertEqual(first.value.topic, "selection-command-propagation")
        XCTAssertEqual(first.value.review.artifact.repositoryRelativePath, reviewPath)
        XCTAssertEqual(
            first.value.review.artifact.contentSHA256,
            SHA256Digest.hexDigest(try Data(contentsOf: fixture.candidate.appendingPathComponent(reviewPath)))
        )
        XCTAssertGreaterThan(first.value.change.productPathCount, 0)
        XCTAssertEqual(first.value.gap.origin, .observerSupplied)
        XCTAssertEqual(first.value.gap.attemptedRecipeInstalled, true)
        XCTAssertEqual(
            first.value.gap.attemptedRecipeDescriptorSHA256,
            try OpportunityDocumentLoader.canonicalSHA256(
                XCTUnwrap(TransformationRegistry.builtIn.descriptor(for: "add-stored-property@1"))
            )
        )
        XCTAssertEqual(first.value.transformationRegistrySHA256, TransformationRegistry.builtIn.fingerprint)
        XCTAssertEqual(first.value.scenarioCatalogSHA256, EngineeringScenarioCatalog.builtIn.fingerprint)
        XCTAssertTrue(SHA256Digest.isCanonicalHexDigest(first.value.review.baseSnapshotSHA256))
        XCTAssertTrue(first.value.review.base.hasPrefix("snapshot:"))
        XCTAssertFalse(first.value.review.base.contains(fixture.root.path))
        XCTAssertFalse(first.path.hasPrefix("/"))
        XCTAssertEqual(try ledger.snapshot().observations.count, 1)

        let duplicateKey = fixture.candidate.appendingPathComponent(
            ".swiftassist/opportunities/observations/duplicate-key.json"
        )
        let source = String(decoding: try Data(contentsOf: fixture.candidate.appendingPathComponent(first.path)), as: UTF8.self)
        let duplicated = source.replacingOccurrences(
            of: "\"schema\" : 1,",
            with: "\"schema\" : 1,\n  \"schema\" : 1,",
            options: [],
            range: source.range(of: "\"schema\" : 1,")
        )
        try Data(duplicated.utf8).write(to: duplicateKey, options: .atomic)
        XCTAssertThrowsError(try OpportunityDocumentLoader.loadObservation(from: duplicateKey))
    }

    func testSameHumanIDCannotBeReboundToDifferentContent() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let firstRequest = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-0002",
            review: reviewPath,
            rationale: "The first bounded explanation.",
            filename: "first.yml"
        )
        let secondRequest = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-0002",
            review: reviewPath,
            rationale: "A materially different explanation.",
            filename: "second.yml"
        )
        let ledger = OpportunityLedger(projectRoot: fixture.candidate)
        _ = try ledger.recordObservation(requestURL: firstRequest)

        XCTAssertThrowsError(try ledger.recordObservation(requestURL: secondRequest)) { error in
            XCTAssertTrue(error.localizedDescription.contains("already bound to different content"))
        }
    }

    func testObservationRequestRejectsUnknownKeysDuplicatesAndCredentialMaterial() throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let unknown = try fixture.write(
            "Requests/unknown.yml",
            in: .candidate,
            contents: fixture.observationRequestSource(
                id: "OBS-UNKNOWN",
                review: ".swiftassist/reviews/review.json",
                rationale: "A bounded rationale."
            ) + "unexpected: true\n"
        )
        XCTAssertThrowsError(try OpportunityObservationRequest.load(from: unknown)) { error in
            XCTAssertTrue(error.localizedDescription.contains("unknown observation request key"))
        }

        let duplicate = try fixture.write(
            "Requests/duplicate.yml",
            in: .candidate,
            contents: fixture.observationRequestSource(
                id: "OBS-DUPLICATE",
                review: ".swiftassist/reviews/review.json",
                rationale: "A bounded rationale.",
                semanticInputs: ["title", "title"]
            )
        )
        XCTAssertThrowsError(try OpportunityObservationRequest.load(from: duplicate)) { error in
            XCTAssertTrue(error.localizedDescription.contains("contains duplicates"))
        }

        let secret = try fixture.write(
            "Requests/secret.yml",
            in: .candidate,
            contents: fixture.observationRequestSource(
                id: "OBS-SECRET",
                review: ".swiftassist/reviews/review.json",
                rationale: "Do not retain sk-abcdefghijklmnopqrstuvwxyz0123456789 in evidence."
            )
        )
        XCTAssertThrowsError(try OpportunityObservationRequest.load(from: secret)) { error in
            XCTAssertTrue(error.localizedDescription.contains("credential-shaped material"))
        }

        let sourceExcerpt = try fixture.write(
            "Requests/source-excerpt.yml",
            in: .candidate,
            contents: fixture.observationRequestSource(
                id: "OBS-SOURCE",
                review: ".swiftassist/reviews/review.json",
                rationale: "public struct Embedded"
            )
        )
        XCTAssertThrowsError(try OpportunityObservationRequest.load(from: sourceExcerpt)) { error in
            XCTAssertTrue(error.localizedDescription.contains("must not embed source excerpts"))
        }

        let environmentDump = try fixture.write(
            "Requests/environment.yml",
            in: .candidate,
            contents: fixture.observationRequestSource(
                id: "OBS-ENVIRONMENT",
                review: ".swiftassist/reviews/review.json",
                rationale: "PATH=/private/toolchain/bin"
            )
        )
        XCTAssertThrowsError(try OpportunityObservationRequest.load(from: environmentDump)) { error in
            XCTAssertTrue(error.localizedDescription.contains("environment dumps"))
        }

        let oversized = try fixture.write(
            "Requests/oversized.yml",
            in: .candidate,
            contents: fixture.observationRequestSource(
                id: "OBS-OVERSIZED",
                review: ".swiftassist/reviews/review.json",
                rationale: "A bounded rationale."
            ) + String(repeating: "# padding\n", count: 4_000)
        )
        XCTAssertThrowsError(try OpportunityObservationRequest.load(from: oversized)) { error in
            XCTAssertTrue(error.localizedDescription.contains("request exceeds"))
        }

        let controlCharacter = try fixture.write(
            "Requests/control.json",
            in: .candidate,
            contents: """
            {"schema":1,"format":"swiftassist-recipe-opportunity-request","id":"OBS-CONTROL","topic":"selection-command-propagation","review":"review.json","gap":{"category":"unknown","rationale":"bad\\u0001text"}}
            """
        )
        XCTAssertThrowsError(try OpportunityObservationRequest.load(from: controlCharacter)) { error in
            XCTAssertTrue(error.localizedDescription.contains("prohibited control characters"))
        }
    }

    func testObservationOutputIsConfinedToCanonicalLedgerPath() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-0003",
            review: reviewPath,
            rationale: "A bounded gap."
        )
        let unsafe = fixture.candidate.appendingPathComponent("escaped.json")

        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate).recordObservation(
                requestURL: request,
                outputURL: unsafe
            )
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: unsafe.path))
    }

    func testObservationOutputRejectsSymlinkEscapeInsideLedgerRoot() async throws {
        let fixture = try OpportunityFixture()
        defer { fixture.cleanup() }
        let reviewPath = try await fixture.makeReview()
        let request = try fixture.writeObservationRequest(
            id: "NORTHSTAR-OBS-SYMLINK",
            review: reviewPath,
            rationale: "The ledger destination must remain repository-confined."
        )
        let opportunities = fixture.candidate.appendingPathComponent(
            ".swiftassist/opportunities",
            isDirectory: true
        )
        let outside = fixture.root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: opportunities, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: opportunities.appendingPathComponent("observations"),
            withDestinationURL: outside
        )

        XCTAssertThrowsError(
            try OpportunityLedger(projectRoot: fixture.candidate)
                .recordObservation(requestURL: request)
        )
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: outside.appendingPathComponent("NORTHSTAR-OBS-SYMLINK.json").path
        ))
    }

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
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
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
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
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

final class OpportunityFixture {
    enum Destination {
        case root
        case before
        case candidate
    }

    let root: URL
    let before: URL
    let candidate: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-opportunity-tests-\(UUID().uuidString)")
        before = root.appendingPathComponent("before", isDirectory: true)
        candidate = root.appendingPathComponent("candidate", isDirectory: true)
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
        _ = try write("Sources/App/Value.swift", in: .before, contents: "struct Value {}\n")
        _ = try write(
            "Sources/App/Value.swift",
            in: .candidate,
            contents: "struct Value { let count: Int }\n"
        )
    }

    func makeReview() async throws -> String {
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: candidate,
            baseRevision: nil,
            beforeDirectory: before,
            evaluationDate: "2026-08-02"
        ))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let path = ".swiftassist/reviews/opportunity/review.json"
        _ = try write(path, in: .candidate, data: encoder.encode(report))
        return path
    }

    func writeOpportunityPolicy() throws -> OpportunityAuthorityPolicy {
        _ = try write(
            ".swiftassist/opportunity-policy.yml",
            in: .candidate,
            contents: """
            schema: 1
            format: swiftassist-opportunity-policy
            roles:
              observer:
                identities: [routine-agent]
                permissions: [record-observation, attach-evidence, suggest-intent, append-comment]
              reviewer:
                identities: [reviewer]
                permissions: [merge-opportunities, split-opportunity, reject-opportunity, classify-opportunity, mark-exemplar, approve-for-design, approve-candidate-design]
              maintainer:
                identities: [maintainer]
                permissions: [scaffold-trusted-recipe, admit-recipe, deprecate-recipe, publish-registry]
            requirements:
              approveCandidateDesignReviewerSignatures: 1
              privilegedDecisionReviewerSignatures: 1
              privilegedDecisionMaintainerSignatures: 1
              maximumDecisionLifetimeSeconds: 3600
            """ + "\n"
        )
        return try OpportunityAuthorityPolicy.discover(in: candidate).0
    }

    func writeObservationRequest(
        id: String,
        review: String,
        rationale: String,
        filename: String = "observation.yml",
        plan: String? = nil,
        proof: String? = nil,
        category: String = "near-fit-recipe",
        attemptedRecipe: String = "add-stored-property@1",
        supersedes: [String] = []
    ) throws -> URL {
        try write(
            "Requests/\(filename)",
            in: .candidate,
            contents: observationRequestSource(
                id: id,
                review: review,
                rationale: rationale,
                plan: plan,
                proof: proof,
                category: category,
                attemptedRecipe: attemptedRecipe,
                supersedes: supersedes
            )
        )
    }

    func observationRequestSource(
        id: String,
        review: String,
        rationale: String,
        semanticInputs: [String] = ["user-facing-title"],
        plan: String? = nil,
        proof: String? = nil,
        category: String = "near-fit-recipe",
        attemptedRecipe: String = "add-stored-property@1",
        supersedes: [String] = []
    ) -> String {
        let semantic = semanticInputs.map { "  - \($0)" }.joined(separator: "\n")
        let transformationBindings = [
            plan.map { "plan: \($0)" },
            proof.map { "proof: \($0)" },
        ].compactMap { $0 }.joined(separator: "\n")
        let supersession = supersedes.isEmpty
            ? ""
            : "supersedesObservationSHA256:\n" + supersedes.map { "  - \($0)" }.joined(separator: "\n")
        return """
        schema: 1
        format: swiftassist-recipe-opportunity-request
        id: \(id)
        topic: selection-command-propagation
        review: \(review)
        \(transformationBindings)
        gap:
          category: \(category)
          attemptedRecipe: \(attemptedRecipe)
          recipesConsidered:
            - \(attemptedRecipe)
          rationale: \(rationale)
        recurrenceRationale: This bounded surface is likely to recur.
        semanticInputs:
        \(semantic)
        candidateIntentFields:
          - command.title
        stableOperations:
          - add-command-surface
        verificationIdeas:
          - exact-declared-surface-coverage
        refusalIdeas:
          - ambiguous-command-anchor
        possibleDestination: recipe-evolution
        \(supersession)
        """ + "\n"
    }

    func writeAssessmentRequest(
        id: String,
        version: Int,
        coverage: [(String, String, String)],
        selectedExemplars: [String] = [],
        disposition: String = "recipe-evolution",
        transformationClass: String? = "T1-explicit-policy",
        supersedes: String? = nil
    ) throws -> URL {
        let coverageYAML = coverage.map { hash, disposition, rationale in
            """
              - observationSHA256: \(hash)
                disposition: \(disposition)
                rationale: \(rationale)
            """
        }.joined(separator: "\n")
        let exemplars = selectedExemplars.isEmpty
            ? " []"
            : "\n" + selectedExemplars.map { "  - \($0)" }.joined(separator: "\n")
        let transformationClassLine = transformationClass.map {
            """
            transformationClass: \($0)
            ownershipModes: [in-place]
            changeContract: additive
            intentSchema:
              version: 1
              rejectsUnknownKeys: true
              fields:
                - name: command
                  kind: object
                  required: true
                  allowedStringValues: []
                  fields:
                    - name: title
                      kind: string
                      required: true
                      allowedStringValues: []
                      fields: []
            architectureBudgets:
              maximumFilesCreated: 4
              maximumTypesIntroduced: 2
              maximumProtocolsIntroduced: 0
              maximumGeneratedLines: 400
              maximumGeneratedBytes: 32000
              maximumPublicAPIGrowth: 2
            """
        } ?? ""
        let supersessionLine = supersedes.map {
            "supersedesAssessmentSHA256: \($0)"
        } ?? ""
        let source = """
        schema: 1
        format: swiftassist-recipe-opportunity-assessment-request
        id: \(id)
        version: \(version)
        topic: selection-command-propagation
        observationCoverage:
        \(coverageYAML.isEmpty ? "  []" : coverageYAML)
        disposition: \(disposition)
        \(transformationClassLine)
        stableOperations:
          - add-command-surface
        variableInputs:
          - command.title
        semanticDecisions:
          - product-title
        refusalConditions:
          - ambiguous-command-anchor
        verificationRequirements:
          - exact-declared-surface-coverage
        selectedExemplarSHA256:\(exemplars)
        limitations:
          - The assessment does not grant transformation authority.
        \(supersessionLine)
        """ + "\n"
        return try write("Requests/assessment-\(id)-v\(version).yml", in: .candidate, contents: source)
    }

    @discardableResult
    func write(_ path: String, in destination: Destination, contents: String) throws -> URL {
        try write(path, in: destination, data: Data(contents.utf8))
    }

    @discardableResult
    func write(_ path: String, in destination: Destination, data: Data) throws -> URL {
        let url = directory(for: destination).appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
        return url
    }

    func removeRootFile(_ path: String) throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent(path))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }

    private func directory(for destination: Destination) -> URL {
        switch destination {
        case .root:
            return root
        case .before:
            return before
        case .candidate:
            return candidate
        }
    }
}
