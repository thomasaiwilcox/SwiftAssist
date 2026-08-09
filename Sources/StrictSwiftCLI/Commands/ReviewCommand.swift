import ArgumentParser
import Foundation
import SwiftAssistCore

struct ReviewCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "review",
        abstract: "Review change shape, repository policy, intent evidence and long-term health",
        subcommands: [
            ReviewChangeCommand.self, ReviewChallengeCommand.self,
            ReviewCompareCommand.self, ReviewOperatorsCommand.self,
            ReviewMemoryCommand.self,
        ]
    )
}

private struct ReviewMemoryCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "memory",
        abstract: "Review ownership, compiled-memory, runtime-memory, unsafe-surface, and policy deltas"
    )

    @Option(name: .long, help: "Git revision used as the immutable baseline")
    var base: String?
    @Option(name: .long, help: "Directory used as the baseline instead of a Git revision")
    var before: String?
    @Option(name: .long, help: "Explicit swiftassist-memory-policy file")
    var policy: String?
    @Option(name: .long) var baselineCompilerOwnershipEvidence: String?
    @Option(name: .long) var compilerOwnershipEvidence: String?
    @Option(name: .long) var baselineRuntimeMemoryEvidence: String?
    @Option(name: .long) var runtimeMemoryEvidence: String?
    @Option(name: .long, help: "Validated baseline shared semantic workspace evidence")
    var baselineWorkspaceEvidence: String?
    @Option(name: .long, help: "Validated candidate shared semantic workspace evidence")
    var workspaceEvidence: String?
    @Option(name: .long, help: "Validated project evidence for strict-memory-safety target settings")
    var projectEvidence: String?
    @Option(name: .long) var evaluationDate = ReviewEvaluationClock.todayUTC()
    @Option(name: .long, help: "Write memory-review.json beneath this directory")
    var output: String?
    @Option(name: .long, help: "Emit an ownership-change proof for this intent beneath --output")
    var ownershipProofIntent: String?
    @Option(name: .long, parsing: .upToNextOption, help: "Contract IDs bound into the ownership-change proof")
    var proofContract: [String] = []
    @Option(name: .long, help: "Optional passing transformation proof for an applied ownership-change record")
    var transformationProof: String?
    @Option(name: .long, parsing: .upToNextOption, help: "Reviewed decision references bound into the proof")
    var decisionReference: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 16_000

    func validate() throws {
        if base != nil && before != nil {
            throw ValidationError("--base and --before are mutually exclusive.")
        }
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
        guard ["human", "json", "agent", "sarif", "xcode"].contains(format.lowercased()) else {
            throw ValidationError("--format must be human, json, agent, sarif, or xcode.")
        }
        guard (baselineCompilerOwnershipEvidence == nil) ==
                (compilerOwnershipEvidence == nil) else {
            throw ValidationError(
                "--baseline-compiler-ownership-evidence and --compiler-ownership-evidence must be supplied together."
            )
        }
        guard (baselineRuntimeMemoryEvidence == nil) == (runtimeMemoryEvidence == nil) else {
            throw ValidationError(
                "--baseline-runtime-memory-evidence and --runtime-memory-evidence must be supplied together."
            )
        }
        guard (baselineWorkspaceEvidence == nil) == (workspaceEvidence == nil) else {
            throw ValidationError(
                "--baseline-workspace-evidence and --workspace-evidence must be supplied together."
            )
        }
        if ownershipProofIntent != nil {
            guard output != nil else {
                throw ValidationError("--ownership-proof-intent requires --output.")
            }
            guard !proofContract.isEmpty else {
                throw ValidationError("--ownership-proof-intent requires at least one --proof-contract.")
            }
        } else if transformationProof != nil || !proofContract.isEmpty || !decisionReference.isEmpty {
            throw ValidationError(
                "Proof options require --ownership-proof-intent and --output."
            )
        }
    }

    func run() async throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
        let report = try await MemoryReviewEngine().review(MemoryReviewRequest(
            projectRoot: root,
            baseRevision: before == nil ? (base ?? "HEAD") : nil,
            beforeDirectory: before.map { resolve($0, root: root) },
            policyURL: policy.map { resolve($0, root: root) },
            baselineCompilerOwnershipEvidenceURL: baselineCompilerOwnershipEvidence.map {
                resolve($0, root: root)
            },
            candidateCompilerOwnershipEvidenceURL: compilerOwnershipEvidence.map {
                resolve($0, root: root)
            },
            baselineRuntimeMemoryEvidenceURL: baselineRuntimeMemoryEvidence.map {
                resolve($0, root: root)
            },
            candidateRuntimeMemoryEvidenceURL: runtimeMemoryEvidence.map {
                resolve($0, root: root)
            },
            baselineWorkspaceEvidenceURL: baselineWorkspaceEvidence.map {
                resolve($0, root: root)
            },
            candidateWorkspaceEvidenceURL: workspaceEvidence.map {
                resolve($0, root: root)
            },
            candidateProjectEvidenceURL: projectEvidence.map { resolve($0, root: root) },
            evaluationDate: evaluationDate
        ))
        let reportData = try encode(report)
        if let output {
            let directory = resolve(output, root: root)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try reportData.write(
                to: directory.appendingPathComponent("memory-review.json"),
                options: .atomic
            )
            if let ownershipProofIntent {
                let compilerHashes = try evidenceHashes(
                    [baselineCompilerOwnershipEvidence, compilerOwnershipEvidence],
                    root: root
                )
                let runtimeHashes = try evidenceHashes(
                    [baselineRuntimeMemoryEvidence, runtimeMemoryEvidence],
                    root: root
                )
                let transformationProofData = try transformationProof.map {
                    try BoundedFileReader.read(
                        from: resolve($0, root: root),
                        maximumBytes: StructuredDocumentLimits.evidenceOrState
                    )
                }
                let proof = try OwnershipChangeProofRecord.make(
                    intentID: ownershipProofIntent,
                    contractIDs: proofContract,
                    report: report,
                    reportBytes: reportData,
                    compilerOwnershipEvidenceSHA256: compilerHashes,
                    runtimeMemoryEvidenceSHA256: runtimeHashes,
                    transformationProofBytes: transformationProofData,
                    decisionReferences: decisionReference
                )
                try encode(proof).write(
                    to: directory.appendingPathComponent("ownership-change-proof.json"),
                    options: .atomic
                )
            }
        }
        switch format.lowercased() {
        case "json":
            print(try BoundedReportWriter().render(
                report, budgetBytes: budgetBytes, projectRoot: root
            ), terminator: "")
        case "agent":
            let writer = BoundedReportWriter()
            let packet = MemoryReviewAgentPacket(
                report: report,
                artifact: try writer.persist(report, projectRoot: root)
            )
            print(try writer.render(
                packet, budgetBytes: budgetBytes, projectRoot: root
            ), terminator: "")
        case "human":
            let lines = [
                "Memory review: \(report.passed ? "passed" : "failed")",
                "Changed paths: \(report.changedPaths.count)",
                "Ownership contracts: +\(report.dimensions.ownershipContractsAdded) -\(report.dimensions.ownershipContractsRemoved) ~\(report.dimensions.ownershipContractsModified)",
                "Ownership zones changed: \(report.dimensions.ownershipZonesChanged)",
                "Ownership signature changes: \(report.dimensions.ownershipSignatureChanges)",
                "Ownership edges: +\(report.dimensions.ownershipEdgesAdded) -\(report.dimensions.ownershipEdgesRemoved)",
                "Static cycle candidate delta: \(report.dimensions.staticCycleCandidateDelta)",
            ] + report.findings.map {
                "\($0.outcome.rawValue): \($0.id) — \($0.detail)"
            }
            print(try boundedHuman(
                lines.joined(separator: "\n"),
                artifact: report,
                budgetBytes: budgetBytes,
                projectRoot: root
            ), terminator: "")
        case "sarif":
            let located = memoryReviewViolations(report)
            let omitted = report.findings.count - located.count
            let warnings = report.limitations + (omitted == 0 ? [] : [
                "\(omitted) repository-level memory-review finding(s) have no exact source location and were intentionally omitted from SARIF source results.",
            ])
            print(try SARIFReporter().generateReport(
                located,
                metadata: nil,
                analysisWarnings: warnings
            ), terminator: "")
        case "xcode":
            print(try XcodeReporter().generateReport(memoryReviewViolations(report)), terminator: "")
        default:
            throw ValidationError("Unknown format '\(format)'.")
        }
        if !report.passed { throw ExitCode.failure }
    }
}

