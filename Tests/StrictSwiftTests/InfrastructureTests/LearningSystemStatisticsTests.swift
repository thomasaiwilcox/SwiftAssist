import Foundation
import XCTest
@testable import SwiftAssistCore

extension LearningSystemTests {
    // MARK: - PatternStatistics Tests

    func testPatternPruningIgnoresNonpositiveRetentionPeriods() async {
        let statistics = PatternStatistics(projectRoot: tempDir)
        await statistics.recordFeedback(
            ruleId: "rule1",
            patternHash: "pattern1",
            isPositive: false
        )

        await statistics.pruneStalePatterns(olderThan: 0)
        await statistics.pruneStalePatterns(olderThan: -1)

        let rule = await statistics.statistics(forRule: "rule1")
        let pattern = await statistics.statistics(forPattern: "pattern1")
        XCTAssertEqual(rule?.falsePositives, 1)
        XCTAssertEqual(pattern?.negativeCount, 1)
    }

    func testRecordViolationReported() async throws {
        let stats = PatternStatistics(projectRoot: tempDir)

        await stats.recordViolationReported(ruleId: "rule1", patternHash: "pattern1")
        await stats.recordViolationReported(ruleId: "rule1", patternHash: "pattern1")
        await stats.recordViolationReported(ruleId: "rule1", patternHash: "pattern2")

        let ruleStats = await stats.statistics(forRule: "rule1")
        XCTAssertEqual(ruleStats?.totalReported, 3)

        let pattern1 = await stats.statistics(forPattern: "pattern1")
        XCTAssertEqual(pattern1?.occurrences, 2)
    }

    func testRecordFeedbackUpdatesStatistics() async throws {
        let stats = PatternStatistics(projectRoot: tempDir)

        await stats.recordFeedback(ruleId: "rule1", patternHash: "p1", isPositive: true, isFix: false)
        await stats.recordFeedback(ruleId: "rule1", patternHash: "p1", isPositive: false, isFix: false)

        let ruleStats = await stats.statistics(forRule: "rule1")
        XCTAssertEqual(ruleStats?.truePositives, 1)
        XCTAssertEqual(ruleStats?.falsePositives, 1)
        XCTAssertEqual(ruleStats?.accuracy ?? 0, 0.5, accuracy: 0.01)
    }

    func testPatternSuppressionThreshold() async throws {
        let stats = PatternStatistics(projectRoot: tempDir)
        let patternHash = "bad-pattern"

        // Initially not suppressed
        let notSuppressed = await stats.shouldSuppressPattern(patternHash)
        XCTAssertFalse(notSuppressed)

        // Add mostly negative feedback (3+ samples, <50% accuracy)
        await stats.recordFeedback(ruleId: "r1", patternHash: patternHash, isPositive: true)
        await stats.recordFeedback(ruleId: "r1", patternHash: patternHash, isPositive: false)
        await stats.recordFeedback(ruleId: "r1", patternHash: patternHash, isPositive: false)
        await stats.recordFeedback(ruleId: "r1", patternHash: patternHash, isPositive: false)

        // Now should be suppressed (1 positive, 3 negative = 25% accuracy)
        let suppressed = await stats.shouldSuppressPattern(patternHash)
        XCTAssertTrue(suppressed)
    }

    func testConfidenceMultiplierForRule() async throws {
        let stats = PatternStatistics(projectRoot: tempDir)

        // Unknown rule should have multiplier of 1.0
        let unknown = await stats.confidenceMultiplier(forRule: "unknown")
        XCTAssertEqual(unknown, 1.0)

        // Rule with good accuracy should have high multiplier
        for _ in 0..<20 {
            await stats.recordFeedback(ruleId: "good", patternHash: nil, isPositive: true)
        }
        let good = await stats.confidenceMultiplier(forRule: "good")
        XCTAssertGreaterThan(good, 0.9)
    }

    func testSaveAndLoadStatistics() async throws {
        let stats = PatternStatistics(projectRoot: tempDir)

        await stats.recordViolationReported(ruleId: "rule1")
        await stats.recordFeedback(ruleId: "rule1", patternHash: "p1", isPositive: true)

        try await stats.save()

        let loaded = PatternStatistics(projectRoot: tempDir)
        try await loaded.load()

        let ruleStats = await loaded.statistics(forRule: "rule1")
        XCTAssertEqual(ruleStats?.totalReported, 1)
        XCTAssertEqual(ruleStats?.truePositives, 1)
    }

