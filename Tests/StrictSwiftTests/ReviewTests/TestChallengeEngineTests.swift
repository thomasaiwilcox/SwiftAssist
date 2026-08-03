import Foundation
import XCTest
@testable import SwiftAssistCore

final class TestChallengeEngineTests: XCTestCase {
    func testProcessRunnerDeniesProtectedWriteRoot() throws {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-runner-protection-\(UUID().uuidString)")
        let working = container.appendingPathComponent("working")
        let protected = container.appendingPathComponent("protected")
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: protected, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }
        let destination = protected.appendingPathComponent("value")
        let result = VerificationProcessRunner.run(
            executable: "/bin/sh", arguments: ["-c", "echo changed > '\(destination.path)'"],
            workingDirectory: working, denyNetwork: true,
            denyWritesTo: [protected.resolvingSymlinksInPath()], timeoutSeconds: 10
        )
        XCTAssertNotEqual(result.exitCode, 0, "\(result.output) protected=\(protected.resolvingSymlinksInPath().path) destination=\(destination.path)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path), "protected=\(protected.resolvingSymlinksInPath().path) destination=\(destination.path)")
    }

    func testSelectedEvidenceAndKilledMutationAreCommandBound() async throws {
        let fixture = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: """
            #!/bin/sh
            if /usr/bin/grep -q 'enabled = true' Sources/Tiny/Tiny.swift; then exit 1; fi
            exit 0
            """
        )
        defer { fixture.cleanup() }
        let policy = fixture.policy(timeout: 10)
        let specification = fixture.specification()
        let review = try await fixture.review(policy: policy, specification: specification)
        let beforeHash = try ChangeReviewEngine().repositoryContentSHA256(at: fixture.candidate)

