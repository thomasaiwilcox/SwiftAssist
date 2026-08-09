import Foundation
import XCTest
@testable import SwiftAssistCore

extension OpportunityLedgerTests {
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
                contentSHA256: try SHA256Digest.hexDigest(contentsOf: admitted)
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
                contentSHA256: try SHA256Digest.hexDigest(contentsOf: outside)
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
            try SHA256Digest.hexDigest(
                contentsOf: fixture.candidate.appendingPathComponent(reviewPath)
            )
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
}
