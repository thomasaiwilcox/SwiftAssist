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
    public let baselineWorkspaceEvidenceURL: URL?
    public let candidateWorkspaceEvidenceURL: URL?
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
        baselineWorkspaceEvidenceURL: URL? = nil,
        candidateWorkspaceEvidenceURL: URL? = nil,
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
        self.baselineWorkspaceEvidenceURL = baselineWorkspaceEvidenceURL
        self.candidateWorkspaceEvidenceURL = candidateWorkspaceEvidenceURL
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
    public let location: Location?

    public init(
        id: String,
        policyID: String? = nil,
        outcome: MemoryReviewOutcome,
        gateable: Bool,
        detail: String,
        evidenceSHA256: [String] = [],
        location: Location? = nil
    ) {
        self.id = id
        self.policyID = policyID
        self.outcome = outcome
        self.gateable = gateable
        self.detail = detail
        self.evidenceSHA256 = evidenceSHA256.sorted()
        self.location = location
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
    public let ownershipContractsAdded: Int
    public let ownershipContractsRemoved: Int
    public let ownershipContractsModified: Int
    public let ownershipZonesChanged: Int
    public let ownershipSignatureChanges: Int
    public let contractEvaluationChanges: Int
}

public struct MemoryReviewReport: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let proposalReference: ReviewProposalReference
    public let base: String
    public let baseSourceSnapshotSHA256: String
    public let candidateSourceSnapshotSHA256: String
    public let memoryPolicySHA256: String
    public let baselinePolicy: MemoryPolicyIdentity
    public let candidatePolicy: MemoryPolicyIdentity
    public let evaluationDate: String
    public let passed: Bool
    public let changedPaths: [String]
    public let changedSymbols: [String]
    public let ownershipDeltas: [MemoryOwnershipEdgeDelta]
    public let ownershipContractDeltas: [OwnershipContractDelta]
    public let ownershipZoneDeltas: [OwnershipZoneDelta]
    public let contractEvaluationDeltas: [OwnershipContractEvaluationDelta]
    public let ownershipSignatureDeltas: [OwnershipSignatureDiff]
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
        baselinePolicy: MemoryPolicyIdentity,
        candidatePolicy: MemoryPolicyIdentity,
        evaluationDate: String,
        changedPaths: [String],
        changedSymbols: [String],
        ownershipDeltas: [MemoryOwnershipEdgeDelta],
        ownershipContractDeltas: [OwnershipContractDelta],
        ownershipZoneDeltas: [OwnershipZoneDelta],
        contractEvaluationDeltas: [OwnershipContractEvaluationDelta],
        ownershipSignatureDeltas: [OwnershipSignatureDiff],
        compilerComparison: CompilerOwnershipComparison?,
        runtimeComparison: RuntimeMemoryComparison?,
        dimensions: MemoryReviewDimensions,
        findings: [MemoryReviewFinding],
        limitations: [String]
    ) {
        schemaVersion = 2
        format = "swiftassist-memory-review"
        proposalReference = ReviewProposalReference(
            document: "swiftassist-ownership-contracts-change-review-proposal-v0.1.md",
            relevantSections: ["§11 Ownership-aware memory review", "§7 Derived ownership signatures"]
        )
        self.base = base
        self.baseSourceSnapshotSHA256 = baseSourceSnapshotSHA256
        self.candidateSourceSnapshotSHA256 = candidateSourceSnapshotSHA256
        self.memoryPolicySHA256 = memoryPolicySHA256
        self.baselinePolicy = baselinePolicy
        self.candidatePolicy = candidatePolicy
        self.evaluationDate = evaluationDate
        self.changedPaths = changedPaths
        self.changedSymbols = changedSymbols
        self.ownershipDeltas = ownershipDeltas
        self.ownershipContractDeltas = ownershipContractDeltas
        self.ownershipZoneDeltas = ownershipZoneDeltas
        self.contractEvaluationDeltas = contractEvaluationDeltas
        self.ownershipSignatureDeltas = ownershipSignatureDeltas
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
    let baselineWorkspaceOverlay: WorkspaceEvidenceOverlay
    let candidateWorkspaceOverlay: WorkspaceEvidenceOverlay
    let candidateProject: ProjectEvidenceStore?
}