private func memoryReviewViolations(_ report: MemoryReviewReport) -> [Violation] {
    report.findings.compactMap { finding in
        guard let location = finding.location else { return nil }
        let evidence: EvidenceTier = finding.gateable ? .deterministic : .advisory
        return Violation(
            ruleId: finding.id,
            category: .memory,
            severity: finding.outcome == .failed ? .error : .warning,
            message: finding.detail,
            location: location,
            context: finding.policyID.map { ["policyID": $0] } ?? [:],
            evidence: evidence,
            provenance: .syntax,
            gateable: finding.gateable,
            supportingContext: [
                "memoryReviewOutcome": finding.outcome.rawValue,
                "repositoryLevelLimitationsOmitted": "true",
            ]
        )
    }
}

private func evidenceHashes(_ paths: [String?], root: URL) throws -> [String] {
    try paths.compactMap { $0 }.map {
        let data = try BoundedFileReader.read(
            from: resolve($0, root: root),
            maximumBytes: StructuredDocumentLimits.evidenceOrState
        )
        return SHA256Digest.hexDigest(data)
    }.sorted()
}

private struct ReviewChallengeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "challenge",
        abstract: "Challenge changed production code with bounded mutations in disposable workspaces"
    )
    @Option(name: .long, help: "Complete swiftassist-change-review JSON artifact")
    var review: String
    @Option(name: .long) var maximumMutations = 8
    @Option(name: .long, parsing: .upToNextOption) var `operator`: [String] = []
    @Flag(name: .long) var failOnSurvivor = false
    @Flag(name: .long) var allowNetworkPackageResolution = false
    @Option(name: .long) var timeoutSeconds = 600
    @Option(name: .long, help: "Test scope (full|selected)") var tests = "full"
    @Option(name: .long, help: "Feature specification supplying selected-test evidence") var specification: String?
    @Option(name: .long, help: "Review policy supplying typed test runners") var policy: String?
    @Option(name: .long, help: "Write challenge.json and SHA-256-addressed logs beneath this directory") var output: String?
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 16_000

    func validate() throws {
        guard maximumMutations > 0 else { throw ValidationError("--maximum-mutations must be greater than zero.") }
        guard timeoutSeconds > 0 else { throw ValidationError("--timeout-seconds must be greater than zero.") }
        guard budgetBytes >= 256 else { throw ValidationError("--budget-bytes must be at least 256.") }
        guard ["human", "json", "agent"].contains(format.lowercased()) else {
            throw ValidationError("--format must be human, json, or agent.")
        }
        guard TestChallengeRequest.TestMode(rawValue: tests) != nil else {
            throw ValidationError("--tests must be full or selected.")
        }
    }

    func run() throws {
        guard let testMode = TestChallengeRequest.TestMode(rawValue: tests) else {
            throw ValidationError("--tests must be full or selected.")
        }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
        let artifact = try ReviewArtifactLoader.loadChangeReview(from: resolve(review, root: root))
        let explicitPolicy = try policy.map { try ReviewDocumentLoader.loadPolicy(from: resolve($0, root: root)) }
            ?? ReviewDocumentLoader.discoverPolicy(in: root)
        let feature = try specification.map { try ReviewDocumentLoader.loadSpecification(from: resolve($0, root: root)) }
        let result = try TestChallengeEngine().challenge(TestChallengeRequest(
            projectRoot: root,
            review: artifact,
            maximumMutations: maximumMutations,
            operatorIDs: Set(`operator`),
            allowNetworkPackageResolution: allowNetworkPackageResolution,
            timeoutSeconds: timeoutSeconds,
            testMode: testMode,
            policy: explicitPolicy,
            specification: feature
        ))
        if let output {
            let directory = resolve(output, root: root)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try encode(result).write(to: directory.appendingPathComponent("challenge.json"), options: .atomic)
            let logs = directory.appendingPathComponent("logs")
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            for value in result.outputs {
                guard ReviewArtifactIdentity.sha256(Data(value.content.utf8)) == value.sha256 else {
                    throw ValidationError("Challenge output hash mismatch for \(value.sha256).")
                }
                try Data(value.content.utf8).write(
                    to: logs.appendingPathComponent("\(value.sha256).log"), options: .atomic
                )
            }
        }
        switch format.lowercased() {
        case "json":
            print(try BoundedReportWriter().render(result, budgetBytes: budgetBytes, projectRoot: root), terminator: "")
        case "agent":
            let writer = BoundedReportWriter()
            let packet = ReviewChallengeAgentPacket(
                report: result,
                artifact: try writer.persist(result, projectRoot: root)
            )
            print(try writer.render(packet, budgetBytes: budgetBytes, projectRoot: root), terminator: "")
        case "human":
            var lines = ["Mutations: \(result.mutations.count); killed: \(result.killed); survived: \(result.survived)"]
            for mutation in result.mutations where mutation.outcome == .survived {
                lines.append("Survived: \(mutation.path):\(mutation.line) \(mutation.original) → \(mutation.mutation)")
            }
            print(try boundedHuman(
                lines.joined(separator: "\n"), artifact: result,
                budgetBytes: budgetBytes, projectRoot: root
            ), terminator: "")
        default: throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
        if failOnSurvivor && result.survived > 0 { throw ExitCode.failure }
    }
}

