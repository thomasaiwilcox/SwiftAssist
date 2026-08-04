import Foundation
@testable import SwiftAssistCore
import XCTest

final class MemoryReviewTests: XCTestCase {
    func testProtectedHotPathChangeFailsWhenRequiredEvidenceIsMissing() async throws {
        let fixture = try Fixture(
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

    func testUnchangedProtectedHotPathDoesNotInventEvidenceRequirement() async throws {
        let source = "struct Evaluator { func evaluate() { _ = 1 } }\n"
        let fixture = try Fixture(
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
        let fixture = try Fixture(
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
        let fixture = try Fixture(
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
        let fixture = try Fixture(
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

    func testStrictMemorySafetyTargetRequiresValidatedProjectEvidence() async throws {
        let source = "struct Evaluator {}\n"
        let fixture = try Fixture(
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

    func testStrictMemorySafetyTargetAcceptsExactEnabledProjectFact() async throws {
        let source = "struct Evaluator {}\n"
        let fixture = try Fixture(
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
        let fixture = try Fixture(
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
        let fixture = try Fixture(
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
        let fixture = try Fixture(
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
        let fixture = try Fixture(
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

    func testUndeclaredCacheIsAdvisoryRatherThanInventingAnEvictionPolicy() async throws {
        let source = """
        final class Evaluator {
            var resultCache: [String: Int] = [:]
        }
        """
        let fixture = try Fixture(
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

    private func encode<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url)
    }

    private func hash(_ value: String) -> String {
        SHA256Digest.hexDigest(value)
    }
}

private struct Fixture {
    let root: URL
    let baseline: URL
    let candidate: URL
    let policyURL: URL

    init(baseline baselineSource: String, candidate candidateSource: String, policy: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-memory-review-\(UUID().uuidString)")
        baseline = root.appendingPathComponent("baseline")
        candidate = root.appendingPathComponent("candidate")
        for directory in [baseline, candidate] {
            let source = directory.appendingPathComponent("Sources/App/Evaluator.swift")
            try FileManager.default.createDirectory(
                at: source.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try (directory == baseline ? baselineSource : candidateSource).write(
                to: source,
                atomically: true,
                encoding: .utf8
            )
        }
        policyURL = candidate.appendingPathComponent(".swiftassist/memory.yml")
        try FileManager.default.createDirectory(
            at: policyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try policy.write(to: policyURL, atomically: true, encoding: .utf8)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
