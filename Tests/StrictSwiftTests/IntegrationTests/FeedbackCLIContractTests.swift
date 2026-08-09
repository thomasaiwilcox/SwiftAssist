import Foundation
@testable import SwiftAssistCore
import XCTest

final class FeedbackCLIContractTests: XCTestCase {
    private struct SeededFeedbackSnapshot {
        let correctionStore: URL
        let correctionData: Data
        let statisticsStore: URL
        let statisticsData: Data
    }

    func testFeedbackRejectsInvalidBoundsBeforeLoadingRepositoryData() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-feedback-bounds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let commands = [
            (["feedback", "--list", "--limit=-1"], "--limit must be greater than zero."),
            (["feedback", "--prune-older-than=-1"], "--prune-older-than must be greater than zero."),
        ]
        for (arguments, expected) in commands {
            let diagnostic = try rejectionDiagnostic(for: arguments, in: root)
            XCTAssertTrue(diagnostic.contains(expected), diagnostic)
        }

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent(".swiftassist").path)
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent(".strictswift").path)
        )
    }

    func testFeedbackRejectsAmbiguousOrIncompleteCommandStatesOnStandardError() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-feedback-contract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let commands = [
            (["feedback"], "A violation ID is required"),
            (["feedback", "abc123"], "A feedback type is required"),
            (["feedback", "abc123", "unknown"], "Unknown feedback type 'unknown'"),
            (["feedback", "--stats", "--list"], "Feedback modes are mutually exclusive"),
            (["feedback", "abc123", "used", "--stats"], "Positional feedback arguments cannot be combined"),
            (["feedback", "--stats", "--rule", "force-unwrap"], "--rule requires --list"),
            (["feedback", "--stats", "--note", "ignored"], "--note and --source apply only"),
            (["feedback", "abc123", "used", "--source", "robot"], "--source must be user, agent, or ci"),
            (["feedback", "--clear"], "--clear requires --confirm-clear"),
            (["feedback", "--confirm-clear"], "--confirm-clear requires --clear"),
        ]
        for (arguments, expected) in commands {
            let diagnostic = try rejectionDiagnostic(for: arguments, in: root)
            XCTAssertTrue(diagnostic.contains(expected), diagnostic)
        }

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent(".swiftassist").path)
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent(".strictswift").path)
        )
    }

    func testFeedbackClearRequiresExplicitConfirmationAndPreservesRejectedData() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-feedback-clear-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let seededFeedback = try seedFeedback(in: root)

        let rejection = try runCLI(["feedback", "--clear"], in: root)
        XCTAssertNotEqual(rejection.status, 0)
        XCTAssertTrue(rejection.stdout.isEmpty)
        XCTAssertTrue(
            rejection.stderr.contains("--clear requires --confirm-clear"),
            rejection.stderr
        )
        XCTAssertTrue(
            try FileContentVerifier.contentsOfFile(
                at: seededFeedback.correctionStore,
                equalTo: seededFeedback.correctionData
            )
        )
        XCTAssertTrue(
            try FileContentVerifier.contentsOfFile(
                at: seededFeedback.statisticsStore,
                equalTo: seededFeedback.statisticsData
            )
        )

        let confirmed = try runCLI(
            ["feedback", "--clear", "--confirm-clear"],
            in: root
        )
        XCTAssertEqual(confirmed.status, 0, confirmed.stderr)
        XCTAssertEqual(confirmed.stderr, "")
        XCTAssertEqual(confirmed.stdoutText, "✅ All feedback data cleared\n")

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: readTestArtifact(from: seededFeedback.correctionStore)
            ) as? [String: Any]
        )
        let corrections = try XCTUnwrap(object["corrections"] as? [[String: Any]])
        XCTAssertTrue(corrections.isEmpty)

        let statisticsObject = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: readTestArtifact(from: seededFeedback.statisticsStore)
            ) as? [String: Any]
        )
        XCTAssertTrue(
            try XCTUnwrap(statisticsObject["ruleStatistics"] as? [[String: Any]]).isEmpty
        )
        XCTAssertTrue(
            try XCTUnwrap(statisticsObject["patternStatistics"] as? [[String: Any]]).isEmpty
        )
    }

    func testFeedbackRejectsUnknownViolationWithoutMutatingLearningData() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-feedback-evidence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let seededFeedback = try seedFeedback(in: root)

        let rejection = try runCLI(
            ["feedback", "missing-stable-id", "unused"],
            in: root
        )
        XCTAssertNotEqual(rejection.status, 0)
        XCTAssertTrue(rejection.stdout.isEmpty)
        XCTAssertTrue(
            rejection.stderr.contains("Violation ID was not found in the last analysis cache"),
            rejection.stderr
        )
        XCTAssertTrue(
            try FileContentVerifier.contentsOfFile(
                at: seededFeedback.correctionStore,
                equalTo: seededFeedback.correctionData
            )
        )
        XCTAssertTrue(
            try FileContentVerifier.contentsOfFile(
                at: seededFeedback.statisticsStore,
                equalTo: seededFeedback.statisticsData
            )
        )

        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: seededFeedback.correctionData) as? [String: Any]
        )
        let corrections = try XCTUnwrap(object["corrections"] as? [[String: Any]])
        XCTAssertEqual(corrections.count, 1)
        XCTAssertNotEqual(corrections[0]["ruleId"] as? String, "unknown")
        XCTAssertNotEqual(corrections[0]["filePath"] as? String, "unknown")
    }

    func testFeedbackRequiresARefreshedCacheForContextBoundLearning() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-feedback-legacy-cache-\(UUID().uuidString)")
        let sources = root.appendingPathComponent("Sources/FeedbackFixture")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: root) }

        let source = sources.appendingPathComponent("FeedbackFixture.swift")
        try "func unwrap(_ value: Int?) -> Int { value! }\n"
            .write(to: source, atomically: true, encoding: .utf8)
        let analysis = try runCLI(
            [
                "check", "--scope", "all", "--semantic", "off",
                "--format", "json", "--fail-on-error", "false", "--no-cache",
                source.path,
            ],
            in: root
        )
        XCTAssertEqual(analysis.status, 0, analysis.stderr)

        let cacheURL = root.appendingPathComponent(".swiftassist-last-run.json")
        var cache = try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: cacheURL)) as? [String: Any]
        )
        var violations = try XCTUnwrap(cache["violations"] as? [String: Any])
        let violationId = try XCTUnwrap(violations.keys.sorted().first)
        var violation = try XCTUnwrap(violations[violationId] as? [String: Any])
        XCTAssertNotNil(violation.removeValue(forKey: "contextHash"))
        violations[violationId] = violation
        cache["violations"] = violations
        try JSONSerialization.data(withJSONObject: cache, options: [.sortedKeys])
            .write(to: cacheURL, options: .atomic)

        let rejection = try runCLI(["feedback", violationId, "used"], in: root)
        XCTAssertNotEqual(rejection.status, 0)
        XCTAssertTrue(rejection.stdout.isEmpty)
        XCTAssertTrue(
            rejection.stderr.contains("last analysis cache predates context-bound feedback"),
            rejection.stderr
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(".strictswift-corrections.json").path
            )
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(PatternStatistics.defaultFileName).path
            )
        )
    }

    private func rejectionDiagnostic(
        for arguments: [String],
        in workingDirectory: URL
    ) throws -> String {
        let result = try runCLI(arguments, in: workingDirectory)

        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stdout.isEmpty)
        return result.stderr
    }

    private func seedFeedback(in root: URL) throws -> SeededFeedbackSnapshot {
        let sources = root.appendingPathComponent("Sources/FeedbackFixture")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let source = sources.appendingPathComponent("FeedbackFixture.swift")
        try """
        func unwrap(_ value: Int?) -> Int {
            value!
        }
        """.write(to: source, atomically: true, encoding: .utf8)

        let analysis = try runCLI(
            [
                "check", "--scope", "all", "--semantic", "off",
                "--format", "json", "--fail-on-error", "false", "--no-cache",
                source.path,
            ],
            in: root
        )
        XCTAssertEqual(analysis.status, 0, analysis.stderr)
        XCTAssertEqual(analysis.stderr, "")

        let cacheURL = root.appendingPathComponent(".swiftassist-last-run.json")
        let cache = try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: cacheURL)) as? [String: Any]
        )
        let violations = try XCTUnwrap(cache["violations"] as? [String: Any])
        let violationId = try XCTUnwrap(violations.keys.sorted().first)
        let cachedViolation = try XCTUnwrap(violations[violationId] as? [String: Any])
        let ruleId = try XCTUnwrap(cachedViolation["ruleId"] as? String)
        let contextHash = try XCTUnwrap(cachedViolation["contextHash"] as? String)
        XCTAssertTrue(SHA256Digest.isCanonicalHexDigest(contextHash))

        let repeatedAnalysis = try runCLI(
            [
                "check", "--scope", "all", "--semantic", "off",
                "--format", "json", "--fail-on-error", "false", "--no-cache",
                source.path,
            ],
            in: root
        )
        XCTAssertEqual(repeatedAnalysis.status, 0, repeatedAnalysis.stderr)
        let repeatedCache = try XCTUnwrap(
            JSONSerialization.jsonObject(with: readTestArtifact(from: cacheURL)) as? [String: Any]
        )
        let repeatedViolations = try XCTUnwrap(
            repeatedCache["violations"] as? [String: Any]
        )
        let repeatedViolation = try XCTUnwrap(
            repeatedViolations[violationId] as? [String: Any]
        )
        XCTAssertEqual(repeatedViolation["contextHash"] as? String, contextHash)

        let seed = try runCLI(["feedback", violationId, "used"], in: root)
        XCTAssertEqual(seed.status, 0, seed.stderr)
        XCTAssertEqual(seed.stderr, "")

        let storage = root.appendingPathComponent(".strictswift-corrections.json")
        let storageData = try readTestArtifact(from: storage)
        let storageObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: storageData) as? [String: Any]
        )
        let corrections = try XCTUnwrap(
            storageObject["corrections"] as? [[String: Any]]
        )
        XCTAssertEqual(corrections.first?["contextHash"] as? String, contextHash)

        let statistics = root.appendingPathComponent(PatternStatistics.defaultFileName)
        let statisticsData = try readTestArtifact(from: statistics)
        let statisticsObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: statisticsData) as? [String: Any]
        )
        let ruleStatistics = try XCTUnwrap(
            statisticsObject["ruleStatistics"] as? [[String: Any]]
        )
        let recordedRule = try XCTUnwrap(
            ruleStatistics.first { $0["ruleId"] as? String == ruleId }
        )
        XCTAssertEqual(recordedRule["truePositives"] as? Int, 1)
        XCTAssertEqual(recordedRule["falsePositives"] as? Int, 0)
        XCTAssertEqual(recordedRule["fixesApplied"] as? Int, 0)
        XCTAssertEqual(recordedRule["fixesRejected"] as? Int, 0)

        let patternStatistics = try XCTUnwrap(
            statisticsObject["patternStatistics"] as? [[String: Any]]
        )
        let recordedPattern = try XCTUnwrap(
            patternStatistics.first { $0["patternHash"] as? String == contextHash }
        )
        XCTAssertEqual(recordedPattern["ruleId"] as? String, ruleId)
        XCTAssertEqual(recordedPattern["positiveCount"] as? Int, 1)
        XCTAssertEqual(recordedPattern["negativeCount"] as? Int, 0)
        return SeededFeedbackSnapshot(
            correctionStore: storage,
            correctionData: storageData,
            statisticsStore: statistics,
            statisticsData: statisticsData
        )
    }
}