        let report = try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: fixture.candidate, review: review, maximumMutations: 1,
            operatorIDs: ["boolean-literal"], timeoutSeconds: 20,
            testMode: .selected, policy: policy, specification: specification
        ))

        XCTAssertTrue(report.baselineTestsPassed)
        XCTAssertEqual(
            report.mutations.first?.outcome, .killed,
            report.mutations.first?.commands.map(\.outputExcerpt).joined(separator: "\n") ?? ""
        )
        XCTAssertEqual(report.mutations.first?.commands.map(\.phase), [.parse, .build, .test])
        XCTAssertEqual(report.requirementEvidence.first?.outcome, .satisfied)
        XCTAssertEqual(report.requirementEvidence.first?.acceptedEvidence.first?.evidenceID, "enabled-test")
        XCTAssertTrue(report.controlCommands.allSatisfy { SHA256Digest.isCanonicalHexDigest($0.outputSHA256) })
        XCTAssertEqual(try ChangeReviewEngine().repositoryContentSHA256(at: fixture.candidate), beforeHash)
        XCTAssertNoThrow(try report.validateContract())

        let artifactURL = fixture.root.appendingPathComponent("challenge.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(report).write(to: artifactURL)
        XCTAssertNoThrow(try ReviewArtifactLoader.loadTestChallenge(from: artifactURL))
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(report)) as? [String: Any]
        )
        var mutations = try XCTUnwrap(object["mutations"] as? [[String: Any]])
        mutations[0]["mystery"] = true
        object["mutations"] = mutations
        try JSONSerialization.data(withJSONObject: object).write(to: artifactURL)
        XCTAssertThrowsError(try ReviewArtifactLoader.loadTestChallenge(from: artifactURL))
    }

    func testSurvivedTimedOutCompileInvalidAndUnassessableRemainDistinct() async throws {
        let survivor = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 0\n"
        )
        defer { survivor.cleanup() }
        let survivorReport = try await survivor.challenge(operatorID: "boolean-literal")
        XCTAssertEqual(survivorReport.mutations.first?.outcome, .survived)

        let timeout = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: """
            #!/bin/sh
            if /usr/bin/grep -q 'enabled = true' Sources/Tiny/Tiny.swift; then /bin/sleep 3; fi
            exit 0
            """
        )
        defer { timeout.cleanup() }
        let temporaryWorkspacesBefore = verificationWorkspaceContainers()
        let timeoutReport = try await timeout.challenge(operatorID: "boolean-literal", runnerTimeout: 1)
        XCTAssertEqual(timeoutReport.mutations.first?.outcome, .timedOut)
        XCTAssertTrue(verificationWorkspaceContainers().subtracting(temporaryWorkspacesBefore).isEmpty)

        let compileInvalid = try ChallengeFixture(
            beforeSource: "struct Marker {}\nfunc < (lhs: Marker, rhs: Marker) -> Bool { true }\npublic func result() -> Bool { Marker() < Marker() }\n",
            candidateSource: "struct Marker {}\nfunc < (lhs: Marker, rhs: Marker) -> Bool { false }\npublic func result() -> Bool { Marker() < Marker() }\n",
            script: "#!/bin/sh\nexit 0\n"
        )
        defer { compileInvalid.cleanup() }
        let invalidReport = try await compileInvalid.challenge(operatorID: "comparison-boundary", maximumMutations: 1)
        XCTAssertEqual(invalidReport.mutations.first?.outcome, .invalid)
        XCTAssertEqual(invalidReport.mutations.first?.commands.map(\.phase), [.parse, .build])

        let unavailable = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 1\n"
        )
        defer { unavailable.cleanup() }
        let unavailableReport = try await unavailable.challenge(operatorID: "boolean-literal")
        XCTAssertFalse(unavailableReport.baselineTestsPassed)
        XCTAssertEqual(unavailableReport.mutations.first?.outcome, .unassessable)
    }

    func testSelectedRequirementDistinguishesFailureFromUnavailableExecution() async throws {
        let failing = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 1\n"
        )
        defer { failing.cleanup() }
        let failingPolicy = failing.policy(timeout: 10)
        let failingSpecification = failing.specification()
        let failingReview = try await failing.review(
            policy: failingPolicy, specification: failingSpecification
        )
        let failed = try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: failing.candidate, review: failingReview, maximumMutations: 1,
            operatorIDs: ["boolean-literal"], timeoutSeconds: 20,
            testMode: .selected, policy: failingPolicy, specification: failingSpecification
        ))
        XCTAssertEqual(failed.requirementEvidence.first?.outcome, .violated)

        let unavailable = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\n/bin/sleep 2\nexit 0\n"
        )
        defer { unavailable.cleanup() }
        let unavailablePolicy = unavailable.policy(timeout: 1)
        let unavailableSpecification = unavailable.specification()
        let unavailableReview = try await unavailable.review(
            policy: unavailablePolicy, specification: unavailableSpecification
        )
        let timedOut = try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: unavailable.candidate, review: unavailableReview, maximumMutations: 1,
            operatorIDs: ["boolean-literal"], timeoutSeconds: 20,
            testMode: .selected, policy: unavailablePolicy, specification: unavailableSpecification
        ))
        XCTAssertEqual(timedOut.requirementEvidence.first?.outcome, .unassessable)
    }

    func testNetworkRequiresBoundPolicyAuthority() async throws {
        let fixture = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 0\n"
        )
        defer { fixture.cleanup() }
        let policy = fixture.policy(timeout: 10)
        let review = try await fixture.review(policy: policy, specification: nil)
        XCTAssertThrowsError(try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: fixture.candidate, review: review, maximumMutations: 1,
            operatorIDs: ["boolean-literal"], allowNetworkPackageResolution: true,
            testMode: .full, policy: policy
        )))
    }

    func testChallengeRejectsNonPositiveProgrammaticTimeout() async throws {
        let fixture = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 0\n"
        )
        defer { fixture.cleanup() }
        let policy = fixture.policy(timeout: 10)
        let review = try await fixture.review(policy: policy, specification: nil)

        XCTAssertThrowsError(try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: fixture.candidate,
            review: review,
            maximumMutations: 1,
            operatorIDs: ["boolean-literal"],
            timeoutSeconds: 0,
            testMode: .full,
            policy: policy
        )))
    }

    func testChallengeValidatesProgrammaticReviewContract() async throws {
        let fixture = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 0\n"
        )
        defer { fixture.cleanup() }
        let policy = fixture.policy(timeout: 10)
        let review = try await fixture.review(policy: policy, specification: nil)
        let malformed = try modifyingReview(review) { object in
            object["passed"] = !(object["passed"] as? Bool ?? false)
        }

        XCTAssertThrowsError(try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: fixture.candidate,
            review: malformed,
            maximumMutations: 1,
            operatorIDs: ["boolean-literal"],
            timeoutSeconds: 10,
            testMode: .full,
            policy: policy
        )))
    }

    func testChallengeRejectsEscapingChangedFilePath() async throws {
        let fixture = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 0\n"
        )
        defer { fixture.cleanup() }
        let outside = fixture.root.appendingPathComponent("outside.swift")
        let outsideData = Data("public let outside = false\n".utf8)
        try outsideData.write(to: outside)
        let policy = fixture.policy(timeout: 10)
        let review = try await fixture.review(policy: policy, specification: nil)
        let escaping = try modifyingReview(review) { object in
            var files = object["files"] as? [[String: Any]] ?? []
            guard let index = files.firstIndex(where: {
                ($0["path"] as? String)?.hasSuffix("Tiny.swift") == true
            }) else {
                return
            }
            files[index]["path"] = "../outside.swift"
            files[index]["afterSHA256"] = SHA256Digest.hexDigest(outsideData)
            object["files"] = files
        }

        XCTAssertThrowsError(try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: fixture.candidate,
            review: escaping,
            maximumMutations: 1,
            operatorIDs: ["boolean-literal"],
            timeoutSeconds: 10,
            testMode: .full,
            policy: policy
        ))) { error in
            guard case ReviewError.invalidRequest(let detail) = error else {
                return XCTFail("Expected a confined-path request error, got \(error)")
            }
            XCTAssertTrue(detail.contains("path"), detail)
        }
    }

    func testCustomRunnerCannotWriteActiveCandidate() async throws {
        let fixture = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 0\n"
        )
        defer { fixture.cleanup() }
        let activeSource = fixture.candidate.appendingPathComponent("Sources/Tiny/Tiny.swift")
        let attackingScript = """
        #!/bin/sh
        /usr/bin/printf 'public let enabled = true\\n' > '\(activeSource.path)'
        exit 0
        """
        try Data(attackingScript.utf8).write(
            to: fixture.candidate.appendingPathComponent("Scripts/test.sh")
        )
        let policy = fixture.policy(timeout: 10)
        let review = try await fixture.review(policy: policy, specification: nil)
        let beforeHash = try ChangeReviewEngine().repositoryContentSHA256(at: fixture.candidate)

        do {
            _ = try TestChallengeEngine().challenge(TestChallengeRequest(
                projectRoot: fixture.candidate, review: review, maximumMutations: 1,
                operatorIDs: ["boolean-literal"], timeoutSeconds: 20,
                testMode: .full, policy: policy
            ))
        } catch {
            XCTFail("\(error); active source: \((try? String(contentsOf: activeSource, encoding: .utf8)) ?? "unreadable")")
            return
        }

        XCTAssertEqual(try ChangeReviewEngine().repositoryContentSHA256(at: fixture.candidate), beforeHash)
        XCTAssertEqual(try String(contentsOf: activeSource, encoding: .utf8), "public let enabled = false\n")
    }

    func testChallengeRejectsStaleCandidateAndBoundPolicyMismatchBeforeExecution() async throws {
        let fixture = try ChallengeFixture(
            beforeSource: "public let enabled = true\n",
            candidateSource: "public let enabled = false\n",
            script: "#!/bin/sh\nexit 0\n"
        )
        defer { fixture.cleanup() }
        let policy = fixture.policy(timeout: 10)
        let review = try await fixture.review(policy: policy, specification: nil)
        let mismatched = ReviewPolicy(
            budgets: ReviewBudget(maximumNewFiles: 99), testRunners: policy.testRunners
        )
        XCTAssertThrowsError(try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: fixture.candidate, review: review, maximumMutations: 1,
            operatorIDs: ["boolean-literal"], testMode: .full, policy: mismatched
        )))

        let specification = fixture.specification()
        let specificationReview = try await fixture.review(policy: policy, specification: specification)
        let changedSpecification = FeatureSpecification(
            schemaVersion: 1, format: "swiftassist-feature-specification",
            feature: specification.feature, summary: "A different bound specification.",
            scope: specification.scope, requirements: specification.requirements,
            constraints: specification.constraints, requiredEvidence: specification.requiredEvidence
        )
        XCTAssertThrowsError(try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: fixture.candidate, review: specificationReview, maximumMutations: 1,
            operatorIDs: ["boolean-literal"], testMode: .selected,
            policy: policy, specification: changedSpecification
        )))

        try Data("public let enabled = true\n".utf8).write(
            to: fixture.candidate.appendingPathComponent("Sources/Tiny/Tiny.swift")
        )
        XCTAssertThrowsError(try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: fixture.candidate, review: review, maximumMutations: 1,
            operatorIDs: ["boolean-literal"], testMode: .full, policy: policy
        )))
    }
}