private struct ReviewChangeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "change",
        abstract: "Compare the current repository with an immutable baseline"
    )

    @Option(name: .long, help: "Git revision used as the immutable baseline")
    var base: String?
    @Option(name: .long, help: "Directory used as the baseline instead of a Git revision")
    var before: String?
    @Option(name: .long, help: "Explicit swiftassist-feature-specification file")
    var specification: String?
    @Option(name: .long, help: "Explicit swiftassist-review-policy file")
    var policy: String?
    @Option(name: .long, parsing: .upToNextOption, help: "Explicit matched agent benchmark run artifacts")
    var benchmarkRun: [String] = []
    @Option(name: .long, help: "Recorded YYYY-MM-DD date used to evaluate expiring exceptions")
    var evaluationDate = ReviewEvaluationClock.todayUTC()
    @Option(name: .long, help: "Write request.json, review.json, and health.json beneath this directory")
    var output: String?
    @Option(name: .long, help: "Output format (human|json|agent)")
    var format = "agent"
    @Option(name: .long) var budgetBytes = 16_000
    @Option(name: .long) var maxItems = 50

    func validate() throws {
        if base != nil && before != nil {
            throw ValidationError("--base and --before are mutually exclusive.")
        }
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
        guard maxItems > 0 else {
            throw ValidationError("--max-items must be greater than zero.")
        }
        guard ["human", "json", "agent"].contains(format.lowercased()) else {
            throw ValidationError("--format must be human, json, or agent.")
        }
    }

    func run() async throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
        let explicitPolicy = try policy.map {
            try ReviewDocumentLoader.loadPolicy(from: resolve($0, root: root))
        }
        let feature = try specification.map {
            try ReviewDocumentLoader.loadSpecification(from: resolve($0, root: root))
        }
        let benchmarks = try benchmarkRun.map { path -> ReviewBenchmarkReference in
            let url = resolve(path, root: root)
            return ReviewBenchmarkReference(
                path: WorkspaceLoader.relativePath(url, from: root),
                sha256: try SHA256Digest.hexDigest(contentsOf: url),
                run: try AgentBenchmarkRun.load(from: url)
            )
        }
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: root,
            baseRevision: before == nil ? (base ?? "HEAD") : nil,
            beforeDirectory: before.map { resolve($0, root: root) },
            policy: explicitPolicy,
            specification: feature,
            benchmarkRuns: benchmarks,
            evaluationDate: evaluationDate
        ))
        if let output {
            let directory = resolve(output, root: root)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                throw ValidationError("--output must name a directory, not an existing file.")
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let request = ReviewRequestArtifact(
                toolVersion: report.toolVersion,
                base: report.base,
                candidate: report.candidate,
                evaluationDate: report.evaluationDate,
                reviewPolicySHA256: report.reviewPolicySHA256,
                featureSpecificationSHA256: report.featureSpecificationSHA256,
                benchmarkSHA256: report.benchmarkSHA256,
                proposalReference: report.proposalReference
            )
            try encode(request).write(to: directory.appendingPathComponent("request.json"), options: .atomic)
            try encode(report).write(to: directory.appendingPathComponent("review.json"), options: .atomic)
            try encode(report.health).write(to: directory.appendingPathComponent("health.json"), options: .atomic)
        }
        switch format.lowercased() {
        case "json":
            print(try BoundedReportWriter().render(
                report,
                budgetBytes: budgetBytes,
                projectRoot: root
            ), terminator: "")
        case "agent":
            let writer = BoundedReportWriter()
            let packet = ChangeReviewAgentPacket(
                report: report,
                artifact: try writer.persist(report, projectRoot: root)
            )
            print(try writer.render(packet, budgetBytes: budgetBytes, projectRoot: root), terminator: "")
        case "human":
            print(try boundedHuman(
                human(report, maximumItems: maxItems), artifact: report,
                budgetBytes: budgetBytes, projectRoot: root
            ), terminator: "")
        default:
            throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
        if !report.passed { throw ExitCode.failure }
    }
}