private struct PreparedMemoryReview {
    let baseLabel: String
    let policy: LoadedMemoryPolicy
    let baselinePolicy: LoadedMemoryPolicy?
    let policyRelativePath: String
    let baselineWorkspace: WorkspaceSnapshot
    let candidateWorkspace: WorkspaceSnapshot
    let changedPaths: [String]
    let changedSymbols: [String]
    let evidence: MemoryReviewEvidence
    let baselineOwnership: OwnershipMemorySnapshot
    let candidateOwnership: OwnershipMemorySnapshot
    let ownershipDeltas: [MemoryOwnershipEdgeDelta]
    let ownershipContractDeltas: [OwnershipContractDelta]
    let ownershipZoneDeltas: [OwnershipZoneDelta]
    let contractEvaluationDeltas: [OwnershipContractEvaluationDelta]
    let ownershipSignatureDeltas: [OwnershipSignatureDiff]
    let compilerComparison: CompilerOwnershipComparison?
    let runtimeComparison: RuntimeMemoryComparison?
}

public struct MemoryReviewEngine: Sendable {
    public init() {}

    public func review(_ request: MemoryReviewRequest) async throws -> MemoryReviewReport {
        try MemoryReviewFindingCatalog.validate()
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
            unsafeCompilerSiteDelta: unsafeDelta,
            ownershipContractsAdded: prepared.ownershipContractDeltas.filter { $0.kind == .added }.count,
            ownershipContractsRemoved: prepared.ownershipContractDeltas.filter { $0.kind == .removed }.count,
            ownershipContractsModified: prepared.ownershipContractDeltas.filter { $0.kind == .modified }.count,
            ownershipZonesChanged: prepared.ownershipZoneDeltas.count,
            ownershipSignatureChanges: prepared.ownershipSignatureDeltas.reduce(0) { $0 + $1.changes.count },
            contractEvaluationChanges: prepared.contractEvaluationDeltas.count
        )
        let baselinePolicyIdentity = policyIdentity(
            prepared.baselinePolicy,
            path: prepared.policyRelativePath
        )
        let candidatePolicyIdentity = policyIdentity(
            prepared.policy,
            path: prepared.policyRelativePath
        )
        return MemoryReviewReport(
            base: prepared.baseLabel,
            baseSourceSnapshotSHA256: prepared.baselineWorkspace.sourceSnapshotSHA256,
            candidateSourceSnapshotSHA256: prepared.candidateWorkspace.sourceSnapshotSHA256,
            memoryPolicySHA256: prepared.policy.sourceSHA256,
            baselinePolicy: baselinePolicyIdentity,
            candidatePolicy: candidatePolicyIdentity,
            evaluationDate: request.evaluationDate,
            changedPaths: prepared.changedPaths,
            changedSymbols: prepared.changedSymbols,
            ownershipDeltas: prepared.ownershipDeltas,
            ownershipContractDeltas: prepared.ownershipContractDeltas,
            ownershipZoneDeltas: prepared.ownershipZoneDeltas,
            contractEvaluationDeltas: prepared.contractEvaluationDeltas,
            ownershipSignatureDeltas: prepared.ownershipSignatureDeltas,
            compilerComparison: prepared.compilerComparison,
            runtimeComparison: prepared.runtimeComparison,
            dimensions: dimensions,
            findings: findings,
            limitations: reviewLimitations(prepared)
        )
    }

    private func policyIdentity(
        _ policy: LoadedMemoryPolicy?,
        path: String
    ) -> MemoryPolicyIdentity {
        MemoryPolicyIdentity(
            present: policy != nil,
            path: path,
            schemaVersion: policy?.sourceSchemaVersion,
            sourceSHA256: policy?.sourceSHA256,
            normalizedSHA256: policy?.normalizedSHA256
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
        let policyRelativePath = WorkspaceLoader.relativePath(
            loadedPolicy.sourceURL,
            from: candidateRoot
        )
        let baselinePolicyURL = baseline.root.appendingPathComponent(policyRelativePath)
        let baselinePolicy: LoadedMemoryPolicy?
        if FileManager.default.fileExists(atPath: baselinePolicyURL.path) {
            baselinePolicy = try MemoryPolicyLoader.load(
                from: baselinePolicyURL,
                projectRoot: baseline.root
            )
        } else {
            baselinePolicy = nil
        }
        let candidateWorkspace = try await WorkspaceLoader().load(
            projectRoot: candidateRoot,
            configuration: try Configuration.discoverAndLoad(in: candidateRoot)
        )
        let baseWorkspace = try await WorkspaceLoader().load(
            projectRoot: baseline.root,
            configuration: try Configuration.discoverAndLoad(in: baseline.root)
        )
        var changes = changedScope(base: baseWorkspace, candidate: candidateWorkspace)
        if (loadedPolicy.sourceSchemaVersion == 2 || baselinePolicy?.sourceSchemaVersion == 2),
           baselinePolicy?.sourceSHA256 != loadedPolicy.sourceSHA256 {
            changes.paths = Array(Set(changes.paths + [policyRelativePath])).sorted()
        }
        let evidence = try loadEvidence(
            request,
            baselineRoot: baseline.root,
            candidateRoot: candidateRoot,
            baselineWorkspace: baseWorkspace,
            candidateWorkspace: candidateWorkspace
        )
        let baseOverlay = evidence.baselineWorkspaceOverlay
            .merging(evidence.baselineCompiler?.workspaceOverlay ?? .empty)
            .merging(evidence.baselineRuntime?.workspaceOverlay ?? .empty)
        let candidateOverlay = evidence.candidateWorkspaceOverlay
            .merging(evidence.candidateCompiler?.workspaceOverlay ?? .empty)
            .merging(evidence.candidateRuntime?.workspaceOverlay ?? .empty)
        let baseOwnership = OwnershipMemorySnapshotBuilder().build(
            from: baseWorkspace,
            overlay: baseOverlay,
            lifecycleRoots: baselinePolicy?.policy.lifecycleRoots ?? [],
            contracts: baselinePolicy?.normalizedPolicy.contractRegistry ?? .empty
        )
        let candidateOwnership = OwnershipMemorySnapshotBuilder().build(
            from: candidateWorkspace,
            overlay: candidateOverlay,
            lifecycleRoots: loadedPolicy.policy.lifecycleRoots,
            contracts: loadedPolicy.normalizedPolicy.contractRegistry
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
        let contractDeltas = OwnershipReviewDiff.contracts(
            baseline: baseOwnership.contractRegistry,
            candidate: candidateOwnership.contractRegistry
        )
        let zoneDeltas = OwnershipReviewDiff.zones(
            baseline: baseOwnership.contractRegistry,
            candidate: candidateOwnership.contractRegistry
        )
        let evaluationDeltas = OwnershipReviewDiff.evaluations(
            baseline: baseOwnership.contractEvaluations,
            candidate: candidateOwnership.contractEvaluations
        )
        let signatureDeltas = OwnershipReviewDiff.signatures(
            baseline: baseOwnership.signatures,
            candidate: candidateOwnership.signatures
        )
        return PreparedMemoryReview(
            baseLabel: baseline.label,
            policy: loadedPolicy,
            baselinePolicy: baselinePolicy,
            policyRelativePath: policyRelativePath,
            baselineWorkspace: baseWorkspace,
            candidateWorkspace: candidateWorkspace,
            changedPaths: changes.paths,
            changedSymbols: changes.symbols,
            evidence: evidence,
            baselineOwnership: baseOwnership,
            candidateOwnership: candidateOwnership,
            ownershipDeltas: ownershipDeltas,
            ownershipContractDeltas: contractDeltas,
            ownershipZoneDeltas: zoneDeltas,
            contractEvaluationDeltas: evaluationDeltas,
            ownershipSignatureDeltas: signatureDeltas,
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
        let baselineWorkspaceOverlay = try request.baselineWorkspaceEvidenceURL.map {
            try WorkspaceEvidenceOverlayStore.load(
                from: $0,
                expectedSourceSnapshotSHA256: baselineWorkspace.sourceSnapshotSHA256
            ).overlay
        } ?? .empty
        let candidateWorkspaceOverlay = try request.candidateWorkspaceEvidenceURL.map {
            try WorkspaceEvidenceOverlayStore.load(
                from: $0,
                expectedSourceSnapshotSHA256: candidateWorkspace.sourceSnapshotSHA256
            ).overlay
        } ?? .empty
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
            baselineWorkspaceOverlay: baselineWorkspaceOverlay,
            candidateWorkspaceOverlay: candidateWorkspaceOverlay,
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
        if policy.schemaVersion == 1 {
            findings += repositoryContractFindings(
                policy: policy,
                snapshot: prepared.candidateOwnership
            )
        } else {
            findings += ownershipContractFindings(prepared)
            findings += ownershipSignatureFindings(prepared)
            findings += ownershipZoneFindings(prepared)
        }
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

    private func ownershipContractFindings(
        _ prepared: PreparedMemoryReview
    ) -> [MemoryReviewFinding] {
        let snapshot = prepared.candidateOwnership
        func evaluationKey(_ value: OwnershipContractEvaluation) -> String {
            [value.contractID, value.requirement.rawValue, value.requirementDetail]
                .joined(separator: "|")
        }
        let baseline = Dictionary(uniqueKeysWithValues:
            prepared.baselineOwnership.contractEvaluations.map { (evaluationKey($0), $0) }
        )
        return snapshot.contractEvaluations.compactMap { evaluation -> MemoryReviewFinding? in
            switch evaluation.status {
            case .satisfied, .notAsserted:
                return nil
            case .advisory:
                guard evaluation.requirement == .ownerPolicy ||
                        evaluation.requirement == .escapePolicy else { return nil }
                return MemoryReviewFinding(
                    id: evaluation.requirement == .ownerPolicy
                        ? "ownership-owner-policy-unassessable"
                        : "ownership-escape-forbidden",
                    policyID: evaluation.contractID,
                    outcome: .advisory,
                    gateable: false,
                    detail: evaluation.detail,
                    evidenceSHA256: evaluation.supportingArtifactSHA256,
                    location: evaluation.resolution.resolvedNodeIDs.first.flatMap {
                        snapshot.node(id: $0)?.location
                    }
                )
            case .unassessable:
                return MemoryReviewFinding(
                    id: evaluation.requirement == .subjectResolution
                        ? "ownership-contract-unresolved"
                        : "ownership-owner-policy-unassessable",
                    policyID: evaluation.contractID,
                    outcome: .unassessable,
                    gateable: false,
                    detail: evaluation.detail,
                    evidenceSHA256: evaluation.supportingArtifactSHA256
                )
            case .violated:
                let introduced = baseline[evaluationKey(evaluation)]?.status != .violated
                return MemoryReviewFinding(
                    id: findingID(for: evaluation.requirement),
                    policyID: evaluation.contractID,
                    outcome: introduced ? .failed : .advisory,
                    gateable: introduced && evaluation.resolution.identityCompleteness == .exact,
                    detail: introduced
                        ? evaluation.detail
                        : "Pre-existing contract violation: " + evaluation.detail,
                    evidenceSHA256: evaluation.supportingArtifactSHA256,
                    location: evaluation.resolution.resolvedNodeIDs.first.flatMap {
                        snapshot.node(id: $0)?.location
                    }
                )
            }
        }
    }

    private func findingID(
        for requirement: OwnershipContractRequirementKind
    ) -> String {
        switch requirement {
        case .subjectResolution: "ownership-contract-unresolved"
        case .ownershipModel: "ownership-model-violated"
        case .transferPolicy: "ownership-transfer-policy-violated"
        case .escapePolicy: "ownership-escape-forbidden"
        case .ownerPolicy: "ownership-owner-policy-violated"
        case .lifecycle: "ownership-lifecycle-drift"
        case .terminalOperations: "ownership-terminal-operation-drift"
        case .cacheBounds: "ownership-cache-contract-drift"
        }
    }

    private func ownershipSignatureFindings(
        _ prepared: PreparedMemoryReview
    ) -> [MemoryReviewFinding] {
        prepared.ownershipSignatureDeltas.flatMap { diff in
            let location = prepared.candidateOwnership.signatures.first {
                $0.callableQualifiedName == diff.callable
            }?.location
            return diff.changes.map { change in
                let id: String
                switch change.kind {
                case .parameterConvention:
                    id = "ownership-signature-parameter-changed"
                case .closureEscape:
                    id = "ownership-signature-closure-escape-changed"
                case .resultConvention:
                    id = "ownership-signature-result-changed"
                case .effectAdded, .effectRemoved:
                    id = "ownership-effect-introduced"
                }
                return MemoryReviewFinding(
                    id: id,
                    policyID: diff.callable,
                    outcome: .advisory,
                    gateable: false,
                    detail: "Ownership signature component '\(change.component)' changed from '\(change.before ?? "absent")' to '\(change.after ?? "absent")'.",
                    location: location
                )
            }
        }
    }

    private func ownershipZoneFindings(
        _ prepared: PreparedMemoryReview
    ) -> [MemoryReviewFinding] {
        let changed = Set(prepared.changedPaths)
        var findings: [MemoryReviewFinding] = []
        for zone in prepared.candidateOwnership.contractRegistry.zones {
            let changedZonePaths = changed.filter {
                $0 != prepared.policyRelativePath && zone.contains(repositoryRelativePath: $0)
            }
            guard !changedZonePaths.isEmpty else { continue }
            if zone.requirements.compilerOwnershipEvidenceOnChange == .required,
               (prepared.evidence.baselineCompiler == nil || prepared.evidence.candidateCompiler == nil) {
                findings.append(MemoryReviewFinding(
                    id: "ownership-zone-evidence-missing",
                    policyID: zone.id,
                    outcome: .failed,
                    gateable: true,
                    detail: "Ownership zone '\(zone.id)' changed without a baseline/candidate compiler-ownership evidence pair."
                ))
            }
            if let scenario = zone.requirements.runtimeScenarioOnChange {
                let baselineScenario = prepared.evidence.baselineRuntime?.manifest.scenario.id
                let candidateScenario = prepared.evidence.candidateRuntime?.manifest.scenario.id
                if baselineScenario != scenario || candidateScenario != scenario {
                    findings.append(MemoryReviewFinding(
                        id: "ownership-zone-evidence-missing",
                        policyID: zone.id,
                        outcome: .failed,
                        gateable: true,
                        detail: "Ownership zone '\(zone.id)' requires comparable runtime scenario '\(scenario)' on change."
                    ))
                }
            }
            if zone.mode == .lifetimeStrict ||
                zone.requirements.taskOwnershipDeclarations == .required {
                for task in prepared.candidateOwnership.nodes where
                    task.kind == .task &&
                    task.identity.path.map(zone.contains(repositoryRelativePath:)) == true &&
                    changedZonePaths.contains(task.identity.path ?? "") {
                    let declared = prepared.candidateOwnership.contractEvaluations.contains {
                        $0.resolution.resolvedNodeIDs.contains(task.id)
                    }
                    if !declared {
                        findings.append(MemoryReviewFinding(
                            id: "ownership-lifecycle-drift",
                            policyID: zone.id,
                            outcome: .failed,
                            gateable: true,
                            detail: "Stored task '\(task.qualifiedName)' in lifetime-strict zone '\(zone.id)' has no ownership contract.",
                            location: task.location
                        ))
                    }
                }
            }
            if zone.mode == .resourceStrict {
                for resource in prepared.candidateOwnership.nodes where
                    resource.kind == .uniqueResource &&
                    resource.identity.path.map(zone.contains(repositoryRelativePath:)) == true &&
                    changedZonePaths.contains(resource.identity.path ?? "") {
                    let declared = prepared.candidateOwnership.contractEvaluations.contains {
                        $0.resolution.resolvedNodeIDs.contains(resource.id)
                    }
                    if !declared {
                        findings.append(MemoryReviewFinding(
                            id: "ownership-model-violated",
                            policyID: zone.id,
                            outcome: .failed,
                            gateable: true,
                            detail: "Unique resource '\(resource.qualifiedName)' in resource-strict zone '\(zone.id)' has no contract.",
                            location: resource.location
                        ))
                    }
                }
            }
            if zone.requirements.explicitPublicAPIConventions == .required {
                let publicCallables = prepared.candidateWorkspace.index.declarations.filter {
                    changedZonePaths.contains($0.path) &&
                        [.public, .open].contains($0.accessibility) &&
                        [.function, .initializer].contains($0.kind)
                }
                for callable in publicCallables {
                    let signatures = prepared.candidateOwnership.signatures(matching: callable.qualifiedName)
                    for signature in signatures where signature.parameters.contains(where: {
                        $0.convention == .implicitDefault
                    }) {
                        findings.append(MemoryReviewFinding(
                            id: "ownership-signature-parameter-changed",
                            policyID: zone.id,
                            outcome: .failed,
                            gateable: true,
                            detail: "Public callable '\(callable.qualifiedName)' in zone '\(zone.id)' lacks explicit ownership conventions for one or more parameters.",
                            location: signature.location
                        ))
                    }
                }
            }
        }
        return findings
    }

    private func reviewLimitations(_ prepared: PreparedMemoryReview) -> [String] {
        let evidence = prepared.evidence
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
        if prepared.baselinePolicy == nil {
            limitations.append(
                "The baseline has no memory policy at '\(prepared.policyRelativePath)'; its policy state is explicitly absent."
            )
        }
        let semanticAvailable = prepared.candidateOwnership.capabilities.contains {
            $0.capability == .semantic && $0.availability == .available
        }
        if prepared.policy.sourceSchemaVersion == 2, !semanticAvailable {
            limitations.append(
                "Resolved ownership call-site impact is unavailable without typed semantic relation coverage; source-index name matches remain conservative."
            )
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
            var values: [String: MemoryOwnershipEdgeDelta] = [:]
            for edge in snapshot.edges {
                guard let source = snapshot.node(id: edge.source),
                      let destination = snapshot.node(id: edge.destination) else { continue }
                // Qualified names alone do not distinguish overloads. Keep the
                // comparison source-hash independent, but include the stable
                // declaration shape so equivalent snapshots compare cleanly.
                // Assignment deliberately coalesces duplicate observations of
                // the same logical relationship instead of trapping.
                let key = [
                    source.qualifiedName,
                    source.kind.rawValue,
                    source.typeName ?? "",
                    destination.qualifiedName,
                    destination.kind.rawValue,
                    destination.typeName ?? "",
                    edge.kind.rawValue,
                ]
                    .joined(separator: "|")
                values[key] = MemoryOwnershipEdgeDelta(
                    kind: .added,
                    source: source.qualifiedName,
                    destination: destination.qualifiedName,
                    edgeKind: edge.kind
                )
            }
            return values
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
