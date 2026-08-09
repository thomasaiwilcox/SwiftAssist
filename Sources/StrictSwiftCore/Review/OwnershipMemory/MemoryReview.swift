import Foundation

public struct MemoryReviewRequest: Sendable {
    public let projectRoot: URL
    public let baseRevision: String?
    public let beforeDirectory: URL?
    public let policyURL: URL?
    public let baselineCompilerOwnershipEvidenceURL: URL?
    public let candidateCompilerOwnershipEvidenceURL: URL?
    public let baselineRuntimeMemoryEvidenceURL: URL?
    public let candidateRuntimeMemoryEvidenceURL: URL?
    public let candidateProjectEvidenceURL: URL?
    public let evaluationDate: String

    public init(
        projectRoot: URL,
        baseRevision: String? = "HEAD",
        beforeDirectory: URL? = nil,
        policyURL: URL? = nil,
        baselineCompilerOwnershipEvidenceURL: URL? = nil,
        candidateCompilerOwnershipEvidenceURL: URL? = nil,
        baselineRuntimeMemoryEvidenceURL: URL? = nil,
        candidateRuntimeMemoryEvidenceURL: URL? = nil,
        candidateProjectEvidenceURL: URL? = nil,
        evaluationDate: String = ReviewEvaluationClock.todayUTC()
    ) {
        self.projectRoot = projectRoot
        self.baseRevision = baseRevision
        self.beforeDirectory = beforeDirectory
        self.policyURL = policyURL
        self.baselineCompilerOwnershipEvidenceURL = baselineCompilerOwnershipEvidenceURL
        self.candidateCompilerOwnershipEvidenceURL = candidateCompilerOwnershipEvidenceURL
        self.baselineRuntimeMemoryEvidenceURL = baselineRuntimeMemoryEvidenceURL
        self.candidateRuntimeMemoryEvidenceURL = candidateRuntimeMemoryEvidenceURL
        self.candidateProjectEvidenceURL = candidateProjectEvidenceURL
        self.evaluationDate = evaluationDate
    }
}

public enum MemoryReviewOutcome: String, Codable, Sendable {
    case passed
    case failed
    case advisory
    case unassessable
}

public struct MemoryReviewFinding: Codable, Hashable, Sendable {
    public let id: String
    public let policyID: String?
    public let outcome: MemoryReviewOutcome
    public let gateable: Bool
    public let detail: String
    public let evidenceSHA256: [String]

    public init(
        id: String,
        policyID: String? = nil,
        outcome: MemoryReviewOutcome,
        gateable: Bool,
        detail: String,
        evidenceSHA256: [String] = []
    ) {
        self.id = id
        self.policyID = policyID
        self.outcome = outcome
        self.gateable = gateable
        self.detail = detail
        self.evidenceSHA256 = evidenceSHA256.sorted()
    }
}

public struct MemoryOwnershipEdgeDelta: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let source: String
    public let destination: String
    public let edgeKind: OwnershipEdgeKind
}

public struct MemoryReviewDimensions: Codable, Sendable {
    public let ownershipEdgesAdded: Int
    public let ownershipEdgesRemoved: Int
    public let staticCycleCandidateDelta: Int
    public let compilerFactDeltas: [CompilerOwnershipFactDelta]
    public let runtimeMetricDeltas: [RuntimeMemoryMetricDelta]
    public let unsafeCompilerSiteDelta: Int?
}