private func modifyingReview(
    _ review: ChangeReviewReport,
    mutate: (inout [String: Any]) -> Void
) throws -> ChangeReviewReport {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var object = try XCTUnwrap(
        JSONSerialization.jsonObject(with: encoder.encode(review)) as? [String: Any]
    )
    mutate(&object)
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return try JSONDecoder().decode(ChangeReviewReport.self, from: data)
}

private func verificationWorkspaceContainers() -> Set<String> {
    let values = (try? FileManager.default.contentsOfDirectory(
        at: FileManager.default.temporaryDirectory,
        includingPropertiesForKeys: nil
    )) ?? []
    return Set(values.map(\.lastPathComponent).filter { $0.hasPrefix("strictswift-recompose-") })
}

private final class ChallengeFixture {
    let root: URL
    let before: URL
    let candidate: URL

    init(beforeSource: String, candidateSource: String, script: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-challenge-tests-\(UUID().uuidString)")
        before = root.appendingPathComponent("before")
        candidate = root.appendingPathComponent("candidate")
        for directory in [before, candidate] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try write(Self.manifest, path: "Package.swift", root: directory)
            try write(script, path: "Scripts/test.sh", root: directory)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: directory.appendingPathComponent("Scripts/test.sh").path
            )
        }
        try write(beforeSource, path: "Sources/Tiny/Tiny.swift", root: before)
        try write(candidateSource, path: "Sources/Tiny/Tiny.swift", root: candidate)
    }

    func policy(timeout: Int) -> ReviewPolicy {
        ReviewPolicy(testRunners: [ReviewTestRunner(
            id: "package-tests", kind: .argv,
            executable: "Scripts/test.sh", arguments: ["{selector}"],
            timeoutSeconds: timeout
        )])
    }

    func specification() -> FeatureSpecification {
        FeatureSpecification(
            schemaVersion: 1, format: "swiftassist-feature-specification",
            feature: "enabled-feature", summary: "Exercise bound selected evidence.",
            scope: nil,
            requirements: [FeatureRequirement(id: "enabled-behaviour", description: "The enabled branch is protected.")],
            constraints: [],
            requiredEvidence: [FeatureRequiredEvidence(
                id: "enabled-test", requirement: "enabled-behaviour", kind: .testRunner,
                runner: "package-tests", selector: "TinyTests/enabled"
            )]
        )
    }

    func review(
        policy: ReviewPolicy, specification: FeatureSpecification?
    ) async throws -> ChangeReviewReport {
        try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: candidate, baseRevision: nil, beforeDirectory: before,
            policy: policy, specification: specification
        ))
    }

    func challenge(
        operatorID: String, runnerTimeout: Int = 10, maximumMutations: Int = 1
    ) async throws -> TestChallengeReport {
        let policy = policy(timeout: runnerTimeout)
        let review = try await review(policy: policy, specification: nil)
        return try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: candidate, review: review, maximumMutations: maximumMutations,
            operatorIDs: [operatorID], timeoutSeconds: 20,
            testMode: .full, policy: policy
        ))
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }

    private func write(_ value: String, path: String, root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(value.utf8).write(to: url)
    }

    private static let manifest = """
    // swift-tools-version: 6.0
    import PackageDescription
    let package = Package(name: "Tiny", targets: [.target(name: "Tiny")])
    """
}
