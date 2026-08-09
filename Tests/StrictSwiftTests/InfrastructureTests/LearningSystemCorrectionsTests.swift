import Foundation
import XCTest
@testable import SwiftAssistCore

extension LearningSystemTests {
    // MARK: - LearnedCorrections Tests

    func testRecordFeedbackCreatesEntry() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)

        let entry = await corrections.recordFeedback(
            violationId: "test-123",
            ruleId: "force-unwrap",
            filePath: "/test/file.swift",
            line: 42,
            feedback: .used,
            note: "Valid finding",
            source: "test"
        )

        XCTAssertEqual(entry.violationId, "test-123")
        XCTAssertEqual(entry.ruleId, "force-unwrap")
        XCTAssertEqual(entry.feedback, .used)
        XCTAssertEqual(entry.note, "Valid finding")

        let all = await corrections.allCorrections()
        XCTAssertEqual(all.count, 1)
    }

    func testSaveAndLoadCorrections() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)

        _ = await corrections.recordFeedback(
            violationId: "v1", ruleId: "rule1", filePath: "/a.swift", line: 1, feedback: .used
        )
        _ = await corrections.recordFeedback(
            violationId: "v2", ruleId: "rule2", filePath: "/b.swift", line: 2, feedback: .unused
        )

        try await corrections.save()

        // Load into new instance
        let loaded = LearnedCorrections(projectRoot: tempDir)
        try await loaded.load()

        let all = await loaded.allCorrections()
        XCTAssertEqual(all.count, 2)
    }

    func testCorrectionsLoadRejectsInvalidIdentityWithoutMutatingState() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)
        let existing = await corrections.recordFeedback(
            violationId: "existing-violation",
            ruleId: "existing-rule",
            filePath: "/existing.swift",
            line: 1,
            feedback: .used
        )
        let duplicateID = try XCTUnwrap(
            UUID(uuidString: "00000000-0000-0000-0000-000000000001")
        )
        let old = LearnedCorrections.CorrectionEntry(
            id: duplicateID,
            violationId: "old-violation",
            ruleId: "shared-rule",
            filePath: "/old.swift",
            line: 2,
            feedback: .unused,
            timestamp: Date(timeIntervalSince1970: 0),
            source: "fixture"
        )
        let current = LearnedCorrections.CorrectionEntry(
            id: duplicateID,
            violationId: "current-violation",
            ruleId: "shared-rule",
            filePath: "/current.swift",
            line: 3,
            feedback: .used,
            timestamp: Date(timeIntervalSince1970: 4_102_444_800),
            source: "fixture"
        )

        try writeCorrectionFixture(version: 2, [old])
        assertLearningDataCorruption(
            await correctionsLoadError(corrections),
            field: "version"
        )

        try writeCorrectionFixture([old, current])
        assertLearningDataCorruption(
            await correctionsLoadError(corrections),
            field: "corrections.id"
        )

        let remaining = await corrections.allCorrections()
        let rejectedRuleEntries = await corrections.corrections(forRule: "shared-rule")
        XCTAssertEqual(remaining, [existing])
        XCTAssertTrue(rejectedRuleEntries.isEmpty)
    }

    func testCorrectionsLoadRejectsDuplicateJSONKeysWithoutMutatingState() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)
        let existing = await corrections.recordFeedback(
            violationId: "existing-violation",
            ruleId: "existing-rule",
            filePath: "/existing.swift",
            line: 1,
            feedback: .used
        )
        let fixture = LearnedCorrections.CorrectionEntry(
            violationId: "ambiguous-violation",
            ruleId: "ambiguous-rule",
            filePath: "/ambiguous.swift",
            line: 2,
            feedback: .used,
            timestamp: Date(timeIntervalSince1970: 0),
            source: "fixture"
        )
        let encoded = try correctionFixtureData([fixture])
        let source = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        let ambiguous = source.replacingOccurrences(
            of: "\"feedback\":\"used\"",
            with: "\"feedback\":\"used\",\"feedback\":\"unused\""
        )
        XCTAssertNotEqual(ambiguous, source)
        try Data(ambiguous.utf8).write(
            to: tempDir.appendingPathComponent(LearnedCorrections.defaultFileName),
            options: .atomic
        )

        assertLearningDataCorruption(
            await correctionsLoadError(corrections),
            field: "Ambiguous or invalid JSON"
        )
        let remaining = await corrections.allCorrections()
        XCTAssertEqual(remaining, [existing])
    }

    func testLearningStorageFileEnforcesBoundedReads() throws {
        let storageURL = tempDir.appendingPathComponent("bounded-learning.json")
        let data = Data("{\"value\":1}".utf8)
        try data.write(to: storageURL, options: .atomic)

        let decoded = try LearningStorageFile.load(
            LearningStorageFixture.self,
            from: storageURL,
            maximumBytes: data.count
        )
        XCTAssertEqual(decoded, LearningStorageFixture(value: 1))

        XCTAssertThrowsError(
            try LearningStorageFile.load(
                LearningStorageFixture.self,
                from: storageURL,
                maximumBytes: data.count - 1
            )
        ) { error in
            self.assertLearningDataCorruption(error, field: "learning-storage limit")
        }
    }

    func testLearningStorageFileDoesNotWriteOversizedEncoding() throws {
        let storageURL = tempDir.appendingPathComponent("bounded-learning.json")
        let original = Data("original".utf8)
        try original.write(to: storageURL, options: .atomic)

        XCTAssertThrowsError(
            try LearningStorageFile.save(
                LearningStorageFixture(value: 1),
                to: storageURL,
                maximumBytes: 1
            )
        ) { error in
            guard case let EncodingError.invalidValue(_, context) = error else {
                XCTFail("Expected an invalid-value encoding error, got \(error)")
                return
            }
            XCTAssertTrue(context.debugDescription.contains("1-byte limit"))
        }
        XCTAssertEqual(try Data(contentsOf: storageURL), original)
    }

    func testSummaryStatistics() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)

        _ = await corrections.recordFeedback(violationId: "v1", ruleId: "r1", filePath: "/a.swift", line: 1, feedback: .used)
        _ = await corrections.recordFeedback(violationId: "v2", ruleId: "r1", filePath: "/a.swift", line: 2, feedback: .used)
        _ = await corrections.recordFeedback(violationId: "v3", ruleId: "r1", filePath: "/a.swift", line: 3, feedback: .unused)
        _ = await corrections.recordFeedback(violationId: "v4", ruleId: "r2", filePath: "/b.swift", line: 1, feedback: .fixApplied)

        let summary = await corrections.summary()
        XCTAssertEqual(summary.totalCorrections, 4)
        XCTAssertEqual(summary.usedCount, 2)
        XCTAssertEqual(summary.unusedCount, 1)
        XCTAssertEqual(summary.fixAppliedCount, 1)
        XCTAssertEqual(summary.rulesWithFeedback, 2)
        XCTAssertEqual(summary.overallAccuracy, 0.75, accuracy: 0.01) // 3 positive, 1 negative
    }

    func testPruningIgnoresNonpositiveRetentionPeriods() async {
        let corrections = LearnedCorrections(projectRoot: tempDir)
        _ = await corrections.recordFeedback(
            violationId: "v1",
            ruleId: "rule1",
            filePath: "/a.swift",
            line: 1,
            feedback: .used
        )

        await corrections.pruneOldCorrections(olderThan: 0)
        await corrections.pruneOldCorrections(olderThan: -1)

        let remaining = await corrections.allCorrections()
        XCTAssertEqual(remaining.map(\.violationId), ["v1"])
    }

    func testConfidenceAdjustmentForRule() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)

        // Rule with no feedback should have adjustment of 1.0
        let noFeedback = await corrections.confidenceAdjustment(forRule: "unknown")
        XCTAssertEqual(noFeedback, 1.0)

        // Add mixed feedback
        for i in 0..<10 { // 10 positive
            _ = await corrections.recordFeedback(violationId: "pos\(i)", ruleId: "mixed", filePath: "/a.swift", line: i, feedback: .used)
        }
        for i in 0..<10 { // 10 negative - 50% accuracy
            _ = await corrections.recordFeedback(violationId: "neg\(i)", ruleId: "mixed", filePath: "/a.swift", line: 100+i, feedback: .unused)
        }

        let mixedAdjustment = await corrections.confidenceAdjustment(forRule: "mixed")
        XCTAssertLessThan(mixedAdjustment, 1.0)
        XCTAssertGreaterThan(mixedAdjustment, 0.5)
    }

    func testHasFalsePositiveMatch() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)

        // No matches initially
        let noMatch = await corrections.hasFalsePositiveMatch(ruleId: "rule1", contextHash: "hash1")
        XCTAssertFalse(noMatch)

        // Add some unused entries with context hash
        for i in 0..<3 {
            _ = await corrections.recordFeedback(
                violationId: "v\(i)", ruleId: "rule1", filePath: "/a.swift", line: i,
                feedback: .unused, contextHash: "hash1"
            )
        }

        // Now should have match
        let hasMatch = await corrections.hasFalsePositiveMatch(ruleId: "rule1", contextHash: "hash1")
        XCTAssertTrue(hasMatch)
    }

    func testLearningContextIdentityIsDeterministicSpecificAndUsedByCorrections() async {
        let first = Violation(
            ruleId: "sample-rule",
            category: .safety,
            severity: .warning,
            message: "Sample finding",
            location: Location(
                file: URL(fileURLWithPath: "/checkout-a/Sources/App/First.swift"),
                line: 10,
                column: 2
            ),
            context: ["operation": "unwrap", "binding": "value"],
            matchedConstruct: "value!",
            supportingContext: ["origin": "syntax"],
            sourceRole: .production,
            targetName: "App"
        )
        let equivalent = Violation(
            ruleId: first.ruleId,
            category: first.category,
            severity: first.severity,
            message: first.message,
            location: Location(
                file: URL(fileURLWithPath: "/checkout-b/Sources/App/Second.swift"),
                line: 90,
                column: 7
            ),
            context: ["binding": "value", "operation": "unwrap"],
            matchedConstruct: first.matchedConstruct,
            supportingContext: ["origin": "syntax"],
            sourceRole: .production,
            targetName: "App"
        )
        let distinct = Violation(
            ruleId: first.ruleId,
            category: first.category,
            severity: first.severity,
            message: first.message,
            location: first.location,
            context: ["operation": "unwrap", "binding": "other"],
            matchedConstruct: "other!",
            supportingContext: ["origin": "syntax"],
            sourceRole: .production,
            targetName: "App"
        )

        let identity = LearningContextIdentity.hash(for: first)
        XCTAssertTrue(SHA256Digest.isCanonicalHexDigest(identity))
        XCTAssertEqual(identity, LearningContextIdentity.hash(for: equivalent))
        XCTAssertNotEqual(identity, LearningContextIdentity.hash(for: distinct))

        let corrections = LearnedCorrections(projectRoot: tempDir)
        let entry = await corrections.recordFeedback(for: first, feedback: .unused)
        XCTAssertEqual(entry.violationId, first.stableId)
        XCTAssertEqual(entry.contextHash, identity)
    }
}