private struct ReviewCompareCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "compare",
        abstract: "Compare two repository-health or change-review JSON artifacts"
    )
    @Argument var baseline: String
    @Argument var candidate: String
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long, help: "Optional baseline swiftassist-test-challenge artifact") var baselineChallenge: String?
    @Option(name: .long, help: "Optional candidate swiftassist-test-challenge artifact") var candidateChallenge: String?

    func validate() throws {
        guard budgetBytes >= 256 else { throw ValidationError("--budget-bytes must be at least 256.") }
        guard ["human", "json", "agent"].contains(format.lowercased()) else {
            throw ValidationError("--format must be human, json, or agent.")
        }
        guard (baselineChallenge == nil) == (candidateChallenge == nil) else {
            throw ValidationError("--baseline-challenge and --candidate-challenge must be supplied together.")
        }
    }

    func run() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
        let before = try decodeHealth(from: resolve(baseline, root: root))
        let after = try decodeHealth(from: resolve(candidate, root: root))
        let beforeChallenge = try baselineChallenge.map {
            try ReviewArtifactLoader.loadTestChallenge(from: resolve($0, root: root))
        }
        let afterChallenge = try candidateChallenge.map {
            try ReviewArtifactLoader.loadTestChallenge(from: resolve($0, root: root))
        }
        let result = try ChangeReviewEngine.compare(
            baseline: before, candidate: after,
            baselineChallenge: beforeChallenge, candidateChallenge: afterChallenge
        )
        switch format.lowercased() {
        case "json":
            print(try BoundedReportWriter().render(result, budgetBytes: budgetBytes, projectRoot: root), terminator: "")
        case "agent":
            let writer = BoundedReportWriter()
            let packet = HealthComparisonAgentPacket(
                report: result,
                artifact: try writer.persist(result, projectRoot: root)
            )
            print(try writer.render(packet, budgetBytes: budgetBytes, projectRoot: root), terminator: "")
        case "human":
            let lines = [
                String(format: "Production lines: %+.1f%%", result.productionLinePercentChange),
                String(format: "Source files: %+.1f%%", result.sourceFilePercentChange),
                String(format: "Declarations: %+.1f%%", result.declarationPercentChange),
            ] + result.interpretation.map { "Review: \($0)" }
            print(try boundedHuman(
                lines.joined(separator: "\n"), artifact: result,
                budgetBytes: budgetBytes, projectRoot: root
            ), terminator: "")
        default: throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
    }
}

