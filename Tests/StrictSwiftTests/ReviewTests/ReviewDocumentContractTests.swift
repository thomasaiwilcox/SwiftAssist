import Foundation
import XCTest
@testable import SwiftAssistCore

final class ReviewDocumentContractTests: XCTestCase {
    func testPolicyLoaderRejectsUnknownKeysAndDoesNotInventBudgets() throws {
        let fixture = try ChangeReviewFixture()
        defer { fixture.cleanup() }
        let valid = fixture.candidate.appendingPathComponent("policy.yml")
        try Data("""
        schema: 1
        format: swiftassist-review-policy
        """.utf8).write(to: valid)
        XCTAssertNil(try ReviewDocumentLoader.loadPolicy(from: valid).budgets)

        let invalid = fixture.candidate.appendingPathComponent("invalid.yml")
        try Data("""
        schema: 1
        format: swiftassist-review-policy
        mystery: true
        """.utf8).write(to: invalid)
        XCTAssertThrowsError(try ReviewDocumentLoader.loadPolicy(from: invalid))

        let escaping = fixture.candidate.appendingPathComponent("escaping-feature.yml")
        try Data("""
        schema: 1
        format: swiftassist-feature-specification
        id: escaping-feature
        scope: { allowedPaths: [../Outside/**] }
        requirements: []
        constraints: []
        """.utf8).write(to: escaping)
        XCTAssertThrowsError(try ReviewDocumentLoader.loadSpecification(from: escaping))

        let malformedConstraint = fixture.candidate.appendingPathComponent("malformed-feature.yml")
        try Data("""
        schema: 1
        format: swiftassist-feature-specification
        id: malformed-feature
        requirements: []
        constraints:
          - id: missing-import
            kind: forbidden-import
            paths: [Sources/**]
        """.utf8).write(to: malformedConstraint)
        XCTAssertThrowsError(try ReviewDocumentLoader.loadSpecification(from: malformedConstraint))

        let legacy = fixture.candidate.appendingPathComponent(".strictswift/review.yml")
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("schema: 1\nformat: swiftassist-review-policy\n".utf8).write(to: legacy)
        XCTAssertNotNil(try ReviewDocumentLoader.discoverPolicy(in: fixture.candidate))
    }

    func testBoundedReportIsDeterministicAndRetainsCompleteArtifact() async throws {
        let fixture = try ChangeReviewFixture()
        defer { fixture.cleanup() }
        try fixture.write("Sources/App/Value.swift", in: fixture.candidate, source: "public struct Value {}\n")
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
        ))
        let writer = BoundedReportWriter()
        let first = try writer.render(report, budgetBytes: 512, projectRoot: fixture.candidate)
        let second = try writer.render(report, budgetBytes: 512, projectRoot: fixture.candidate)
        XCTAssertEqual(first, second)
        let reference = try JSONDecoder().decode(BoundedArtifactReport.self, from: Data(first.utf8))
        let artifactURL = fixture.candidate.appendingPathComponent(reference.artifact.path)
        let artifact = try readTestArtifact(from: artifactURL)
        XCTAssertEqual(artifact.count, reference.artifact.byteCount)
        XCTAssertEqual(SHA256Digest.hexDigest(artifact), reference.artifact.sha256)
        XCTAssertNoThrow(try JSONDecoder().decode(ChangeReviewReport.self, from: artifact))
    }

    func testPersistedReviewRejectsNestedUnknownKeysAndBrokenBinding() async throws {
        let fixture = try ChangeReviewFixture()
        defer { fixture.cleanup() }
        try fixture.write("Sources/App/Value.swift", in: fixture.candidate, source: "struct Value {}\n")
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
        ))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let validURL = fixture.candidate.appendingPathComponent("review.json")
        try encoder.encode(report).write(to: validURL)
        XCTAssertNoThrow(try ReviewArtifactLoader.loadChangeReview(from: validURL))

        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(report)) as? [String: Any]
        )
        var metrics = try XCTUnwrap(object["metrics"] as? [String: Any])
        metrics["mystery"] = 1
        object["metrics"] = metrics
        let unknownURL = fixture.candidate.appendingPathComponent("unknown.json")
        try JSONSerialization.data(withJSONObject: object).write(to: unknownURL)
        XCTAssertThrowsError(try ReviewArtifactLoader.loadChangeReview(from: unknownURL))

        object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(report)) as? [String: Any])
        object["candidateSourceSnapshotSHA256"] = String(repeating: "f", count: 64)
        let brokenURL = fixture.candidate.appendingPathComponent("broken.json")
        try JSONSerialization.data(withJSONObject: object).write(to: brokenURL)
        XCTAssertThrowsError(try ReviewArtifactLoader.loadChangeReview(from: brokenURL))
    }

    func testProposalShapedPolicyAndFeatureDocumentsDecodeStrictly() throws {
        let fixture = try ChangeReviewFixture()
        defer { fixture.cleanup() }
        let policyURL = fixture.candidate.appendingPathComponent("review.yml")
        try Data("""
        schema: 1
        format: swiftassist-review-policy
        budgets:
          maximumAddedSwiftFiles: 6
          maximumSyntaxPublicAPIGrowth: 2
        patterns:
          - id: repository
            subjects: [{ module: Domain, nameSuffix: Repository }]
            exemplars: [{ module: Domain, symbol: TaskRepository }]
            compare: [declaration-kind, isolation, method-effects, syntax-public-surface]
        exceptions:
          - id: legacy
            check: pattern-divergence
            symbols: [LegacyRepository]
            rationale: Compatibility boundary.
            approvedBy: adr-12
            reviewAfter: 2027-01-01
        testRunners:
          - id: package-tests
            kind: swiftpm
            timeoutSeconds: 600
        """.utf8).write(to: policyURL)
        let policy = try ReviewDocumentLoader.loadPolicy(from: policyURL)
        XCTAssertEqual(policy.patterns.first?.id, "repository")
        XCTAssertEqual(policy.testRunners.first?.kind, .swiftpm)

        let featureURL = fixture.candidate.appendingPathComponent("feature.yml")
        try Data("""
        schema: 1
        format: swiftassist-feature-specification
        id: environmental-filtering
        summary: Filter tasks using environmental context.
        scope:
          allowedPaths: [Sources/Context/**, Tests/ContextTests/**]
        requirements:
          - id: missing-data
            statement: Missing data remains permissive.
        constraints:
          - id: no-weatherkit
            kind: forbidden-import
            paths: [Sources/Domain/**]
            value: WeatherKit
        requiredEvidence:
          - id: missing-data-test
            requirement: missing-data
            kind: test-runner
            runner: package-tests
            selector: ContextTests/missingData
        """.utf8).write(to: featureURL)
        let feature = try ReviewDocumentLoader.loadSpecification(from: featureURL)
        XCTAssertEqual(feature.feature, "environmental-filtering")
        XCTAssertEqual(feature.requiredEvidence?.first?.runner, "package-tests")
    }
}
