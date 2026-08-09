import Foundation
import XCTest
@testable import SwiftAssistCore

extension LearningSystemTests {
    // MARK: - LearningSystem Integration Tests

    func testLearningStatisticsSummaryAllFields() async throws {
        // Test all 7 fields of LearningStatisticsSummary
        let corrections = LearnedCorrections(projectRoot: tempDir)
        let statistics = PatternStatistics(projectRoot: tempDir)
        let learning = LearningSystem(corrections: corrections, statistics: statistics)

        // 1. Record feedback entries (2 rules, 5 entries)
        let violation1 = createTestViolation(ruleId: "force-unwrap", line: 1)
        let violation2 = createTestViolation(ruleId: "data-race", line: 2)

        await learning.recordFeedback(for: violation1, feedback: .used)
        await learning.recordFeedback(for: violation1, feedback: .used)
        await learning.recordFeedback(for: violation1, feedback: .unused) // false positive
        await learning.recordFeedback(for: violation2, feedback: .fixApplied)
        await learning.recordFeedback(for: violation2, feedback: .used)

        // 2. Record violations reported (for tracking)
        await learning.recordViolationsReported([violation1, violation2, violation1])

        // 3. Record pattern feedback to create suppressed patterns
        let badPatternHash = "suppressed-pattern"
        for _ in 0..<5 {
            await statistics.recordFeedback(ruleId: "bad_rule", patternHash: badPatternHash, isPositive: false)
        }

        // 4. Create low accuracy rule
        for _ in 0..<10 {
            await statistics.recordFeedback(ruleId: "low_accuracy_rule", patternHash: nil, isPositive: false)
        }
        await statistics.recordFeedback(ruleId: "low_accuracy_rule", patternHash: nil, isPositive: true)

        // Get the summary and verify all fields
        let summary = await learning.overallStatistics()

        // Field 1: totalFeedbackEntries - should be 5 (from corrections)
        XCTAssertEqual(summary.totalFeedbackEntries, 5, "Should have 5 feedback entries")

        // Field 2: totalViolationsTracked - should be 3 (from recordViolationsReported)
        XCTAssertEqual(summary.totalViolationsTracked, 3, "Should track 3 violations reported")

        // Field 3: overallAccuracy - calculated from statistics
        XCTAssertGreaterThanOrEqual(summary.overallAccuracy, 0.0)
        XCTAssertLessThanOrEqual(summary.overallAccuracy, 1.0)

        // Field 4: rulesWithFeedback - should be 2 (force-unwrap, data-race)
        XCTAssertEqual(summary.rulesWithFeedback, 2, "Should have 2 rules with feedback")

        // Field 5: patternsTracked - should be >= 1
        XCTAssertGreaterThanOrEqual(summary.patternsTracked, 1, "Should track at least 1 pattern")

        // Field 6: suppressedPatterns - should be >= 1 (the bad pattern)
        XCTAssertGreaterThanOrEqual(summary.suppressedPatterns, 1, "Should have at least 1 suppressed pattern")

        // Field 7: lowAccuracyRules - should contain "low_accuracy_rule"
        XCTAssertTrue(summary.lowAccuracyRules.contains("low_accuracy_rule"),
                      "Should identify low accuracy rule")
    }

    func testLearningSystemRecordsFeedback() async throws {
        let learning = LearningSystem(projectRoot: tempDir)
        try await learning.load()

        let violation = createTestViolation(ruleId: "force-unwrap", line: 10)

        await learning.recordFeedback(for: violation, feedback: .used, source: "test")

        let stats = await learning.overallStatistics()
        XCTAssertEqual(stats.totalFeedbackEntries, 1)
    }