public struct MemoryReviewReport: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let proposalReference: ReviewProposalReference
    public let base: String
    public let baseSourceSnapshotSHA256: String
    public let candidateSourceSnapshotSHA256: String
    public let memoryPolicySHA256: String
    public let evaluationDate: String
    public let passed: Bool
    public let changedPaths: [String]
    public let changedSymbols: [String]
    public let ownershipDeltas: [MemoryOwnershipEdgeDelta]
    public let compilerComparison: CompilerOwnershipComparison?
    public let runtimeComparison: RuntimeMemoryComparison?
    public let dimensions: MemoryReviewDimensions
    public let findings: [MemoryReviewFinding]
    public let limitations: [String]

    public init(
        base: String,
        baseSourceSnapshotSHA256: String,
        candidateSourceSnapshotSHA256: String,
        memoryPolicySHA256: String,
        evaluationDate: String,
        changedPaths: [String],
        changedSymbols: [String],
        ownershipDeltas: [MemoryOwnershipEdgeDelta],
        compilerComparison: CompilerOwnershipComparison?,
        runtimeComparison: RuntimeMemoryComparison?,
        dimensions: MemoryReviewDimensions,
        findings: [MemoryReviewFinding],
        limitations: [String]
    ) {
        schemaVersion = 1
        format = "swiftassist-memory-review"
        proposalReference = ReviewProposalReference(
            document: "swiftassist-ownership-memory-engineering-proposal-v0.1.md",
            relevantSections: ["§18 Change-quality review integration", "§14 Repository memory policy"]
        )
        self.base = base
        self.baseSourceSnapshotSHA256 = baseSourceSnapshotSHA256
        self.candidateSourceSnapshotSHA256 = candidateSourceSnapshotSHA256
        self.memoryPolicySHA256 = memoryPolicySHA256
        self.evaluationDate = evaluationDate
        self.changedPaths = changedPaths
        self.changedSymbols = changedSymbols
        self.ownershipDeltas = ownershipDeltas
        self.compilerComparison = compilerComparison
        self.runtimeComparison = runtimeComparison
        self.dimensions = dimensions
        self.findings = findings.sorted { ($0.id, $0.policyID ?? "") < ($1.id, $1.policyID ?? "") }
        self.limitations = limitations.sorted()
        passed = !findings.contains { $0.gateable && $0.outcome == .failed }
    }
}

private struct MemoryReviewEvidence {
    let baselineCompiler: CompilerOwnershipEvidenceStore?
    let candidateCompiler: CompilerOwnershipEvidenceStore?
    let baselineRuntime: RuntimeMemoryEvidenceStore?
    let candidateRuntime: RuntimeMemoryEvidenceStore?
    let candidateProject: ProjectEvidenceStore?
}

private struct PreparedMemoryReview {
    let baseLabel: String
    let policy: LoadedMemoryPolicy
    let baselineWorkspace: WorkspaceSnapshot
    let candidateWorkspace: WorkspaceSnapshot
    let changedPaths: [String]
    let changedSymbols: [String]
    let evidence: MemoryReviewEvidence
    let baselineOwnership: OwnershipMemorySnapshot
    let candidateOwnership: OwnershipMemorySnapshot
    let ownershipDeltas: [MemoryOwnershipEdgeDelta]
    let compilerComparison: CompilerOwnershipComparison?
    let runtimeComparison: RuntimeMemoryComparison?
}

public struct MemoryReviewEngine: Sendable {
    public init() {}

    public func review(_ request: MemoryReviewRequest) async throws -> MemoryReviewReport {
        let prepared = try await prepareReview(request)
        let baselineCycleCount = staticCycleCount(prepared.baselineOwnership)
        let candidateCycleCount = staticCycleCount(prepared.candidateOwnership)
        let compilerDeltas = prepared.compilerComparison?.outcome == .comparable
            ? prepared.compilerComparison?.deltas ?? [] : []
        let runtimeDeltas = prepared.runtimeComparison?.outcome == .comparable
            ? prepared.runtimeComparison?.metricDeltas ?? [] : []
        let unsafeDelta = compilerDeltas.first {
            $0.factKind == .unsafeMemoryOperation
        }?.delta
        let findings = reviewFindings(
            prepared,
            evaluationDate: request.evaluationDate,
            baselineCycleCount: baselineCycleCount,
            candidateCycleCount: candidateCycleCount,
            unsafeDelta: unsafeDelta
        )
        let dimensions = MemoryReviewDimensions(
            ownershipEdgesAdded: prepared.ownershipDeltas.filter { $0.kind == .added }.count,
            ownershipEdgesRemoved: prepared.ownershipDeltas.filter { $0.kind == .removed }.count,
            staticCycleCandidateDelta: candidateCycleCount - baselineCycleCount,
            compilerFactDeltas: compilerDeltas,
            runtimeMetricDeltas: runtimeDeltas,
            unsafeCompilerSiteDelta: unsafeDelta
        )
        return MemoryReviewReport(
            base: prepared.baseLabel,
            baseSourceSnapshotSHA256: prepared.baselineWorkspace.sourceSnapshotSHA256,
            candidateSourceSnapshotSHA256: prepared.candidateWorkspace.sourceSnapshotSHA256,
            memoryPolicySHA256: prepared.policy.sourceSHA256,
            evaluationDate: request.evaluationDate,
            changedPaths: prepared.changedPaths,
            changedSymbols: prepared.changedSymbols,
            ownershipDeltas: prepared.ownershipDeltas,
            compilerComparison: prepared.compilerComparison,
            runtimeComparison: prepared.runtimeComparison,
            dimensions: dimensions,
            findings: findings,
            limitations: reviewLimitations(prepared.evidence)
        )
    }