    func testStatisticsLoadRejectsDuplicateIdentitiesWithoutMutatingState() async throws {
        let statistics = PatternStatistics(projectRoot: tempDir)
        await statistics.recordFeedback(
            ruleId: "existing-rule",
            patternHash: "existing-pattern",
            isPositive: true
        )

        let duplicateRule = PatternStatistics.RuleStatistics(ruleId: "duplicate-rule")
        try writeStatisticsFixture(
            rules: [duplicateRule, duplicateRule],
            patterns: []
        )
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "ruleStatistics.ruleId"
        )

        let patternRule = PatternStatistics.RuleStatistics(ruleId: "pattern-rule")
        let duplicatePattern = PatternStatistics.PatternStats(
            patternHash: "duplicate-pattern",
            ruleId: patternRule.ruleId
        )
        try writeStatisticsFixture(
            rules: [patternRule],
            patterns: [duplicatePattern, duplicatePattern]
        )
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "patternStatistics.patternHash"
        )

        var duplicateBucketRule = PatternStatistics.RuleStatistics(ruleId: "bucket-rule")
        duplicateBucketRule.windowedAccuracy.dailyBuckets = [
            .init(dayKey: 1, positiveCount: 1, negativeCount: 0),
            .init(dayKey: 1, positiveCount: 0, negativeCount: 1),
        ]
        try writeStatisticsFixture(rules: [duplicateBucketRule], patterns: [])
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "windowedAccuracy.dailyBuckets.dayKey"
        )

        let existingRule = await statistics.statistics(forRule: "existing-rule")
        let existingPattern = await statistics.statistics(forPattern: "existing-pattern")
        let rejectedRule = await statistics.statistics(forRule: "duplicate-rule")
        let rejectedPattern = await statistics.statistics(forPattern: "duplicate-pattern")
        XCTAssertEqual(existingRule?.truePositives, 1)
        XCTAssertEqual(existingPattern?.positiveCount, 1)
        XCTAssertNil(rejectedRule)
        XCTAssertNil(rejectedPattern)
    }

    func testStatisticsLoadRejectsInvalidValuesWithoutMutatingState() async throws {
        let statistics = PatternStatistics(projectRoot: tempDir)
        await statistics.recordFeedback(
            ruleId: "existing-rule",
            patternHash: "existing-pattern",
            isPositive: true
        )

        try writeStatisticsFixture(version: 2, rules: [], patterns: [])
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "version"
        )

        var negativeRule = PatternStatistics.RuleStatistics(ruleId: "negative-rule")
        negativeRule.totalReported = -1
        try writeStatisticsFixture(rules: [negativeRule], patterns: [])
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "ruleStatistics.totalReported"
        )

        var negativeBucketRule = PatternStatistics.RuleStatistics(ruleId: "bucket-rule")
        negativeBucketRule.windowedAccuracy.dailyBuckets = [
            .init(dayKey: 1, positiveCount: -1, negativeCount: 0),
        ]
        try writeStatisticsFixture(rules: [negativeBucketRule], patterns: [])
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "windowedAccuracy.dailyBuckets.positiveCount"
        )

        let patternRule = PatternStatistics.RuleStatistics(ruleId: "pattern-rule")
        var negativePattern = PatternStatistics.PatternStats(
            patternHash: "negative-pattern",
            ruleId: patternRule.ruleId
        )
        negativePattern.occurrences = -1
        try writeStatisticsFixture(rules: [patternRule], patterns: [negativePattern])
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "patternStatistics.occurrences"
        )

        let orphanPattern = PatternStatistics.PatternStats(
            patternHash: "orphan-pattern",
            ruleId: "missing-rule"
        )
        try writeStatisticsFixture(rules: [patternRule], patterns: [orphanPattern])
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "patternStatistics.ruleId"
        )

        var overflowingRule = PatternStatistics.RuleStatistics(ruleId: "overflow-rule")
        overflowingRule.truePositives = Int.max
        overflowingRule.falsePositives = 1
        try writeStatisticsFixture(rules: [overflowingRule], patterns: [])
        assertLearningDataCorruption(
            await statisticsLoadError(statistics),
            field: "ruleStatistics.falsePositives"
        )

        let existingRule = await statistics.statistics(forRule: "existing-rule")
        let existingPattern = await statistics.statistics(forPattern: "existing-pattern")
        let rejectedRule = await statistics.statistics(forRule: "negative-rule")
        let rejectedPattern = await statistics.statistics(forPattern: "orphan-pattern")
        XCTAssertEqual(existingRule?.truePositives, 1)
        XCTAssertEqual(existingPattern?.positiveCount, 1)
        XCTAssertNil(rejectedRule)
        XCTAssertNil(rejectedPattern)
    }
}