private struct ReviewOperatorsCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "operators",
        abstract: "List the bounded mutation operators supported by review challenge"
    )
    @Option(name: .long, help: "Output format (human|json|markdown)") var format = "human"
    func run() throws {
        switch format.lowercased() {
        case "human":
            for value in TestChallengeEngine.operators {
                print("\(value.id)@\(value.version)\t\(value.summary)\t\(value.supportedShape)")
            }
        case "json":
            print(String(decoding: try encode(TestChallengeEngine.operators), as: UTF8.self))
        case "markdown":
            let sections = TestChallengeEngine.operators.map {
                "## `\($0.id)` (version \($0.version))\n\n\($0.summary)\n\nSupported syntax shape: `\($0.supportedShape)`"
            }
            print("# SwiftAssist mutation operators\n\nGenerated by `swiftassist review operators --format markdown`.\n\n" + sections.joined(separator: "\n\n"))
        default:
            throw ValidationError("Unknown format '\(format)'. Expected human, json, or markdown.")
        }
    }
}

private func resolve(_ path: String, root: URL) -> URL {
    URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
}

private func encode<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
}

private func boundedHuman<T: Encodable>(
    _ value: String,
    artifact: T,
    budgetBytes: Int,
    projectRoot: URL
) throws -> String {
    let complete = value + "\n"
    guard complete.utf8.count > budgetBytes else { return complete }
    return try BoundedReportWriter().render(
        artifact, budgetBytes: budgetBytes, projectRoot: projectRoot
    )
}