    private func prepareReview(_ request: MemoryReviewRequest) async throws -> PreparedMemoryReview {
        guard (request.baseRevision == nil) != (request.beforeDirectory == nil) else {
            throw ReviewError.invalidRequest("select exactly one of baseRevision or beforeDirectory")
        }
        guard Self.isValidDate(request.evaluationDate) else {
            throw ReviewError.invalidRequest("evaluationDate must be a valid YYYY-MM-DD date")
        }
        let candidateRoot = request.projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let baseline = try resolveBaseline(for: request, candidateRoot: candidateRoot)
        defer { baseline.shadow?.cleanup() }
        let loadedPolicy = try loadPolicy(from: request.policyURL, projectRoot: candidateRoot)
        let candidateWorkspace = try await WorkspaceLoader().load(
            projectRoot: candidateRoot,
            configuration: try Configuration.discoverAndLoad(in: candidateRoot)
        )
        let baseWorkspace = try await WorkspaceLoader().load(
            projectRoot: baseline.root,
            configuration: try Configuration.discoverAndLoad(in: baseline.root)
        )
        let changes = changedScope(base: baseWorkspace, candidate: candidateWorkspace)
        let evidence = try loadEvidence(
            request,
            baselineRoot: baseline.root,
            candidateRoot: candidateRoot,
            baselineWorkspace: baseWorkspace,
            candidateWorkspace: candidateWorkspace
        )
        let baseOverlay = (evidence.baselineCompiler?.workspaceOverlay ?? .empty)
            .merging(evidence.baselineRuntime?.workspaceOverlay ?? .empty)
        let candidateOverlay = (evidence.candidateCompiler?.workspaceOverlay ?? .empty)
            .merging(evidence.candidateRuntime?.workspaceOverlay ?? .empty)
        let baseOwnership = OwnershipMemorySnapshotBuilder().build(
            from: baseWorkspace,
            overlay: baseOverlay,
            lifecycleRoots: loadedPolicy.policy.lifecycleRoots
        )
        let candidateOwnership = OwnershipMemorySnapshotBuilder().build(
            from: candidateWorkspace,
            overlay: candidateOverlay,
            lifecycleRoots: loadedPolicy.policy.lifecycleRoots
        )
        let ownershipDeltas = ownershipDeltas(
            base: baseOwnership,
            candidate: candidateOwnership
        )
        let compilerComparison = zip(evidence.baselineCompiler, evidence.candidateCompiler).map {
            CompilerOwnershipEvidenceComparator.compare(
                baseline: $0.manifest,
                candidate: $1.manifest
            )
        }
        let runtimeComparison = zip(evidence.baselineRuntime, evidence.candidateRuntime).map {
            RuntimeMemoryEvidenceComparator.compare(
                baseline: $0.manifest,
                candidate: $1.manifest
            )
        }
        return PreparedMemoryReview(
            baseLabel: baseline.label,
            policy: loadedPolicy,
            baselineWorkspace: baseWorkspace,
            candidateWorkspace: candidateWorkspace,
            changedPaths: changes.paths,
            changedSymbols: changes.symbols,
            evidence: evidence,
            baselineOwnership: baseOwnership,
            candidateOwnership: candidateOwnership,
            ownershipDeltas: ownershipDeltas,
            compilerComparison: compilerComparison,
            runtimeComparison: runtimeComparison
        )
    }

    private func resolveBaseline(
        for request: MemoryReviewRequest,
        candidateRoot: URL
    ) throws -> (shadow: VerificationWorkspace?, root: URL, label: String) {
        if let before = request.beforeDirectory {
            let root = before.resolvingSymlinksInPath().standardizedFileURL
            return (nil, root, root.path)
        }
        let shadow = try VerificationWorkspace.create(
            projectRoot: candidateRoot,
            revision: request.baseRevision ?? "HEAD",
            overlayCurrentContent: false
        )
        return (shadow, shadow.root, shadow.revisionIdentity ?? request.baseRevision ?? "HEAD")
    }

