import Foundation
import XCTest
@testable import SwiftAssistCore

final class ChangeReviewEngineTests: XCTestCase {
    func testReviewDateValidationRequiresCanonicalCalendarDate() {
        XCTAssertTrue(isValidReviewDate("2024-02-29"))
        XCTAssertFalse(isValidReviewDate("2023-02-29"))
        XCTAssertFalse(isValidReviewDate("2026-8-03"))
        XCTAssertFalse(isValidReviewDate("2026-08-03T00:00:00Z"))
    }

    func testReviewRejectsInvalidProgrammaticPolicyAndSpecification() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for root in [fixture.before, fixture.candidate] {
            try fixture.write("Sources/App/Value.swift", in: root, source: "struct Value {}\n")
        }
        let invalidPolicy = ReviewPolicy(schemaVersion: 99)
        do {
            _ = try await ChangeReviewEngine().review(ChangeReviewRequest(
                projectRoot: fixture.candidate,
                baseRevision: nil,
                beforeDirectory: fixture.before,
                policy: invalidPolicy
            ))
            XCTFail("Expected the malformed programmatic policy to be rejected")
        } catch ReviewError.unsupportedSchema {
            // Expected.
        }

        let invalidSpecification = FeatureSpecification(
            schemaVersion: 99,
            format: "swiftassist-feature-specification",
            feature: "value",
            summary: nil,
            scope: nil,
            requirements: [],
            constraints: [],
            requiredEvidence: nil
        )
        do {
            _ = try await ChangeReviewEngine().review(ChangeReviewRequest(
                projectRoot: fixture.candidate,
                baseRevision: nil,
                beforeDirectory: fixture.before,
                specification: invalidSpecification
            ))
            XCTFail("Expected the malformed programmatic specification to be rejected")
        } catch ReviewError.unsupportedSchema {
            // Expected.
        }
    }

    func testHealthReportReusesCanonicalSuppressionCount() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let source = "// strictswift:ignore-file force-unwrap\nstruct Value {}\n"
        for root in [fixture.before, fixture.candidate] {
            try fixture.write("Sources/App/Value.swift", in: root, source: source)
        }

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before
        ))

        XCTAssertEqual(
            report.health.metrics.first { $0.id == "suppressions" }?.value,
            1
        )
    }

    func testCanonicalReviewBytesAreIdenticalForIdenticalInputs() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write("Sources/App/Before.swift", in: fixture.before, source: "struct Before {}\n")
        try fixture.write("Sources/App/Zed.swift", in: fixture.candidate, source: "struct Zed {}\n")
        try fixture.write("Sources/App/After.swift", in: fixture.candidate, source: "struct After {}\n")
        let request = ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
        )
        let first = try await ChangeReviewEngine().review(request)
        try FileManager.default.removeItem(at: fixture.candidate.appendingPathComponent("Sources/App"))
        try fixture.write("Sources/App/After.swift", in: fixture.candidate, source: "struct After {}\n")
        try fixture.write("Sources/App/Zed.swift", in: fixture.candidate, source: "struct Zed {}\n")
        let second = try await ChangeReviewEngine().review(request)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try encoder.encode(first), try encoder.encode(second))
    }

    func testMultilineDeclarationHeaderChangeIsSourceAccurate() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "Sources/App/API.swift", in: fixture.before,
            source: "public func load(\n    id: Int\n) async -> Int { id }\n"
        )
        try fixture.write(
            "Sources/App/API.swift", in: fixture.candidate,
            source: "public func load(\n    id: Int\n) async throws -> String { String(id) }\n"
        )
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
        ))
        let changed = try XCTUnwrap(report.declarations.first { $0.kind == .modified })
        XCTAssertEqual(changed.before?.signature, "public func load(\n    id: Int\n) async -> Int")
        XCTAssertEqual(changed.after?.signature, "public func load(\n    id: Int\n) async throws -> String")
        XCTAssertTrue(changed.after?.isThrowing == true)
        XCTAssertEqual(changed.after?.returnTypeSpelling, "String")
    }

    func testDeclaredPatternComparisonUsesTypedMemberShapes() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let exemplar = """
        public actor TaskRepository {
            public func changes(for id: Int) async throws -> AsyncStream<Int> { fatalError() }
        }
        """
        try fixture.write("Sources/Domain/TaskRepository.swift", in: fixture.before, source: exemplar)
        try fixture.write("Sources/Domain/TaskRepository.swift", in: fixture.candidate, source: exemplar)
        try fixture.write(
            "Sources/Domain/ProgressRepository.swift", in: fixture.candidate,
            source: "public struct ProgressRepository { public func changes(handler: (Int) -> Void) {} }\n"
        )
        let policy = ReviewPolicy(patterns: [ReviewPattern(
            id: "repository",
            subjects: [ReviewPatternSubject(module: "Domain", nameSuffix: "Repository")],
            exemplars: [ReviewPatternExemplar(module: "Domain", symbol: "TaskRepository")],
            compare: ["declaration-kind", "argument-labels", "method-effects", "return-type-spellings"]
        )])
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil,
            beforeDirectory: fixture.before, policy: policy
        ))
        let comparison = try XCTUnwrap(report.patternComparisons.first)
        XCTAssertEqual(comparison.subject?.nominalKind, .struct)
        XCTAssertEqual(comparison.exemplar?.nominalKind, .actor)
        XCTAssertEqual(comparison.exemplar?.members.first?.argumentLabels, ["for"])
        XCTAssertTrue(comparison.exemplar?.members.first?.isAsync == true)
        XCTAssertTrue(comparison.exemplar?.members.first?.isThrowing == true)
        XCTAssertEqual(comparison.exemplar?.members.first?.returnTypeSpelling, "AsyncStream<Int>")
        XCTAssertEqual(comparison.evidence, .advisory)
        XCTAssertGreaterThanOrEqual(comparison.differences.count, 3)
        XCTAssertTrue(report.passed)
    }

    func testConfiguredChangedTestSurfaceReusesNormalTestRules() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let configuration = """
        schema: 2
        profile: standard
        include: [Sources/**, Tests/**]
        advanced:
          scopeSettings:
            scope: all
            testPolicy: relaxed
        """
        for root in [fixture.before, fixture.candidate] {
            try fixture.write(".swiftassist.yml", in: root, source: configuration)
            try fixture.write("Sources/App/Value.swift", in: root, source: "struct Value {}\n")
        }
        try fixture.write(
            "Tests/AppTests/ValueTests.swift", in: fixture.candidate,
            source: "import XCTest\nfinal class ValueTests: XCTestCase { func testValue() { let value = Value() } }\n"
        )

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
        ))

        XCTAssertEqual(
            report.files.first { $0.path == "Tests/AppTests/ValueTests.swift" }?.sourceRole,
            .test
        )
        XCTAssertTrue(report.findings.contains {
            $0.path == "Tests/AppTests/ValueTests.swift" && $0.ruleID == "assertion-coverage"
        })
        XCTAssertTrue(report.passed)
    }

    func testConceptualOverlapIsBucketedAndReportsDifferences() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let existing = """
        struct Foo {}
        struct Bar {}
        struct ExistingContext {
            let foo: Foo
            let bar: Bar
            func load() {}
            func save() {}
        }
        """
        try fixture.write("Sources/App/Existing.swift", in: fixture.before, source: existing)
        try fixture.write("Sources/App/Existing.swift", in: fixture.candidate, source: existing)
        try fixture.write(
            "Sources/App/New.swift", in: fixture.candidate,
            source: "struct NewContext { let foo: Foo; let bar: Bar; func load() {}; func save() {}; func reset() {} }\n"
        )
        try fixture.write(
            ".swiftassist/representations.yml", in: fixture.candidate,
            source: """
            schema: 1
            format: swiftassist-representation-registry
            families:
              - id: contexts
                canonical: { module: App, symbol: ExistingContext }
                projections:
                  - { module: App, symbol: NewContext, policy: projection }
            """
        )
        let policy = ReviewPolicy(patterns: [ReviewPattern(
            id: "context-pattern",
            subjects: [ReviewPatternSubject(module: "App", nameSuffix: "Context")],
            exemplars: [ReviewPatternExemplar(module: "App", symbol: "ExistingContext")],
            compare: ["member-names"]
        )])
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil,
            beforeDirectory: fixture.before, policy: policy
        ))
        let overlap = try XCTUnwrap(report.conceptualOverlap.first)
        XCTAssertEqual(overlap.subject, "NewContext")
        XCTAssertEqual(overlap.candidate, "ExistingContext")
        XCTAssertTrue(overlap.sharedMemberShapes.contains { $0.contains("|load(") })
        XCTAssertTrue(overlap.sharedReferencedConcepts.contains("Foo"))
        XCTAssertEqual(overlap.sharedRepresentationFamilies, ["contexts"])
        XCTAssertEqual(overlap.declaredExemplarPatterns, ["context-pattern"])
        XCTAssertFalse(overlap.materialDifferences.isEmpty)
        XCTAssertEqual(overlap.evidence, .advisory)
        XCTAssertTrue(report.passed)
    }

    func testSymlinkIsRejectedAndOperationalReviewOutputIsExcluded() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write("Sources/App/Value.swift", in: fixture.before, source: "struct Value {}\n")
        try fixture.write("Sources/App/Value.swift", in: fixture.candidate, source: "struct Value {}\n")
        try fixture.write(".swiftassist/reviews/run/review.json", in: fixture.candidate, source: "{}")
        let clean = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
        ))
        XCTAssertTrue(clean.files.isEmpty)

        try FileManager.default.createSymbolicLink(
            at: fixture.candidate.appendingPathComponent("escape"),
            withDestinationURL: fixture.before.appendingPathComponent("Sources/App/Value.swift")
        )
        await XCTAssertThrowsErrorAsync {
            _ = try await ChangeReviewEngine().review(ChangeReviewRequest(
                projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
            ))
        }
        try FileManager.default.removeItem(at: fixture.candidate.appendingPathComponent("escape"))
        try fixture.write(".gitmodules", in: fixture.candidate, source: "[submodule \"External\"]\n  path = External\n")
        await XCTAssertThrowsErrorAsync {
            _ = try await ChangeReviewEngine().review(ChangeReviewRequest(
                projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
            ))
        }
    }

    func testGitBaselineIncludesDirtyAndUntrackedFilesAndCleansDetachedWorktree() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write("Sources/App/Value.swift", in: fixture.candidate, source: "struct Value { let count = 1 }\n")
        try fixture.write(".gitignore", in: fixture.candidate, source: "Private/\n")
        try fixture.write(".gitattributes", in: fixture.candidate, source: "*.bin filter=lfs diff=lfs merge=lfs -text\n")
        XCTAssertEqual(runProcess("git", ["init"], in: fixture.candidate).exitCode, 0)
        XCTAssertEqual(runProcess("git", ["add", "."], in: fixture.candidate).exitCode, 0)
        XCTAssertEqual(runProcess("git", ["-c", "user.name=SwiftAssist", "-c", "user.email=swiftassist@example.invalid", "commit", "-m", "base"], in: fixture.candidate).exitCode, 0)
        XCTAssertEqual(
            runProcess("git", ["remote", "add", "origin", "https://127.0.0.1:1/must-not-be-contacted.git"], in: fixture.candidate).exitCode,
            0
        )
        try fixture.write("Sources/App/Value.swift", in: fixture.candidate, source: "struct Value { let count = 2 }\n")
        try fixture.write("Sources/App/Untracked.swift", in: fixture.candidate, source: "struct Untracked {}\n")
        try fixture.write("Private/Ignored.swift", in: fixture.candidate, source: "struct Ignored {}\n")
        let beforeHash = try ChangeReviewEngine().repositoryContentSHA256(at: fixture.candidate)

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: "HEAD", beforeDirectory: nil
        ))

        let resolvedHead = runProcess("git", ["rev-parse", "HEAD"], in: fixture.candidate).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(report.base, resolvedHead)
        XCTAssertEqual(report.files.first { $0.path == "Sources/App/Value.swift" }?.kind, .modified)
        XCTAssertEqual(report.files.first { $0.path == "Sources/App/Untracked.swift" }?.kind, .added)
        XCTAssertEqual(report.files.first { $0.path == "Private/Ignored.swift" }?.kind, .added)
        XCTAssertEqual(report.files.first { $0.path == "Private/Ignored.swift" }?.analysisSelection, .notAnalyzed)
        XCTAssertTrue(report.limitations.contains { $0.contains("Git LFS objects are never fetched") })
        XCTAssertEqual(try ChangeReviewEngine().repositoryContentSHA256(at: fixture.candidate), beforeHash)
        let worktrees = runProcess("git", ["worktree", "list", "--porcelain"], in: fixture.candidate).output
        XCTAssertEqual(worktrees.components(separatedBy: "\nworktree ").count, 1)
    }

    func testGitBaselineSupportsProjectRootInRepositorySubdirectory() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let project = fixture.candidate.appendingPathComponent("Packages/NestedTool")
        try fixture.write("Packages/NestedTool/Sources/App/Value.swift", in: fixture.candidate, source: "struct Value { let count = 1 }\n")
        XCTAssertEqual(runProcess("git", ["init"], in: fixture.candidate).exitCode, 0)
        XCTAssertEqual(runProcess("git", ["add", "."], in: fixture.candidate).exitCode, 0)
        XCTAssertEqual(runProcess(
            "git", ["-c", "user.name=SwiftAssist", "-c", "user.email=swiftassist@example.invalid", "commit", "-m", "base"],
            in: fixture.candidate
        ).exitCode, 0)
        try fixture.write("Packages/NestedTool/Sources/App/Value.swift", in: fixture.candidate, source: "struct Value { let count = 2 }\n")

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: project, baseRevision: "HEAD", beforeDirectory: nil
        ))

        XCTAssertEqual(report.files.map(\.path), ["Sources/App/Value.swift"])
        XCTAssertEqual(report.files.first?.kind, .modified)
        let worktrees = runProcess("git", ["worktree", "list", "--porcelain"], in: fixture.candidate).output
        XCTAssertEqual(worktrees.components(separatedBy: "\nworktree ").count, 1)
    }

    func testManagedOwnershipRequiresValidatedPlanAndBindsLineage() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let path = "Sources/Generated/SwiftAssist/Generated.swift"
        let source = """
        // Generated by SwiftAssist.
        // Recipe: state-machine@1
        // Intent: generated-state
        // Content identity is bound by the transformation plan.
        // Do not edit directly.

        public enum GeneratedState { case ready }
        """
        try fixture.write(path, in: fixture.candidate, source: source)
        let stalePath = "Sources/Generated/SwiftAssist/Stale.swift"
        let staleSource = source.replacingOccurrences(of: "GeneratedState", with: "StaleState")
        try fixture.write(stalePath, in: fixture.candidate, source: staleSource)
        try fixture.write(
            ".swiftassist/transform.yml", in: fixture.candidate,
            source: "schema: 1\nformat: swiftassist-transformation-policy\nmanagedRoot: Sources/Generated/SwiftAssist\n"
        )
        let outputSHA = SHA256Digest.hexDigest(Data(source.utf8))
        let operation = TransformationOperation(
            id: "create-generated", kind: .create, path: path,
            expectedSHA256: nil, outputSHA256: outputSHA, blobSHA256: outputSHA,
            affectedSymbols: ["GeneratedState"]
        )
        let staleOperation = TransformationOperation(
            id: "create-stale", kind: .create, path: stalePath,
            expectedSHA256: nil, outputSHA256: String(repeating: "d", count: 64),
            blobSHA256: String(repeating: "d", count: 64), affectedSymbols: ["StaleState"]
        )
        let plan = TransformationPlan(
            toolVersion: TransformationEngine.toolVersion,
            recipe: "state-machine@1",
            recipeRegistrySHA256: TransformationRegistry.builtIn.fingerprint,
            intentID: "generated-state", intentSHA256: String(repeating: "a", count: 64),
            projectRootSHA256: SHA256Digest.hexDigest(fixture.candidate.path),
            sourceSnapshotSHA256: String(repeating: "b", count: 64),
            topologySHA256: String(repeating: "c", count: 64), sources: [],
            assessment: .review, changeContract: .managedGeneration,
            ownership: .managed, operations: [operation, staleOperation], decisions: [], approvals: [],
            manualExtensionPoints: [], warnings: [], blockers: [],
            budgets: ArchitectureBudgets(),
            metrics: TransformationMetrics(
                filesCreated: 1, filesReplaced: 0, filesDeleted: 0,
                generatedLines: 7, generatedBytes: source.utf8.count,
                typesIntroduced: 1, protocolsIntroduced: 0, intentBytes: 1
            )
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try fixture.write(
            ".swiftassist/runs/generated/plan.json", in: fixture.candidate,
            source: String(decoding: try encoder.encode(plan), as: UTF8.self)
        )

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before
        ))
        XCTAssertEqual(report.files.first { $0.path == path }?.ownership, "swiftassist-managed")
        XCTAssertEqual(report.files.first { $0.path == stalePath }?.ownership, "configured-generated")
        XCTAssertFalse(report.linkedArtifacts.flatMap(\.affectedPaths).contains(stalePath))
        XCTAssertEqual(report.linkedArtifacts.first?.intentID, "generated-state")
        XCTAssertEqual(report.linkedArtifacts.first?.affectedSymbols, ["GeneratedState"])
        XCTAssertEqual(
            report.health.metrics.first { $0.id == "managed-generated-bytes" }?.value,
            Double(source.utf8.count)
        )
    }

    func testExplicitMatchedBenchmarkAddsContextMetricAndBinding() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write("Sources/App/Value.swift", in: fixture.before, source: "struct Value {}\n")
        try fixture.write("Sources/App/Value.swift", in: fixture.candidate, source: "struct Value {}\n")
        let snapshot = try await WorkspaceLoader().load(projectRoot: fixture.candidate)
        let run = AgentBenchmarkRun(
            pairID: "value-pair", taskID: "value-task", method: .swiftAssist,
            sourceSnapshotSHA256: snapshot.sourceSnapshotSHA256,
            model: "fixture-model", reasoningSetting: "fixture",
            metrics: AgentBenchmarkMetrics(
                uncachedInputTokens: 1, cachedInputTokens: 0, outputTokens: 1,
                reasoningTokens: 0, agentTurns: 1, toolCalls: 1,
                agentVisibleSourceBytes: 321, filesOpened: 1,
                compileAttempts: 1, compileRepairTurns: 0,
                elapsedValidationMilliseconds: 1, acceptedChangedLines: 0,
                reviewCorrections: 0, laterDefects: 0
            )
        )
        let reference = ReviewBenchmarkReference(
            path: "benchmarks/value.json", sha256: String(repeating: "d", count: 64), run: run
        )
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil, beforeDirectory: fixture.before,
            benchmarkRuns: [reference]
        ))
        XCTAssertEqual(report.benchmarkSHA256, [String(repeating: "d", count: 64)])
        XCTAssertEqual(report.linkedBenchmarks.first?.run.taskID, "value-task")
        XCTAssertEqual(
            report.health.metrics.first { $0.id == "agent-context-bytes.value-task.swiftassist" }?.value,
            321
        )
    }

    func testChangeReviewUsesIndependentSnapshotsAndExplicitPolicy() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "Sources/App/Service.swift",
            in: fixture.before,
            source: "struct Service { let enabled = true }\n"
        )
        try fixture.write(
            "Sources/App/Service.swift",
            in: fixture.candidate,
            source: "public protocol ServiceProviding {}\npublic struct Service: ServiceProviding { public let enabled = false }\n"
        )
        try fixture.write("Resources/fixture.json", in: fixture.candidate, source: "{}\n")
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before,
            policy: ReviewPolicy(budgets: ReviewBudget(maximumNewProtocols: 0))
        ))

        XCTAssertEqual(report.format, "swiftassist-change-review")
        XCTAssertEqual(report.files.filter { $0.kind == .modified }.map(\.path), ["Sources/App/Service.swift"])
        XCTAssertEqual(report.metrics.protocolsAdded, 1)
        XCTAssertEqual(report.conformances.first?.conformance.protocolName, "ServiceProviding")
        XCTAssertEqual(report.conformances.first?.kind, .added)
        XCTAssertEqual(
            report.files.first { $0.path == "Resources/fixture.json" }?.analysisSelection,
            .notAnalyzed
        )
        XCTAssertEqual(
            report.declarations.first { $0.after?.qualifiedName == "Service" }?.after?.sourceRole,
            .production
        )
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.policyResults.first?.classification, .policyDeterministic)
        XCTAssertEqual(
            try String(contentsOf: fixture.before.appendingPathComponent("Sources/App/Service.swift"), encoding: .utf8),
            "struct Service { let enabled = true }\n"
        )
        XCTAssertEqual(report.proposalReference.document, "swiftassist-change-quality-governance-proposal-v0.1.md")
    }

    func testDuplicateUnqualifiedConformanceKeysAreComparedAsMultisets() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let before = """
        struct First {
            enum Kind: Codable { case one }
        }
        struct Second {
            enum Kind: Codable { case two }
        }
        """
        let candidate = before + "struct Unrelated {}\n"
        try fixture.write("Sources/App/Models.swift", in: fixture.before, source: before)
        try fixture.write("Sources/App/Models.swift", in: fixture.candidate, source: candidate)

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before
        ))

        XCTAssertTrue(report.conformances.isEmpty)
        XCTAssertTrue(report.declarations.contains {
            $0.kind == .added && $0.after?.qualifiedName == "Unrelated"
        })
    }

    func testExactHashMoveIsReportedAsMove() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let source = "struct MovedValue {}\n"
        try fixture.write("Sources/App/Old.swift", in: fixture.before, source: source)
        try fixture.write("Sources/App/New.swift", in: fixture.candidate, source: source)

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before
        ))

        XCTAssertEqual(report.files.count, 1)
        XCTAssertEqual(report.files[0].kind, .moved)
        XCTAssertEqual(report.files[0].previousPath, "Sources/App/Old.swift")
        XCTAssertEqual(report.files[0].path, "Sources/App/New.swift")
    }

    func testSwiftFileBudgetDoesNotCountNonSwiftInventory() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write("Resources/Fixture.json", in: fixture.candidate, source: "{}\n")

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before,
            policy: ReviewPolicy(budgets: ReviewBudget(maximumNewFiles: 0))
        ))

        XCTAssertEqual(report.files.first?.path, "Resources/Fixture.json")
        XCTAssertEqual(report.metrics.filesAdded, 0)
        XCTAssertEqual(report.policyResults.first?.actual, 0)
        XCTAssertTrue(report.passed)
    }

    func testSyntaxPublicAPIGrowthIncludesAccessLevelChanges() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write("Sources/App/Value.swift", in: fixture.before, source: "struct Value {}\n")
        try fixture.write("Sources/App/Value.swift", in: fixture.candidate, source: "public struct Value {}\n")

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before,
            policy: ReviewPolicy(budgets: ReviewBudget(maximumPublicSymbols: 0))
        ))

        XCTAssertEqual(report.metrics.publicSymbolsAdded, 1)
        XCTAssertEqual(report.metrics.publicSymbolsRemoved, 0)
        XCTAssertEqual(report.metrics.syntaxPublicAPIGrowth, 1)
        XCTAssertEqual(
            report.policyResults.first { $0.id == "maximum-syntax-public-api-growth" }?.passed,
            false
        )
    }

    func testFeatureConstraintUsesNetSyntaxPublicAPIGrowthForAccessChanges() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "Sources/App/Value.swift", in: fixture.before, source: "struct Value {}\n"
        )
        try fixture.write(
            "Sources/App/Value.swift", in: fixture.candidate, source: "public struct Value {}\n"
        )
        let specification = FeatureSpecification(
            schemaVersion: FeatureSpecification.currentSchemaVersion,
            format: "swiftassist-feature-specification",
            feature: "public-value",
            summary: nil,
            scope: nil,
            requirements: [],
            constraints: [FeatureConstraint(
                id: "public-growth",
                kind: .maximumPublicSymbols,
                paths: nil,
                modules: ["App"],
                value: nil,
                maximum: 0,
                evidence: nil
            )],
            requiredEvidence: nil
        )

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before,
            specification: specification
        ))

        XCTAssertEqual(report.metrics.syntaxPublicAPIGrowth, 1)
        let constraint = try XCTUnwrap(report.requirements.first { $0.id == "public-growth" })
        XCTAssertEqual(constraint.outcome, .violated)
        XCTAssertEqual(
            constraint.evidence,
            ["Observed 1 syntax-public API growth in the selected modules; maximum 0."]
        )
    }

    func testAddingAnOverloadDoesNotRelabelUnchangedOverloadsAsModified() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write(
            "Sources/App/Loader.swift", in: fixture.before,
            source: "func load(_ value: Int) {}\nfunc load(_ value: String) {}\n"
        )
        try fixture.write(
            "Sources/App/Loader.swift", in: fixture.candidate,
            source: "func load(_ value: Bool) {}\nfunc load(_ value: Int) {}\nfunc load(_ value: String) {}\n"
        )

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before
        ))

        XCTAssertEqual(report.declarations.filter { $0.kind == .added }.count, 1)
        XCTAssertEqual(report.declarations.filter { $0.kind == .modified }.count, 0)
        XCTAssertEqual(report.declarations.first?.after?.signature, "func load(_ value: Bool)")
    }

    func testPolicyLoaderRejectsUnknownKeysAndDoesNotInventBudgets() throws {
        let fixture = try Fixture()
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

    func testExceptionsCannotSuppressDeterministicBudgets() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        try fixture.write("Sources/App/Added.swift", in: fixture.candidate, source: "struct Added {}\n")
        let policy = ReviewPolicy(
            budgets: ReviewBudget(maximumNewFiles: 0),
            exceptions: [ReviewException(
                id: "not-a-budget-waiver", check: "maximum-added-swift-files",
                symbols: ["Added"], rationale: "Fixture", approvedBy: "adr-1", reviewAfter: nil
            )]
        )
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate, baseRevision: nil,
            beforeDirectory: fixture.before, policy: policy
        ))
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.policyResults.first { $0.id == "maximum-added-swift-files" }?.passed, false)
    }

    func testBoundedReportIsDeterministicAndRetainsCompleteArtifact() async throws {
        let fixture = try Fixture()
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
        let artifact = try Data(contentsOf: artifactURL)
        XCTAssertEqual(artifact.count, reference.artifact.byteCount)
        XCTAssertEqual(SHA256Digest.hexDigest(artifact), reference.artifact.sha256)
        XCTAssertNoThrow(try JSONDecoder().decode(ChangeReviewReport.self, from: artifact))
    }

    func testPersistedReviewRejectsNestedUnknownKeysAndBrokenBinding() async throws {
        let fixture = try Fixture()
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

    func testReviewToleratesCollidingSyntaxSymbolIDsAcrossFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for root in [fixture.before, fixture.candidate] {
            try fixture.write("Sources/App/One.swift", in: root, source: "public struct Shared {}\n")
            try fixture.write("Sources/App/Two.swift", in: root, source: "public struct Shared {}\n")
        }
        try fixture.write(
            "Sources/App/Three.swift",
            in: fixture.candidate,
            source: "public struct Added {}\n"
        )

        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.before
        ))
        XCTAssertEqual(report.metrics.publicSymbolsAdded, 1)
    }

    func testProposalShapedPolicyAndFeatureDocumentsDecodeStrictly() throws {
        let fixture = try Fixture()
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

    func testHealthComparisonLabelsFragmentationAsAdvisoryInterpretation() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let cohesive = (0..<100).map { "let value\($0) = \($0)" }.joined(separator: "\n") + "\n"
        try fixture.write("Sources/App/One.swift", in: fixture.before, source: cohesive)
        try fixture.write("Sources/App/One.swift", in: fixture.candidate, source: cohesive)
        try fixture.write("Sources/App/Two.swift", in: fixture.candidate, source: "struct Two {}\n")
        try fixture.write("Sources/App/Three.swift", in: fixture.candidate, source: "struct Three {}\n")

        let before = try await health(root: fixture.before, comparison: fixture.candidate)
        let after = try await health(root: fixture.candidate, comparison: fixture.before)
        let comparison = try ChangeReviewEngine.compare(baseline: before, candidate: after)
        XCTAssertGreaterThan(comparison.sourceFilePercentChange, comparison.productionLinePercentChange)
        XCTAssertFalse(comparison.interpretation.isEmpty)
    }

    private func health(root: URL, comparison: URL) async throws -> RepositoryHealthReport {
        try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: root,
            baseRevision: nil,
            beforeDirectory: comparison
        )).health
    }
}

private func XCTAssertThrowsErrorAsync(
    _ expression: () async throws -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await expression()
        XCTFail("Expected an error to be thrown", file: file, line: line)
    } catch {}
}

private final class Fixture {
    let root: URL
    let before: URL
    let candidate: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-review-tests-\(UUID().uuidString)")
        before = root.appendingPathComponent("before")
        candidate = root.appendingPathComponent("candidate")
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
    }

    func write(_ path: String, in root: URL, source: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(source.utf8).write(to: url)
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

private func runProcess(_ executable: String, _ arguments: [String], in directory: URL) -> VerificationProcessResult {
    VerificationProcessRunner.run(
        executable: executable, arguments: arguments,
        workingDirectory: directory, timeoutSeconds: 30
    )
}