private struct AgentRequirementSummary: Encodable {
    let id: String
    let outcome: ReviewRequirementResult.Outcome
}

private struct MemoryReviewAgentPacket: Encodable {
    let schemaVersion = 2
    let format = "agent-memory-review"
    let proposalReference: ReviewProposalReference
    let baseSourceSnapshotSHA256: String
    let candidateSourceSnapshotSHA256: String
    let baselinePolicy: MemoryPolicyIdentity
    let candidatePolicy: MemoryPolicyIdentity
    let passed: Bool
    let changedPaths: [String]
    let changedSymbols: [String]
    let dimensions: MemoryReviewDimensions
    let failures: [String]
    let advisory: [String]
    let limitationCount: Int
    let artifact: AgentArtifactReference

    init(report: MemoryReviewReport, artifact: AgentArtifactReference) {
        proposalReference = report.proposalReference
        baseSourceSnapshotSHA256 = report.baseSourceSnapshotSHA256
        candidateSourceSnapshotSHA256 = report.candidateSourceSnapshotSHA256
        baselinePolicy = report.baselinePolicy
        candidatePolicy = report.candidatePolicy
        passed = report.passed
        changedPaths = report.changedPaths
        changedSymbols = report.changedSymbols
        dimensions = report.dimensions
        failures = report.findings.filter {
            $0.gateable && $0.outcome == .failed
        }.map(\.id).sorted()
        advisory = report.findings.filter {
            !$0.gateable
        }.map(\.id).sorted()
        limitationCount = report.limitations.count
        self.artifact = artifact
    }
}

private struct ChangeReviewAgentPacket: Encodable {
    let schemaVersion = 1
    let format = "agent-change-review"
    let proposalReference: ReviewProposalReference
    let base: String
    let candidateSnapshotSHA256: String
    let passed: Bool
    let metrics: ReviewMetrics
    let changedPaths: [String]
    let changedSymbols: [String]
    let policyFailures: [String]
    let requirements: [AgentRequirementSummary]
    let findingIDs: [String]
    let advisoryLeadCount: Int
    let limitationCount: Int
    let artifact: AgentArtifactReference

    init(report: ChangeReviewReport, artifact: AgentArtifactReference) {
        proposalReference = report.proposalReference
        base = report.base
        candidateSnapshotSHA256 = report.candidateSnapshotSHA256
        passed = report.passed
        metrics = report.metrics
        changedPaths = Array(Set(report.files.flatMap { [$0.previousPath, $0.path].compactMap { $0 } })).sorted()
        changedSymbols = Array(Set(report.declarations.compactMap { ($0.after ?? $0.before)?.qualifiedName })).sorted()
        policyFailures = report.policyResults.filter { !$0.passed }.map(\.id).sorted()
        requirements = report.requirements.map {
            AgentRequirementSummary(id: $0.id, outcome: $0.outcome)
        }.sorted { $0.id < $1.id }
        findingIDs = report.findings.map(\.stableID).sorted()
        advisoryLeadCount = report.advisoryLeads.count + report.patternComparisons.filter { $0.evidence == .advisory }.count + report.conceptualOverlap.count
        limitationCount = report.limitations.count
        self.artifact = artifact
    }
}

private struct AgentMutationSummary: Encodable {
    let id: String
    let operatorID: String
    let path: String
    let line: Int
    let outcome: ReviewMutationOutcome
    let commandArgvSHA256: [String]
    let commandOutputSHA256: [String]
}

private struct ReviewChallengeAgentPacket: Encodable {
    let schemaVersion = 1
    let format = "agent-test-challenge"
    let proposalReference: ReviewProposalReference
    let reviewSnapshotSHA256: String
    let operatorRegistrySHA256: String
    let testScopeSHA256: String
    let baselineTestsPassed: Bool
    let testMode: String
    let killed: Int
    let survived: Int
    let passed: Bool
    let requirements: [AgentRequirementSummary]
    let mutations: [AgentMutationSummary]
    let limitationCount: Int
    let artifact: AgentArtifactReference