    private func loadPolicy(from policyURL: URL?, projectRoot: URL) throws -> LoadedMemoryPolicy {
        if let policyURL {
            return try MemoryPolicyLoader.load(from: policyURL, projectRoot: projectRoot)
        }
        guard let discovered = try MemoryPolicyLoader.discover(in: projectRoot) else {
            throw ReviewError.invalidRequest("memory review requires .swiftassist/memory.yml or --policy")
        }
        return discovered
    }

    private func loadEvidence(
        _ request: MemoryReviewRequest,
        baselineRoot: URL,
        candidateRoot: URL,
        baselineWorkspace: WorkspaceSnapshot,
        candidateWorkspace: WorkspaceSnapshot
    ) throws -> MemoryReviewEvidence {
        let baselineCompiler = try request.baselineCompilerOwnershipEvidenceURL.map {
            try CompilerOwnershipEvidenceStore.load(
                from: $0,
                projectRoot: baselineRoot,
                sourceFiles: baselineWorkspace.sourceFiles
            )
        }
        let candidateCompiler = try request.candidateCompilerOwnershipEvidenceURL.map {
            try CompilerOwnershipEvidenceStore.load(
                from: $0,
                projectRoot: candidateRoot,
                sourceFiles: candidateWorkspace.sourceFiles
            )
        }
        let baselineRuntime = try request.baselineRuntimeMemoryEvidenceURL.map {
            try RuntimeMemoryEvidenceStore.load(
                from: $0,
                expectedSourceSnapshotSHA256: baselineWorkspace.sourceSnapshotSHA256
            )
        }
        let candidateRuntime = try request.candidateRuntimeMemoryEvidenceURL.map {
            try RuntimeMemoryEvidenceStore.load(
                from: $0,
                expectedSourceSnapshotSHA256: candidateWorkspace.sourceSnapshotSHA256
            )
        }
        let candidateProject = try request.candidateProjectEvidenceURL.map {
            try ProjectEvidenceStore.load(
                from: $0,
                projectRoot: candidateRoot,
                sourceFiles: candidateWorkspace.sourceFiles,
                projectEvidenceRuleIds: ["strict-memory-safety-disabled"]
            )
        }
        return MemoryReviewEvidence(
            baselineCompiler: baselineCompiler,
            candidateCompiler: candidateCompiler,
            baselineRuntime: baselineRuntime,
            candidateRuntime: candidateRuntime,
            candidateProject: candidateProject
        )
    }

    private func reviewFindings(
        _ prepared: PreparedMemoryReview,
        evaluationDate: String,
        baselineCycleCount: Int,
        candidateCycleCount: Int,
        unsafeDelta: Int?
    ) -> [MemoryReviewFinding] {
        let evidence = prepared.evidence
        let policy = prepared.policy.policy
        var findings = expiredUnsafeBoundaryFindings(
            policy: policy,
            evaluationDate: evaluationDate
        )
        findings += strictMemorySafetyFindings(
            policy: policy,
            projectEvidence: evidence.candidateProject,
            compilerEvidence: evidence.candidateCompiler
        )
        findings += repositoryContractFindings(
            policy: policy,
            snapshot: prepared.candidateOwnership
        )
        findings += hotPathFindings(
            policy: policy,
            changedPaths: Set(prepared.changedPaths),
            baseWorkspace: prepared.baselineWorkspace,
            candidateWorkspace: prepared.candidateWorkspace,
            baseCompiler: evidence.baselineCompiler,
            candidateCompiler: evidence.candidateCompiler,
            baseRuntime: evidence.baselineRuntime,
            candidateRuntime: evidence.candidateRuntime
        )
        if candidateCycleCount > baselineCycleCount {
            findings.append(MemoryReviewFinding(
                id: "static-retention-cycle-candidate-growth",
                outcome: .advisory,
                gateable: false,
                detail: "Closed static retaining paths increased by \(candidateCycleCount - baselineCycleCount); runtime roots and release paths remain unproven."
            ))
        }
        if let candidateRuntime = evidence.candidateRuntime,
           candidateRuntime.manifest.outcome.processTerminated {
            findings.append(MemoryReviewFinding(
                id: "runtime-process-termination-observed",
                outcome: .advisory,
                gateable: false,
                detail: "The candidate runtime scenario observed process termination; no repository policy in this review declares that outcome as a gate.",
                evidenceSHA256: [candidateRuntime.manifestSHA256]
            ))
        }
        if let unsafeDelta, unsafeDelta > 0 {
            findings.append(MemoryReviewFinding(
                id: "unsafe-api-surface-growth",
                outcome: .advisory,
                gateable: false,
                detail: "Matched compiler evidence contains \(unsafeDelta) additional unsafe operation site(s); policy-boundary findings are reported separately.",
                evidenceSHA256: [
                    evidence.baselineCompiler?.manifestSHA256,
                    evidence.candidateCompiler?.manifestSHA256,
                ]
                    .compactMap { $0 }
            ))
        }
        return findings
    }