    func testRuleStatisticsCountsEachFeedbackOutcomeOnce() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)
        let statistics = PatternStatistics(projectRoot: tempDir)
        let learning = LearningSystem(corrections: corrections, statistics: statistics)
        let violation = createTestViolation(ruleId: "force-unwrap", line: 10)

        await learning.recordFeedback(for: violation, feedback: .used)
        await learning.recordFeedback(for: violation, feedback: .fixApplied)
        await learning.recordFeedback(for: violation, feedback: .unused)
        await learning.recordFeedback(for: violation, feedback: .fixRejected)

        let combinedResult = await learning.ruleStatistics(forRule: violation.ruleId)
        let combined = try XCTUnwrap(combinedResult)
        XCTAssertEqual(combined.truePositives, 2)
        XCTAssertEqual(combined.falsePositives, 2)
        XCTAssertEqual(combined.accuracy, 0.5, accuracy: 0.001)

        let statisticsOnly = PatternStatistics(projectRoot: tempDir)
        await statisticsOnly.recordFeedback(
            ruleId: "legacy-rule",
            patternHash: nil,
            isPositive: true
        )
        await statisticsOnly.recordFeedback(
            ruleId: "legacy-rule",
            patternHash: nil,
            isPositive: true,
            isFix: true
        )
        let legacyLearning = LearningSystem(
            corrections: LearnedCorrections(projectRoot: tempDir),
            statistics: statisticsOnly
        )

        let legacyResult = await legacyLearning.ruleStatistics(forRule: "legacy-rule")
        let legacy = try XCTUnwrap(legacyResult)
        XCTAssertEqual(legacy.truePositives, 2)
        XCTAssertEqual(legacy.falsePositives, 0)
        XCTAssertEqual(legacy.accuracy, 1.0, accuracy: 0.001)
    }

    func testPruningRebuildsAffectedStatisticsFromRemainingCorrections() async throws {
        let oldPattern = String(repeating: "a", count: 64)
        let currentPattern = String(repeating: "b", count: 64)
        let oldEntry = LearnedCorrections.CorrectionEntry(
            violationId: "old",
            ruleId: "shared-rule",
            filePath: "/old.swift",
            line: 1,
            feedback: .unused,
            timestamp: Date(timeIntervalSince1970: 0),
            source: "test",
            contextHash: oldPattern
        )
        let currentEntry = LearnedCorrections.CorrectionEntry(
            violationId: "current",
            ruleId: "shared-rule",
            filePath: "/current.swift",
            line: 2,
            feedback: .used,
            timestamp: Date(timeIntervalSince1970: 4_102_444_800),
            source: "test",
            contextHash: currentPattern
        )
        try writeCorrectionFixture([oldEntry, currentEntry])

        let corrections = LearnedCorrections(projectRoot: tempDir)
        try await corrections.load()
        let statistics = PatternStatistics(projectRoot: tempDir)
        await statistics.recordFeedback(
            ruleId: "shared-rule",
            patternHash: oldPattern,
            isPositive: false
        )
        await statistics.recordFeedback(
            ruleId: "shared-rule",
            patternHash: currentPattern,
            isPositive: true
        )
        await statistics.recordFeedback(
            ruleId: "legacy-rule",
            patternHash: "legacy-pattern",
            isPositive: false
        )
        let learning = LearningSystem(corrections: corrections, statistics: statistics)

        await learning.pruneOldData(olderThan: 30)

        let remaining = await corrections.allCorrections()
        XCTAssertEqual(remaining.map(\.violationId), ["current"])
        let sharedRule = await statistics.statistics(forRule: "shared-rule")
        let oldPatternStatistics = await statistics.statistics(forPattern: oldPattern)
        let currentPatternStatistics = await statistics.statistics(forPattern: currentPattern)
        let legacyRule = await statistics.statistics(forRule: "legacy-rule")
        XCTAssertEqual(sharedRule?.truePositives, 1)
        XCTAssertEqual(sharedRule?.falsePositives, 0)
        XCTAssertNil(oldPatternStatistics)
        XCTAssertEqual(currentPatternStatistics?.positiveCount, 1)
        XCTAssertEqual(legacyRule?.falsePositives, 1)

        try await learning.save()
        let reloaded = LearningSystem(projectRoot: tempDir)
        try await reloaded.load()
        let reloadedRule = await reloaded.statistics.statistics(forRule: "shared-rule")
        let reloadedOldPattern = await reloaded.statistics.statistics(forPattern: oldPattern)
        XCTAssertEqual(reloadedRule?.truePositives, 1)
        XCTAssertEqual(reloadedRule?.falsePositives, 0)
        XCTAssertNil(reloadedOldPattern)
    }

    func testLearningSystemAppliesLearning() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)
        let statistics = PatternStatistics(projectRoot: tempDir)
        let learning = LearningSystem(corrections: corrections, statistics: statistics)

        // Create a pattern that should be suppressed
        let violation = createTestViolation(ruleId: "bad_rule", line: 1)

        // Record multiple false positives for this pattern
        for _ in 0..<5 {
            await learning.recordFeedback(for: violation, feedback: .unused)
        }

        let filtered = await learning.applyLearning(to: [violation])
        XCTAssertTrue(filtered.isEmpty)
    }

    func testDisabledLearningSystemPassesThrough() async throws {
        let learning = LearningSystem(projectRoot: tempDir, enabled: false)

        let violation = createTestViolation(ruleId: "test", line: 1)

        // Recording should be no-op
        await learning.recordFeedback(for: violation, feedback: .used)

        let stats = await learning.overallStatistics()
        XCTAssertEqual(stats.totalFeedbackEntries, 0)

        // Apply learning should pass through all violations
        let filtered = await learning.applyLearning(to: [violation])
        XCTAssertEqual(filtered.count, 1)
    }

    func testLearningCannotSuppressDeterministicGateableFindings() async throws {
        let corrections = LearnedCorrections(projectRoot: tempDir)
        let statistics = PatternStatistics(projectRoot: tempDir)
        let learning = LearningSystem(corrections: corrections, statistics: statistics)
        let advisory = createTestViolation(ruleId: "force-unwrap", line: 1)
        let deterministic = Violation(
            ruleId: advisory.ruleId,
            category: advisory.category,
            severity: .error,
            message: advisory.message,
            location: advisory.location,
            evidence: .deterministic,
            provenance: .syntax,
            gateable: true
        )

        for _ in 0..<5 {
            await learning.recordFeedback(for: deterministic, feedback: .unused)
        }

        let filtered = await learning.applyLearning(to: [deterministic])
        XCTAssertEqual(filtered, [deterministic])
    }
}