    init(report: TestChallengeReport, artifact: AgentArtifactReference) {
        proposalReference = report.proposalReference
        reviewSnapshotSHA256 = report.reviewSnapshotSHA256
        operatorRegistrySHA256 = report.operatorRegistrySHA256
        testScopeSHA256 = report.testScopeSHA256
        baselineTestsPassed = report.baselineTestsPassed
        testMode = report.testMode
        killed = report.killed
        survived = report.survived
        passed = report.passed
        requirements = report.requirementEvidence.map {
            AgentRequirementSummary(id: $0.id, outcome: $0.outcome)
        }.sorted { $0.id < $1.id }
        mutations = report.mutations.map {
            AgentMutationSummary(
                id: $0.id, operatorID: $0.operatorID, path: $0.path,
                line: $0.line, outcome: $0.outcome,
                commandArgvSHA256: $0.commands.map(\.argvSHA256),
                commandOutputSHA256: $0.commands.map(\.outputSHA256)
            )
        }
        limitationCount = report.limitations.count
        self.artifact = artifact
    }
}

private struct HealthComparisonAgentPacket: Encodable {
    let schemaVersion = 1
    let format = "agent-repository-health-comparison"
    let proposalReference: ReviewProposalReference
    let baselineSnapshotSHA256: String
    let candidateSnapshotSHA256: String
    let dimensions: [RepositoryHealthDimensionChange]
    let interpretation: [String]
    let artifact: AgentArtifactReference

    init(report: RepositoryHealthComparison, artifact: AgentArtifactReference) {
        proposalReference = report.proposalReference
        baselineSnapshotSHA256 = report.baseline.snapshotSHA256
        candidateSnapshotSHA256 = report.candidate.snapshotSHA256
        dimensions = report.dimensions
        interpretation = report.interpretation
        self.artifact = artifact
    }
}

private func decodeHealth(from url: URL) throws -> RepositoryHealthReport {
    let data = try BoundedFileReader.read(
        from: url,
        maximumBytes: StructuredDocumentLimits.evidenceOrState
    )
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let format = object["format"] as? String else {
        throw ValidationError("Health input must be a JSON object with a format field.")
    }
    switch format {
    case "swiftassist-repository-health":
        return try ReviewArtifactLoader.loadRepositoryHealth(from: url)
    case "swiftassist-change-review":
        return try ReviewArtifactLoader.loadChangeReview(from: url).health
    default:
        throw ValidationError("Health input must be a repository-health or change-review artifact.")
    }
}

private func human(_ report: ChangeReviewReport, maximumItems: Int) -> String {
    var lines = [
        "Change review: \(report.base) → working tree",
        "Swift files: +\(report.metrics.filesAdded) -\(report.metrics.filesRemoved) ~\(report.metrics.filesModified)",
        "Declarations: +\(report.metrics.declarationsAdded) -\(report.metrics.declarationsRemoved) ~\(report.metrics.declarationsModified)",
        "Public API: +\(report.metrics.publicSymbolsAdded) -\(report.metrics.publicSymbolsRemoved) (net \(report.metrics.syntaxPublicAPIGrowth)); protocols: +\(report.metrics.protocolsAdded); dependency edges: +\(report.metrics.dependencyEdgesAdded)",
        "Policy: \(report.passed ? "passed" : "failed")",
    ]
    for value in report.policyResults.filter({ !$0.passed }).prefix(maximumItems) {
        lines.append("Policy failure [\(value.id)]: \(value.detail)")
    }
    for value in report.requirements.prefix(maximumItems) {
        lines.append("Intent [\(value.id)]: \(value.outcome.rawValue) — \(value.evidence.first ?? value.description)")
    }
    for lead in report.advisoryLeads.prefix(maximumItems) {
        lines.append("Advisory: \(lead)")
    }
    for comparison in report.patternComparisons.filter({ $0.evidence == .advisory }).prefix(maximumItems) {
        lines.append("Pattern [\(comparison.patternID)]: \(comparison.assessment)")
    }
    for overlap in report.conceptualOverlap.prefix(maximumItems) {
        lines.append("Conceptual overlap: \(overlap.subject) and \(overlap.candidate); semantic identity remains unproven.")
    }
    if report.findings.count > maximumItems {
        lines.append("\(report.findings.count - maximumItems) additional findings are available in JSON output.")
    }
    return lines.joined(separator: "\n")
}