    private func reviewLimitations(_ evidence: MemoryReviewEvidence) -> [String] {
        var limitations = [
            "Memory and latency are independent dimensions; this report does not synthesize an aggregate score.",
            "Static retaining paths do not prove runtime leaks.",
        ]
        if evidence.baselineCompiler == nil || evidence.candidateCompiler == nil {
            limitations.append("A matched compiler-ownership evidence pair was not supplied.")
        }
        if evidence.baselineRuntime == nil || evidence.candidateRuntime == nil {
            limitations.append("A matched runtime-memory evidence pair was not supplied.")
        }
        return limitations
    }

    private func changedScope(
        base: WorkspaceSnapshot,
        candidate: WorkspaceSnapshot
    ) -> (paths: [String], symbols: [String]) {
        let old = Dictionary(uniqueKeysWithValues: base.sources.map { ($0.path, $0.sha256) })
        let new = Dictionary(uniqueKeysWithValues: candidate.sources.map { ($0.path, $0.sha256) })
        let paths = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }.sorted()
        let pathSet = Set(paths)
        let symbols = Set(
            base.index.declarations.filter { pathSet.contains($0.path) }.map(\.qualifiedName) +
                candidate.index.declarations.filter { pathSet.contains($0.path) }.map(\.qualifiedName)
        ).sorted()
        return (paths, symbols)
    }

    private func ownershipDeltas(
        base: OwnershipMemorySnapshot,
        candidate: OwnershipMemorySnapshot
    ) -> [MemoryOwnershipEdgeDelta] {
        func values(_ snapshot: OwnershipMemorySnapshot) -> [String: MemoryOwnershipEdgeDelta] {
            Dictionary(uniqueKeysWithValues: snapshot.edges.compactMap { edge in
                guard let source = snapshot.node(id: edge.source),
                      let destination = snapshot.node(id: edge.destination) else { return nil }
                let key = [source.qualifiedName, destination.qualifiedName, edge.kind.rawValue]
                    .joined(separator: "|")
                return (key, MemoryOwnershipEdgeDelta(
                    kind: .added,
                    source: source.qualifiedName,
                    destination: destination.qualifiedName,
                    edgeKind: edge.kind
                ))
            })
        }
        let old = values(base), new = values(candidate)
        let removed = Set(old.keys).subtracting(new.keys).compactMap { key -> MemoryOwnershipEdgeDelta? in
            guard let value = old[key] else { return nil }
            return MemoryOwnershipEdgeDelta(
                kind: .removed,
                source: value.source,
                destination: value.destination,
                edgeKind: value.edgeKind
            )
        }
        let added = Set(new.keys).subtracting(old.keys).compactMap { new[$0] }
        return (removed + added).sorted {
            ($0.kind.rawValue, $0.source, $0.destination, $0.edgeKind.rawValue) <
                ($1.kind.rawValue, $1.source, $1.destination, $1.edgeKind.rawValue)
        }
    }

    private func staticCycleCount(_ snapshot: OwnershipMemorySnapshot) -> Int {
        snapshot.nodes.reduce(into: 0) { count, node in
            count += snapshot.retentionPaths(
                from: node.id,
                maximumDepth: 12,
                maximumPaths: 64
            ).count
        }
    }

    private static func isValidDate(_ value: String) -> Bool {
        guard value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        return DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: parts[0], month: parts[1], day: parts[2]
        ).isValidDate(in: calendar)
    }
}

private func zip<A, B>(_ lhs: A?, _ rhs: B?) -> (A, B)? {
    guard let lhs, let rhs else { return nil }
    return (lhs, rhs)
}
