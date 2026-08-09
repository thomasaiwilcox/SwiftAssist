import XCTest
@testable import SwiftAssistCore

final class AnalysisRunnerTests: XCTestCase {
    private var tempDir: URL!
    private var testSourceDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        testSourceDir = tempDir.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: testSourceDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        super.tearDown()
    }

    func testAnalysisRunnerReportsViolationsAndLearningStatistics() async throws {
        try writeSource("""
        let value: String? = "test"
        let unwrapped = value!
        """)
        let runner = makeRunner(learning: makeLearningSystem())

        let result = try await runner.analyze(paths: [testSourceDir.path])
        let statistics = try XCTUnwrap(result.learningStats)

        XCTAssertTrue(result.violations.contains { $0.ruleId == "force-unwrap" })
        XCTAssertEqual(result.rawViolationCount, result.violations.count)
        XCTAssertEqual(statistics.totalViolationsTracked, result.rawViolationCount)
    }

    func testAnalysisRunnerSuppressesLearnedAdvisory() async throws {
        try writeSource("""
        @PerformanceCritical
        func process(_ values: [Int]) {
            for _ in values {
                consume([])
                consume([:])
                consume([])
                consume([:])
                consume([])
            }
        }
        """)
        let runner = makeRunner(
            learning: makeLearningSystem(),
            explicitlyEnabledRules: ["repeated-allocation"]
        )
        let initialResult = try await runner.analyze(paths: [testSourceDir.path])
        let advisory = try XCTUnwrap(
            initialResult.violations.first { $0.ruleId == "repeated-allocation" },
            "Expected repeated-allocation; emitted \(initialResult.violations.map(\.ruleId))"
        )
        XCTAssertFalse(advisory.gateable)

        for _ in 0..<3 {
            try await runner.recordFeedback(for: advisory, feedback: .unused)
        }

        let learnedResult = try await runner.analyze(paths: [testSourceDir.path])

        XCTAssertEqual(learnedResult.rawViolationCount, initialResult.rawViolationCount)
        XCTAssertFalse(learnedResult.violations.contains { $0.ruleId == advisory.ruleId })
        XCTAssertGreaterThan(learnedResult.suppressedCount, 0)
    }

    func testAnalysisRunnerWithoutLearningSystem() async throws {
        try writeSource("let value = 42")

        let result = try await makeRunner(learning: nil).analyze(paths: [testSourceDir.path])

        XCTAssertNil(result.learningStats)
        XCTAssertEqual(result.suppressedCount, 0)
    }

    func testAnalysisRunnerLearningStatsPopulated() async throws {
        let learning = makeLearningSystem()
        _ = await learning.corrections.recordFeedback(
            violationId: "test-1",
            ruleId: "force-unwrap",
            filePath: "/test.swift",
            line: 1,
            feedback: .used
        )
        _ = await learning.corrections.recordFeedback(
            violationId: "test-2",
            ruleId: "data-race",
            filePath: "/test.swift",
            line: 2,
            feedback: .unused
        )
        await learning.statistics.recordViolationReported(ruleId: "force-unwrap")
        try writeSource("let value = 42")

        let result = try await makeRunner(learning: learning).analyze(paths: [testSourceDir.path])
        let statistics = try XCTUnwrap(result.learningStats)

        XCTAssertEqual(statistics.totalFeedbackEntries, 2)
        XCTAssertEqual(statistics.rulesWithFeedback, 2)
    }

    func testAnalysisRunnerRecordsFeedback() async throws {
        let learning = makeLearningSystem()
        let runner = makeRunner(learning: learning)
        let violation = createTestViolation(ruleId: "force-unwrap", line: 10)

        try await runner.recordFeedback(for: violation, feedback: .used, note: "Valid finding")

        let corrections = await learning.corrections.allCorrections()
        let correction = try XCTUnwrap(corrections.first)
        XCTAssertEqual(corrections.count, 1)
        XCTAssertEqual(correction.feedback, .used)
        XCTAssertEqual(correction.note, "Valid finding")
    }

    func testAnalysisRunnerWithDisabledLearning() async throws {
        try writeSource("let value = 42")
        let learning = makeLearningSystem(enabled: false)

        let result = try await makeRunner(learning: learning).analyze(paths: [testSourceDir.path])
        let statistics = try XCTUnwrap(result.learningStats)

        XCTAssertEqual(statistics.totalFeedbackEntries, 0)
        XCTAssertEqual(result.suppressedCount, 0)
    }

    func testAnalysisRunnerPropagatesLearningPersistenceFailure() async throws {
        try writeSource("let value: String? = nil\nlet unwrapped = value!\n")
        let blockingFile = tempDir.appendingPathComponent("not-a-directory")
        try Data().write(to: blockingFile)
        let learning = LearningSystem(
            corrections: LearnedCorrections(
                storageURL: tempDir.appendingPathComponent("corrections.json")
            ),
            statistics: PatternStatistics(
                storageURL: blockingFile.appendingPathComponent("statistics.json")
            )
        )

        do {
            _ = try await makeRunner(learning: learning).analyze(paths: [testSourceDir.path])
            XCTFail("Expected learning persistence to fail")
        } catch {
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
    }

    private func writeSource(_ source: String, named fileName: String = "Test.swift") throws {
        try source.write(
            to: testSourceDir.appendingPathComponent(fileName),
            atomically: true,
            encoding: .utf8
        )
    }

    private func makeLearningSystem(enabled: Bool = true) -> LearningSystem {
        LearningSystem(
            corrections: LearnedCorrections(projectRoot: tempDir),
            statistics: PatternStatistics(projectRoot: tempDir),
            enabled: enabled
        )
    }

    private func makeRunner(
        learning: LearningSystem?,
        explicitlyEnabledRules: Set<String> = []
    ) -> AnalysisRunner {
        let ruleSettings = Dictionary(uniqueKeysWithValues: explicitlyEnabledRules.map {
            ($0, RuleSpecificConfiguration(ruleId: $0, enabled: true))
        })
        return AnalysisRunner(
            configuration: Configuration(
                profile: .critical,
                advanced: AdvancedConfiguration(ruleSettings: ruleSettings),
                semanticMode: .off
            ),
            cache: nil,
            learning: learning,
            projectRoot: tempDir,
            sourceRole: .production,
            targetName: "AnalysisRunnerFixture"
        )
    }

    private func createTestViolation(ruleId: String, line: Int) -> Violation {
        Violation(
            ruleId: ruleId,
            category: .safety,
            severity: .warning,
            message: "Test violation",
            location: Location(
                file: URL(fileURLWithPath: "/test/file.swift"),
                line: line,
                column: 1
            )
        )
    }
}
