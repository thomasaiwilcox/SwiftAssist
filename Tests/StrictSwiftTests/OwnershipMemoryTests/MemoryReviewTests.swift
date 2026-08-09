import Foundation
@testable import SwiftAssistCore
import XCTest

final class MemoryReviewTests: XCTestCase {
    func testProtectedHotPathChangeFailsWhenRequiredEvidenceIsMissing() async throws {
        let fixture = try MemoryReviewFixture(
            baseline: "struct Evaluator { func evaluate() { _ = 1 } }\n",
            candidate: "struct Evaluator { func evaluate() { _ = [1, 2, 3] } }\n",
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            hotPaths:
              - id: task-availability
                symbols: [Evaluator.evaluate]
                requireCompilerOwnershipEvidenceOnChange: true
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "memory-evidence-missing" && $0.gateable && $0.outcome == .failed
        })
        XCTAssertEqual(report.changedPaths, ["Sources/App/Evaluator.swift"])
        XCTAssertTrue(report.changedSymbols.contains("Evaluator.evaluate"))
    }

    func testProtectedHotPathReportsMissingCompilerAndRuntimeEvidenceIndependently() async throws {
        let fixture = try MemoryReviewFixture(
            baseline: "struct Evaluator { func evaluate() { _ = 1 } }\n",
            candidate: "struct Evaluator { func evaluate() { _ = [1, 2, 3] } }\n",
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            hotPaths:
              - id: task-availability
                symbols: [Evaluator.evaluate]
                requireCompilerOwnershipEvidenceOnChange: true
                runtimeScenarios: [availability-20000]
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        let missingEvidence = report.findings.filter { $0.id == "memory-evidence-missing" }
        XCTAssertTrue(missingEvidence.contains { $0.detail.contains("compiler-ownership") })
        XCTAssertTrue(missingEvidence.contains { $0.detail.contains("runtime scenario") })
    }

    func testUnchangedProtectedHotPathDoesNotInventEvidenceRequirement() async throws {
        let source = "struct Evaluator { func evaluate() { _ = 1 } }\n"
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            hotPaths:
              - id: task-availability
                symbols: [Evaluator.evaluate]
                requireCompilerOwnershipEvidenceOnChange: true
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertTrue(report.passed)
        XCTAssertTrue(report.changedPaths.isEmpty)
        XCTAssertFalse(report.findings.contains { $0.id == "memory-evidence-missing" })
    }

    func testRemovedProtectedHotPathStillRequiresDeclaredEvidence() async throws {
        let fixture = try MemoryReviewFixture(
            baseline: "struct Evaluator { func evaluate() { _ = 1 } }\n",
            candidate: "struct Evaluator {}\n",
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            hotPaths:
              - id: task-availability
                symbols: [Evaluator.evaluate]
                requireCompilerOwnershipEvidenceOnChange: true
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.changedSymbols.contains("Evaluator.evaluate"))
        XCTAssertTrue(report.findings.contains { $0.id == "memory-evidence-missing" })
    }

    func testExpiredUnsafeBoundaryIsAnExplicitPolicyFailure() async throws {
        let source = "struct Evaluator {}\n"
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            strictMemorySafety:
              permittedUnsafeBoundaries:
                - id: sqlite-row-buffer
                  symbol: SQLiteRowBuffer
                  rationale: C adapter
                  approvedBy: architecture-review
                  reviewAfter: 2026-01-01
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL,
            evaluationDate: "2026-08-03"
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "unsafe-exception-expired" && $0.policyID == "sqlite-row-buffer"
        })
    }

    func testMatchedCompilerBudgetFailsOnlyOnDeclaredRegression() async throws {
        let fixture = try MemoryReviewFixture(
            baseline: "struct Evaluator { func evaluate() { _ = 1 } }\n",
            candidate: "struct Evaluator { func evaluate() { _ = [1] } }\n",
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            hotPaths:
              - id: task-availability
                symbols: [Evaluator.evaluate]
                compilerBudgets:
                  maximumHeapAllocationSiteDelta: 0
            """
        )
        defer { fixture.remove() }
        let baselineWorkspace = try await WorkspaceLoader().load(projectRoot: fixture.baseline)
        let candidateWorkspace = try await WorkspaceLoader().load(projectRoot: fixture.candidate)
        let baselineEvidence = try makeCompilerManifest(
            sourceHash: try XCTUnwrap(baselineWorkspace.sources.first?.sha256),
            siteNames: ["one"]
        )
        let candidateEvidence = try makeCompilerManifest(
            sourceHash: try XCTUnwrap(candidateWorkspace.sources.first?.sha256),
            siteNames: ["one", "two"]
        )
        let baselineURL = fixture.candidate.appendingPathComponent("baseline-compiler.json")
        let candidateURL = fixture.candidate.appendingPathComponent("candidate-compiler.json")
        try encode(baselineEvidence, to: baselineURL)
        try encode(candidateEvidence, to: candidateURL)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL,
            baselineCompilerOwnershipEvidenceURL: baselineURL,
            candidateCompilerOwnershipEvidenceURL: candidateURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "compiler-ownership-budget-regression" &&
                $0.detail.contains("delta 1")
        })
        XCTAssertEqual(
            report.dimensions.compilerFactDeltas.first {
                $0.factKind == .heapObjectAllocationSite
            }?.delta,
            1
        )
    }

    func testRuntimeBudgetReportsEachDeclaredFailureDimension() async throws {
        let fixture = try MemoryReviewFixture(
            baseline: "struct Evaluator { func evaluate() { _ = 1 } }\n",
            candidate: "struct Evaluator { func evaluate() { _ = [1] } }\n",
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            hotPaths:
              - id: task-availability
                symbols: [Evaluator.evaluate]
                runtimeScenarios: [availability-20000]
            runtimeBudgets:
              - scenario: availability-20000
                metric: peak-footprint-bytes
                minimumSamples: 3
                statistic: mean
                maximumVariance: 100
                maximumAbsoluteValue: 210
                maximumAbsoluteRegression: 50
                maximumRelativeRegression: 0.5
            """
        )
        defer { fixture.remove() }
        let baselineWorkspace = try await WorkspaceLoader().load(projectRoot: fixture.baseline)
        let candidateWorkspace = try await WorkspaceLoader().load(projectRoot: fixture.candidate)
        let baselineURL = fixture.candidate.appendingPathComponent("baseline-runtime.json")
        let candidateURL = fixture.candidate.appendingPathComponent("candidate-runtime.json")
        try encode(
            makeRuntimeManifest(
                sourceSnapshotSHA256: baselineWorkspace.sourceSnapshotSHA256,
                samples: [100, 100, 100],
                buildIdentity: "baseline"
            ),
            to: baselineURL
        )
        try encode(
            makeRuntimeManifest(
                sourceSnapshotSHA256: candidateWorkspace.sourceSnapshotSHA256,
                samples: [200, 220, 240],
                buildIdentity: "candidate"
            ),
            to: candidateURL
        )

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL,
            baselineRuntimeMemoryEvidenceURL: baselineURL,
            candidateRuntimeMemoryEvidenceURL: candidateURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains { $0.detail.contains("exceeds absolute budget") })
        XCTAssertTrue(report.findings.contains { $0.id == "runtime-memory-variance-exceeded" })
        XCTAssertTrue(report.findings.contains { $0.detail.contains("Absolute regression") })
        XCTAssertTrue(report.findings.contains { $0.detail.contains("Relative regression") })
    }

    func testRelativeRuntimeBudgetRejectsZeroBaseline() async throws {
        let fixture = try MemoryReviewFixture(
            baseline: "struct Evaluator { func evaluate() { _ = 0 } }\n",
            candidate: "struct Evaluator { func evaluate() { _ = 1 } }\n",
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            hotPaths:
              - id: task-availability
                symbols: [Evaluator.evaluate]
                runtimeScenarios: [availability-20000]
            runtimeBudgets:
              - scenario: availability-20000
                metric: peak-footprint-bytes
                minimumSamples: 3
                statistic: mean
                maximumRelativeRegression: 0.1
            """
        )
        defer { fixture.remove() }
        let baselineWorkspace = try await WorkspaceLoader().load(projectRoot: fixture.baseline)
        let candidateWorkspace = try await WorkspaceLoader().load(projectRoot: fixture.candidate)
        let baselineURL = fixture.candidate.appendingPathComponent("baseline-runtime.json")
        let candidateURL = fixture.candidate.appendingPathComponent("candidate-runtime.json")
        try encode(
            makeRuntimeManifest(
                sourceSnapshotSHA256: baselineWorkspace.sourceSnapshotSHA256,
                samples: [0, 0, 0],
                buildIdentity: "baseline"
            ),
            to: baselineURL
        )
        try encode(
            makeRuntimeManifest(
                sourceSnapshotSHA256: candidateWorkspace.sourceSnapshotSHA256,
                samples: [1, 1, 1],
                buildIdentity: "candidate"
            ),
            to: candidateURL
        )

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL,
            baselineRuntimeMemoryEvidenceURL: baselineURL,
            candidateRuntimeMemoryEvidenceURL: candidateURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "runtime-memory-relative-baseline-zero" && $0.gateable
        })
    }

    func testStrictMemorySafetyTargetRequiresValidatedProjectEvidence() async throws {
        let source = "struct Evaluator {}\n"
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            strictMemorySafety:
              requiredTargets: [App]
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "memory-evidence-missing" && $0.policyID == "strict-memory-safety"
        })
    }

    func testStrictMemorySafetyReportsMissingEvidenceDomainsIndependently() async throws {
        let source = "struct Evaluator {}\n"
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            strictMemorySafety:
              requiredTargets: [App]
              permittedUnsafeBoundaries:
                - id: sqlite-row-buffer
                  symbol: SQLiteRowBuffer
                  rationale: C adapter
                  approvedBy: architecture-review
                  reviewAfter: 2027-01-01
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        let missingPolicyIDs = Set(report.findings.compactMap { finding in
            finding.id == "memory-evidence-missing" ? finding.policyID : nil
        })
        XCTAssertEqual(missingPolicyIDs, ["strict-memory-safety", "unsafe-boundaries"])
    }

    func testSchemaTwoPolicyOnlyAdditionAppearsInReviewWithAbsentBaselinePolicy() async throws {
        let source = "final class Evaluator {}\n"
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 2
            format: swiftassist-memory-policy
            ownershipContracts:
              - id: evaluator-root
                subject: { module: App, symbol: Evaluator, kind: service }
                model: repository-root
                lifetime: application
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertTrue(report.passed)
        XCTAssertEqual(report.schemaVersion, 2)
        XCTAssertFalse(report.baselinePolicy.present)
        XCTAssertTrue(report.candidatePolicy.present)
        XCTAssertEqual(report.candidatePolicy.schemaVersion, 2)
        XCTAssertEqual(report.changedPaths, [".swiftassist/memory.yml"])
        XCTAssertEqual(report.ownershipContractDeltas.map(\.id), ["evaluator-root"])
        XCTAssertEqual(report.ownershipContractDeltas.first?.kind, .added)
        XCTAssertEqual(report.candidatePolicy.normalizedSHA256?.count, 64)
    }

    func testSchemaTwoReportsBorrowingToConsumingSignatureChange() async throws {
        let policy = """
        schema: 2
        format: swiftassist-memory-policy
        ownershipZones:
          - id: app-ownership
            paths: [Sources/App/**]
            mode: ownership-aware
        """
        let fixture = try MemoryReviewFixture(
            baseline: "struct Value {}\nfunc process(_ value: borrowing Value) {}\n",
            candidate: "struct Value {}\nfunc process(_ value: consuming Value) {}\n",
            policy: policy
        )
        defer { fixture.remove() }
        try installBaselinePolicy(policy, fixture: fixture)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertTrue(report.passed)
        let change = try XCTUnwrap(report.ownershipSignatureDeltas.first?.changes.first {
            $0.kind == .parameterConvention
        })
        XCTAssertEqual(change.before, "explicit-borrowing")
        XCTAssertEqual(change.after, "explicit-consuming")
        XCTAssertTrue(report.findings.contains {
            $0.id == "ownership-signature-parameter-changed" && !$0.gateable
        })
    }

    func testSchemaTwoReportsClosureStorageAndLifetimeViewSignatureChanges() async throws {
        let policy = """
        schema: 2
        format: swiftassist-memory-policy
        ownershipZones:
          - id: app-ownership
            paths: [Sources/App/**]
            mode: ownership-aware
        """
        let fixture = try MemoryReviewFixture(
            baseline: """
            struct Value {}
            final class Processor {
                func run(_ value: Value, completion: () -> Void) -> Value {
                    completion()
                    return value
                }
            }
            """,
            candidate: """
            struct Value {}
            final class Processor {
                var stored: Value?
                func run(_ value: Value, completion: @escaping () -> Void) -> Span<UInt8> {
                    stored = value
                    completion()
                    fatalError()
                }
            }
            """,
            policy: policy
        )
        defer { fixture.remove() }
        try installBaselinePolicy(policy, fixture: fixture)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        let changes = report.ownershipSignatureDeltas.flatMap(\.changes)
        XCTAssertTrue(changes.contains { $0.kind == .closureEscape })
        XCTAssertTrue(changes.contains {
            $0.kind == .effectAdded && $0.after == "stores-parameter"
        })
        XCTAssertTrue(changes.contains {
            $0.kind == .resultConvention && $0.after == "lifetime-view"
        })
        XCTAssertTrue(report.findings.filter {
            [
                "ownership-signature-closure-escape-changed",
                "ownership-effect-introduced",
                "ownership-signature-result-changed",
            ].contains($0.id)
        }.allSatisfy { !$0.gateable })
    }

    func testSchemaTwoForbiddenDetachedTaskEscapeGatesResolvedParameter() async throws {
        let policy = """
        schema: 2
        format: swiftassist-memory-policy
        ownershipContracts:
          - id: no-detached-transfer
            subject:
              module: App
              symbol: Processor.process
              kind: parameter
              parameter: value
            model: unspecified
            escape:
              detachedTask: forbidden
        """
        let fixture = try MemoryReviewFixture(
            baseline: "final class Value {}\nstruct Processor { func process(_ value: Value) {} }\n",
            candidate: """
            final class Value {}
            struct Processor {
                func process(_ value: Value) {
                    Task.detached { print(value) }
                }
            }
            """,
            policy: policy
        )
        defer { fixture.remove() }
        try installBaselinePolicy(policy, fixture: fixture)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "ownership-escape-forbidden" &&
                $0.policyID == "no-detached-transfer" &&
                $0.gateable && $0.outcome == .failed
        })
        XCTAssertTrue(report.contractEvaluationDeltas.contains {
            $0.contractID == "no-detached-transfer" &&
                $0.before == .satisfied && $0.after == .violated
        })
    }

    func testPreExistingContractViolationDoesNotBecomeAChangeGate() async throws {
        let policy = """
        schema: 2
        format: swiftassist-memory-policy
        ownershipContracts:
          - id: no-detached-transfer
            subject:
              module: App
              symbol: Processor.process
              kind: parameter
              parameter: value
            model: unspecified
            escape:
              detachedTask: forbidden
        """
        let baseline = """
        final class Value {}
        struct Processor {
            func process(_ value: Value) { Task.detached { print(value) } }
        }
        """
        let candidate = baseline + "\nstruct Unrelated {}\n"
        let fixture = try MemoryReviewFixture(
            baseline: baseline,
            candidate: candidate,
            policy: policy
        )
        defer { fixture.remove() }
        try installBaselinePolicy(policy, fixture: fixture)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertTrue(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "ownership-escape-forbidden" &&
                $0.outcome == .advisory && !$0.gateable &&
                $0.detail.contains("Pre-existing")
        })
    }

    func testOwnershipDeltaComparisonHandlesOverloadedDeclarations() async throws {
        let source = """
        struct ReferenceCollector {
            func visit(_ value: Int) {}
            func visit(_ value: String) {}
        }
        """
        let policy = """
        schema: 2
        format: swiftassist-memory-policy
        ownershipZones:
          - id: app-ownership
            paths: [Sources/App/**]
            mode: ownership-aware
        """
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source + "\nstruct Unrelated {}\n",
            policy: policy
        )
        defer { fixture.remove() }
        try installBaselinePolicy(policy, fixture: fixture)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertTrue(report.passed)
        XCTAssertTrue(report.ownershipDeltas.isEmpty)
    }

    func testSchemaTwoZoneRequiresDeclaredCompilerEvidenceOnChange() async throws {
        let policy = """
        schema: 2
        format: swiftassist-memory-policy
        ownershipZones:
          - id: app-ownership
            paths: [Sources/App/**]
            mode: ownership-aware
            requirements:
              compilerOwnershipEvidenceOnChange: required
        """
        let fixture = try MemoryReviewFixture(
            baseline: "struct Evaluator { func evaluate() {} }\n",
            candidate: "struct Evaluator { func evaluate() { print(1) } }\n",
            policy: policy
        )
        defer { fixture.remove() }
        try installBaselinePolicy(policy, fixture: fixture)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "ownership-zone-evidence-missing" &&
                $0.policyID == "app-ownership" && $0.gateable && $0.outcome == .failed
        })
    }

    private func installBaselinePolicy(
        _ policy: String,
        fixture: MemoryReviewFixture
    ) throws {
        let url = fixture.baseline.appendingPathComponent(".swiftassist/memory.yml")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try policy.write(to: url, atomically: true, encoding: .utf8)
    }

    func testStrictMemorySafetyTargetAcceptsExactEnabledProjectFact() async throws {
        let source = "struct Evaluator {}\n"
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            strictMemorySafety:
              requiredTargets: [App]
            """
        )
        defer { fixture.remove() }
        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.candidate)
        let sourceHash = try XCTUnwrap(workspace.sources.first?.sha256)
        let inputURL = fixture.candidate.appendingPathComponent("project-input.json")
        try Data("{}".utf8).write(to: inputURL)
        let facts = ProjectTargetFacts(buildSettings: ["SWIFT_STRICT_MEMORY_SAFETY": "YES"])
        let manifest = ProjectEvidenceManifest(
            producer: "fixture-project-adapter",
            targets: [
                ProjectTargetEvidence(
                    id: "App-Release",
                    name: "App",
                    productType: "library",
                    platform: "macOS",
                    configuration: "Release",
                    extractionComplete: true,
                    factsSHA256: try facts.canonicalSHA256(),
                    facts: facts,
                    sources: [ProjectEvidenceSource(path: "Sources/App/Evaluator.swift", sha256: sourceHash)],
                    inputs: [ProjectEvidenceInput(kind: .other, path: "project-input.json", sha256: hash("{}"))]
                ),
            ],
            coverage: [
                ProjectRuleCoverage(ruleId: "strict-memory-safety-disabled", targetIds: ["App-Release"]),
            ],
            findings: []
        )
        let projectURL = fixture.candidate.appendingPathComponent("project-evidence.json")
        try encode(manifest, to: projectURL)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL,
            candidateProjectEvidenceURL: projectURL
        ))

        XCTAssertTrue(report.passed)
        XCTAssertFalse(report.findings.contains { $0.id == "strict-memory-safety-disabled" })
    }

    func testCompilerUnsafeSiteOutsidePermittedBoundaryFailsPolicy() async throws {
        let source = "struct Evaluator { func unsafeWork() {} }\n"
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            strictMemorySafety:
              permittedUnsafeBoundaries:
                - id: permitted-adapter
                  symbol: Evaluator.permitted
                  rationale: Reviewed C adapter
                  approvedBy: architecture-review
                  reviewAfter: 2027-01-01
            """
        )
        defer { fixture.remove() }
        let workspace = try await WorkspaceLoader().load(projectRoot: fixture.candidate)
        let sourceHash = try XCTUnwrap(workspace.sources.first?.sha256)
        let manifest = try makeCompilerManifest(
            sourceHash: sourceHash,
            siteNames: ["unsafe"],
            factKind: .unsafeMemoryOperation,
            functionIdentity: "Evaluator.unsafeWork"
        )
        let compilerURL = fixture.candidate.appendingPathComponent("compiler.json")
        try encode(manifest, to: compilerURL)

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL,
            candidateCompilerOwnershipEvidenceURL: compilerURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains { $0.id == "unsafe-boundary-undocumented" })
    }

    func testDeclaredTaskLifecycleChallengesMissingCancellationAndClearing() async throws {
        let source = """
        final class Evaluator {
            var importTask: Task<Void, Never>?

            func startImport() {
                importTask = Task { self.importFinished() }
            }

            func importFinished() {}
        }
        """
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            lifecycles:
              - owner: Evaluator
                member: importTask
                kind: stored-task
                cancellation: [cancelImport]
                clearing: [cancelImport]
                resultConsumer: importFinished
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "ownership-policy-drift" &&
                $0.gateable &&
                $0.detail.contains("cancelImport")
        })
    }

    func testDeclaredTaskLifecyclePassesWhenSourceContractIsVisible() async throws {
        let source = """
        final class Evaluator {
            var importTask: Task<Void, Never>?

            func startImport() {
                importTask = Task { self.importFinished() }
            }

            func cancelImport() {
                importTask?.cancel()
                importTask = nil
            }

            func importFinished() {}
        }
        """
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            lifecycles:
              - owner: Evaluator
                member: importTask
                kind: stored-task
                cancellation: [cancelImport]
                clearing: [cancelImport]
                resultConsumer: importFinished
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertTrue(report.passed)
        XCTAssertFalse(report.findings.contains { $0.id == "ownership-policy-drift" })
    }

    func testDeclaredUniqueResourceMustUseNoncopyableSourceContract() async throws {
        let source = """
        struct Evaluator {
            func commit() {}
            func rollback() {}
        }
        """
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            uniqueResources:
              - type: Evaluator
                terminalOperations: [commit, rollback]
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "copyable-unique-resource" && $0.gateable
        })
        XCTAssertFalse(report.findings.contains { $0.id == "resource-terminal-path-missing" })
    }

    func testMissingRepositoryContractBoundariesRemainDistinct() async throws {
        let source = """
        struct Evaluator: ~Copyable {
            func commit() {}
        }
        """
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            lifecycles:
              - id: evaluator-import
                owner: Evaluator
                member: importTask
                kind: stored-task
            uniqueResources:
              - type: Evaluator
                terminalOperations: [commit, rollback]
            caches:
              - symbol: Evaluator.resultCache
                maximumCount: 4
                eviction: least-recently-used
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertFalse(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.policyID == "evaluator-import" && $0.detail.contains("Lifecycle member")
        })
        XCTAssertTrue(report.findings.contains {
            $0.id == "resource-terminal-path-missing" && $0.detail.contains("rollback")
        })
        XCTAssertTrue(report.findings.contains {
            $0.policyID == "Evaluator.resultCache" && $0.detail.contains("missing or ambiguous")
        })
    }

    func testUndeclaredCacheIsAdvisoryRatherThanInventingAnEvictionPolicy() async throws {
        let source = """
        final class Evaluator {
            var resultCache: [String: Int] = [:]
        }
        """
        let fixture = try MemoryReviewFixture(
            baseline: source,
            candidate: source,
            policy: """
            schema: 1
            format: swiftassist-memory-policy
            """
        )
        defer { fixture.remove() }

        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: fixture.candidate,
            baseRevision: nil,
            beforeDirectory: fixture.baseline,
            policyURL: fixture.policyURL
        ))

        XCTAssertTrue(report.passed)
        XCTAssertTrue(report.findings.contains {
            $0.id == "unbounded-cache-policy" && !$0.gateable && $0.outcome == .advisory
        })
    }

    private func makeCompilerManifest(
        sourceHash: String,
        siteNames: [String],
        factKind: CompilerOwnershipFactKind = .heapObjectAllocationSite,
        functionIdentity: String = "Evaluator.evaluate"
    ) throws -> CompilerOwnershipEvidenceManifest {
        CompilerOwnershipEvidenceManifest(
            producer: "fixture-adapter",
            invocations: [
                CompilerOwnershipInvocation(
                    id: "compile-App",
                    moduleName: "App",
                    compilerVersion: "Swift 6.2",
                    toolchainIdentity: hash("toolchain"),
                    targetTriple: "arm64-apple-macosx",
                    optimisationMode: "O",
                    wholeModule: true,
                    argumentsSHA256: hash("arguments"),
                    artifactSHA256: hash("artifact-\(sourceHash)"),
                    producerVersion: "0.1",
                    normalisationVersion: "1",
                    completed: true,
                    factsComplete: true,
                    sources: [
                        CompilerEvidenceSource(
                            path: "Sources/App/Evaluator.swift",
                            sha256: sourceHash
                        ),
                    ]
                ),
            ],
            coverage: [
                CompilerOwnershipInvocationCoverage(
                    invocationId: "compile-App",
                    functions: [
                        CompilerOwnershipFunctionCoverage(
                            identity: functionIdentity,
                            factKinds: [factKind]
                        ),
                    ]
                ),
            ],
            facts: siteNames.map {
                CompilerOwnershipFact(
                    invocationId: "compile-App",
                    functionIdentity: functionIdentity,
                    factKind: factKind,
                    siteIdentity: hash($0),
                    file: "Sources/App/Evaluator.swift",
                    line: 1,
                    column: 1
                )
            }
        )
    }

    private func makeRuntimeManifest(
        sourceSnapshotSHA256: String,
        samples: [Double],
        buildIdentity: String
    ) -> RuntimeMemoryEvidenceManifest {
        RuntimeMemoryEvidenceManifest(
            producer: "fixture-runtime-adapter",
            producerVersion: "0.1",
            scenario: RuntimeMemoryScenarioIdentity(
                id: "availability-20000",
                version: 1,
                fixtureSHA256: hash("runtime-fixture"),
                sourceSnapshotSHA256: sourceSnapshotSHA256,
                buildArtifactSHA256: hash(buildIdentity),
                configuration: "Release",
                operatingSystem: "macOS 27.0",
                architecture: "arm64",
                deviceClass: "fixture-device",
                launchState: "warm",
                cacheState: "pinned",
                warmupIterations: 2,
                measuredIterations: samples.count
            ),
            metrics: [
                RuntimeMemoryMetric(
                    id: "peak-footprint-bytes",
                    unit: "bytes",
                    samples: samples,
                    summary: RuntimeMemoryMetricSummary(
                        statistic: .mean,
                        value: RuntimeMemoryEvidenceStore.summary(samples, statistic: .mean)
                    )
                ),
            ],
            outcome: RuntimeMemoryOutcome(
                completed: true,
                memoryPressureEvents: 0,
                processTerminated: false,
                backgroundWorkCompleted: true
            ),
            rawArtifacts: [
                RuntimeMemoryRawArtifact(kind: "fixture", sha256: hash("raw-\(buildIdentity)")),
            ],
            privacy: RuntimeMemoryPrivacyDeclaration(
                redacted: true,
                containsUserData: false,
                containsRawMemoryAddresses: false,
                containsEnvironmentDump: false
            )
        )
    }

    private func encode<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url)
    }

    private func hash(_ value: String) -> String {
        SHA256Digest.hexDigest(value)
    }
}
