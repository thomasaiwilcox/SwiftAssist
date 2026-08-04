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

public struct MemoryReviewEngine: Sendable {
    public init() {}

    public func review(_ request: MemoryReviewRequest) async throws -> MemoryReviewReport {
        guard (request.baseRevision == nil) != (request.beforeDirectory == nil) else {
            throw ReviewError.invalidRequest("select exactly one of baseRevision or beforeDirectory")
        }
        guard Self.isValidDate(request.evaluationDate) else {
            throw ReviewError.invalidRequest("evaluationDate must be a valid YYYY-MM-DD date")
        }
        let candidateRoot = request.projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let shadow: VerificationWorkspace?
        let baseRoot: URL
        let baseLabel: String
        if let before = request.beforeDirectory {
            shadow = nil
            baseRoot = before.resolvingSymlinksInPath().standardizedFileURL
            baseLabel = baseRoot.path
        } else {
            let created = try VerificationWorkspace.create(
                projectRoot: candidateRoot,
                revision: request.baseRevision ?? "HEAD",
                overlayCurrentContent: false
            )
            shadow = created
            baseRoot = created.root
            baseLabel = created.revisionIdentity ?? request.baseRevision ?? "HEAD"
        }
        defer { shadow?.cleanup() }

        let loadedPolicy: LoadedMemoryPolicy
        if let policyURL = request.policyURL {
            loadedPolicy = try MemoryPolicyLoader.load(from: policyURL, projectRoot: candidateRoot)
        } else {
            guard let discovered = try MemoryPolicyLoader.discover(in: candidateRoot) else {
                throw ReviewError.invalidRequest("memory review requires .swiftassist/memory.yml or --policy")
            }
            loadedPolicy = discovered
        }
        let candidateWorkspace = try await WorkspaceLoader().load(
            projectRoot: candidateRoot,
            configuration: try Configuration.discoverAndLoad(in: candidateRoot)
        )
        let baseWorkspace = try await WorkspaceLoader().load(
            projectRoot: baseRoot,
            configuration: try Configuration.discoverAndLoad(in: baseRoot)
        )
        let changes = changedScope(base: baseWorkspace, candidate: candidateWorkspace)

        let baseCompiler = try request.baselineCompilerOwnershipEvidenceURL.map {
            try CompilerOwnershipEvidenceStore.load(
                from: $0, projectRoot: baseRoot, sourceFiles: baseWorkspace.sourceFiles
            )
        }
        let candidateCompiler = try request.candidateCompilerOwnershipEvidenceURL.map {
            try CompilerOwnershipEvidenceStore.load(
                from: $0, projectRoot: candidateRoot, sourceFiles: candidateWorkspace.sourceFiles
            )
        }
        let baseRuntime = try request.baselineRuntimeMemoryEvidenceURL.map {
            try RuntimeMemoryEvidenceStore.load(
                from: $0,
                expectedSourceSnapshotSHA256: baseWorkspace.sourceSnapshotSHA256
            )
        }
        let candidateRuntime = try request.candidateRuntimeMemoryEvidenceURL.map {
            try RuntimeMemoryEvidenceStore.load(
                from: $0,
                expectedSourceSnapshotSHA256: candidateWorkspace.sourceSnapshotSHA256
            )
        }
        let candidateProjectEvidence = try request.candidateProjectEvidenceURL.map {
            try ProjectEvidenceStore.load(
                from: $0,
                projectRoot: candidateRoot,
                sourceFiles: candidateWorkspace.sourceFiles,
                projectEvidenceRuleIds: ["strict-memory-safety-disabled"]
            )
        }

        let baseOverlay = (baseCompiler?.workspaceOverlay ?? .empty)
            .merging(baseRuntime?.workspaceOverlay ?? .empty)
        let candidateOverlay = (candidateCompiler?.workspaceOverlay ?? .empty)
            .merging(candidateRuntime?.workspaceOverlay ?? .empty)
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
        let compilerComparison = zip(baseCompiler, candidateCompiler).map {
            CompilerOwnershipEvidenceComparator.compare(
                baseline: $0.manifest,
                candidate: $1.manifest
            )
        }
        let runtimeComparison = zip(baseRuntime, candidateRuntime).map {
            RuntimeMemoryEvidenceComparator.compare(
                baseline: $0.manifest,
                candidate: $1.manifest
            )
        }

        var findings = expiredUnsafeBoundaryFindings(
            policy: loadedPolicy.policy,
            evaluationDate: request.evaluationDate
        )
        findings += strictMemorySafetyFindings(
            policy: loadedPolicy.policy,
            projectEvidence: candidateProjectEvidence,
            compilerEvidence: candidateCompiler
        )
        findings += repositoryContractFindings(
            policy: loadedPolicy.policy,
            snapshot: candidateOwnership
        )
        findings += hotPathFindings(
            policy: loadedPolicy.policy,
            changedPaths: Set(changes.paths),
            baseWorkspace: baseWorkspace,
            candidateWorkspace: candidateWorkspace,
            baseCompiler: baseCompiler,
            candidateCompiler: candidateCompiler,
            baseRuntime: baseRuntime,
            candidateRuntime: candidateRuntime
        )
        let baseCycles = staticCycleCount(baseOwnership)
        let candidateCycles = staticCycleCount(candidateOwnership)
        if candidateCycles > baseCycles {
            findings.append(MemoryReviewFinding(
                id: "static-retention-cycle-candidate-growth",
                outcome: .advisory,
                gateable: false,
                detail: "Closed static retaining paths increased by \(candidateCycles - baseCycles); runtime roots and release paths remain unproven."
            ))
        }
        if let candidateRuntime, candidateRuntime.manifest.outcome.processTerminated {
            findings.append(MemoryReviewFinding(
                id: "runtime-process-termination-observed",
                outcome: .advisory,
                gateable: false,
                detail: "The candidate runtime scenario observed process termination; no repository policy in this review declares that outcome as a gate.",
                evidenceSHA256: [candidateRuntime.manifestSHA256]
            ))
        }

        let compilerDeltas = compilerComparison?.outcome == .comparable
            ? compilerComparison?.deltas ?? [] : []
        let runtimeDeltas = runtimeComparison?.outcome == .comparable
            ? runtimeComparison?.metricDeltas ?? [] : []
        let unsafeDelta = compilerDeltas.first {
            $0.factKind == .unsafeMemoryOperation
        }?.delta
        if let unsafeDelta, unsafeDelta > 0 {
            findings.append(MemoryReviewFinding(
                id: "unsafe-api-surface-growth",
                outcome: .advisory,
                gateable: false,
                detail: "Matched compiler evidence contains \(unsafeDelta) additional unsafe operation site(s); policy-boundary findings are reported separately.",
                evidenceSHA256: [baseCompiler?.manifestSHA256, candidateCompiler?.manifestSHA256]
                    .compactMap { $0 }
            ))
        }
        let dimensions = MemoryReviewDimensions(
            ownershipEdgesAdded: ownershipDeltas.filter { $0.kind == .added }.count,
            ownershipEdgesRemoved: ownershipDeltas.filter { $0.kind == .removed }.count,
            staticCycleCandidateDelta: candidateCycles - baseCycles,
            compilerFactDeltas: compilerDeltas,
            runtimeMetricDeltas: runtimeDeltas,
            unsafeCompilerSiteDelta: unsafeDelta
        )
        var limitations = [
            "Memory and latency are independent dimensions; this report does not synthesize an aggregate score.",
            "Static retaining paths do not prove runtime leaks.",
        ]
        if baseCompiler == nil || candidateCompiler == nil {
            limitations.append("A matched compiler-ownership evidence pair was not supplied.")
        }
        if baseRuntime == nil || candidateRuntime == nil {
            limitations.append("A matched runtime-memory evidence pair was not supplied.")
        }
        return MemoryReviewReport(
            base: baseLabel,
            baseSourceSnapshotSHA256: baseWorkspace.sourceSnapshotSHA256,
            candidateSourceSnapshotSHA256: candidateWorkspace.sourceSnapshotSHA256,
            memoryPolicySHA256: loadedPolicy.sourceSHA256,
            evaluationDate: request.evaluationDate,
            changedPaths: changes.paths,
            changedSymbols: changes.symbols,
            ownershipDeltas: ownershipDeltas,
            compilerComparison: compilerComparison,
            runtimeComparison: runtimeComparison,
            dimensions: dimensions,
            findings: findings,
            limitations: limitations
        )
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

    private func expiredUnsafeBoundaryFindings(
        policy: MemoryPolicy,
        evaluationDate: String
    ) -> [MemoryReviewFinding] {
        policy.strictMemorySafety?.permittedUnsafeBoundaries.compactMap { boundary in
            guard boundary.reviewAfter < evaluationDate else { return nil }
            return MemoryReviewFinding(
                id: "unsafe-exception-expired",
                policyID: boundary.id,
                outcome: .failed,
                gateable: true,
                detail: "Unsafe boundary '\(boundary.symbol)' expired on \(boundary.reviewAfter)."
            )
        } ?? []
    }

    private func strictMemorySafetyFindings(
        policy: MemoryPolicy,
        projectEvidence: ProjectEvidenceStore?,
        compilerEvidence: CompilerOwnershipEvidenceStore?
    ) -> [MemoryReviewFinding] {
        guard let strict = policy.strictMemorySafety else { return [] }
        var findings: [MemoryReviewFinding] = []

        if !strict.requiredTargets.isEmpty {
            guard let projectEvidence else {
                findings.append(MemoryReviewFinding(
                    id: "memory-evidence-missing",
                    policyID: "strict-memory-safety",
                    outcome: .failed,
                    gateable: true,
                    detail: "Strict memory safety target policy requires validated project evidence."
                ))
                return findings
            }
            for targetName in strict.requiredTargets {
                guard let target = projectEvidence.target(named: targetName),
                      target.extractionComplete else {
                    findings.append(MemoryReviewFinding(
                        id: "memory-review-scope-incomplete",
                        policyID: targetName,
                        outcome: .failed,
                        gateable: true,
                        detail: "Project evidence does not completely and unambiguously cover required target '\(targetName)'.",
                        evidenceSHA256: [projectEvidence.manifestSHA256]
                    ))
                    continue
                }
                guard Self.strictMemorySafetyEnabled(in: target.facts.buildSettings) else {
                    findings.append(MemoryReviewFinding(
                        id: "strict-memory-safety-disabled",
                        policyID: targetName,
                        outcome: .failed,
                        gateable: true,
                        detail: "Required target '\(targetName)' is not recorded with strict memory safety enabled.",
                        evidenceSHA256: [projectEvidence.manifestSHA256]
                    ))
                    continue
                }
            }
        }

        if !strict.permittedUnsafeBoundaries.isEmpty {
            guard let compilerEvidence else {
                findings.append(MemoryReviewFinding(
                    id: "memory-evidence-missing",
                    policyID: "unsafe-boundaries",
                    outcome: .failed,
                    gateable: true,
                    detail: "Unsafe-boundary policy requires validated compiler-ownership evidence."
                ))
                return findings
            }
            for fact in compilerEvidence.manifest.facts where fact.factKind == .unsafeMemoryOperation {
                let identities = [fact.functionIdentity, fact.declarationUSR].compactMap { $0 }
                let accepted = strict.permittedUnsafeBoundaries.contains { boundary in
                    identities.contains { identity in
                        identity == boundary.symbol ||
                            identity.hasSuffix("." + boundary.symbol) ||
                            boundary.symbol.hasSuffix("." + identity)
                    }
                }
                guard !accepted else { continue }
                findings.append(MemoryReviewFinding(
                    id: "unsafe-boundary-undocumented",
                    policyID: fact.functionIdentity,
                    outcome: .failed,
                    gateable: true,
                    detail: "Compiler-observed unsafe site '\(fact.functionIdentity)' is outside every permitted unsafe boundary.",
                    evidenceSHA256: [compilerEvidence.manifestSHA256]
                ))
            }
        }
        return findings
    }

    private static func strictMemorySafetyEnabled(in settings: [String: String]) -> Bool {
        if let value = settings["SWIFT_STRICT_MEMORY_SAFETY"]?.lowercased(),
           ["yes", "true", "enabled", "complete"].contains(value) {
            return true
        }
        return settings["OTHER_SWIFT_FLAGS"]?
            .split(whereSeparator: \.isWhitespace)
            .contains("-strict-memory-safety") == true
    }

    private func repositoryContractFindings(
        policy: MemoryPolicy,
        snapshot: OwnershipMemorySnapshot
    ) -> [MemoryReviewFinding] {
        var findings: [MemoryReviewFinding] = []

        for lifecycle in policy.lifecycles {
            let owners = snapshot.nodes.filter {
                [.nominalType, .actor, .uniqueResource].contains($0.kind) &&
                    Self.symbol($0.qualifiedName, matches: lifecycle.owner)
            }
            guard owners.count == 1, let owner = owners.first else {
                findings.append(MemoryReviewFinding(
                    id: "ownership-policy-drift",
                    policyID: lifecycle.id,
                    outcome: .failed,
                    gateable: true,
                    detail: "Lifecycle owner '\(lifecycle.owner)' is missing or ambiguous in the candidate ownership snapshot."
                ))
                continue
            }
            let members = snapshot.nodes.filter {
                Self.symbol($0.qualifiedName, matches: "\(owner.qualifiedName).\(lifecycle.member)")
            }
            guard members.count == 1, let member = members.first else {
                findings.append(MemoryReviewFinding(
                    id: "ownership-policy-drift",
                    policyID: lifecycle.id,
                    outcome: .failed,
                    gateable: true,
                    detail: "Lifecycle member '\(lifecycle.owner).\(lifecycle.member)' is missing or ambiguous."
                ))
                continue
            }
            if lifecycle.kind == "stored-task", member.kind != .task {
                findings.append(MemoryReviewFinding(
                    id: "ownership-policy-drift",
                    policyID: lifecycle.id,
                    outcome: .failed,
                    gateable: true,
                    detail: "Declared stored-task member '\(member.qualifiedName)' is not classified as a stored task."
                ))
                continue
            }
            let outgoing = snapshot.outgoingEdges(from: member.id)
            let cancellation = Set(outgoing.filter { $0.kind == .taskCancelledBy }.compactMap {
                snapshot.node(id: $0.destination)?.name
            })
            let clearing = Set(outgoing.filter { $0.kind == .taskClearedBy }.compactMap {
                snapshot.node(id: $0.destination)?.name
            })
            let missingCancellation = Set(lifecycle.cancellation).subtracting(cancellation).sorted()
            let missingClearing = Set(lifecycle.clearing).subtracting(clearing).sorted()
            if !missingCancellation.isEmpty || !missingClearing.isEmpty {
                findings.append(MemoryReviewFinding(
                    id: "ownership-policy-drift",
                    policyID: lifecycle.id,
                    outcome: .failed,
                    gateable: true,
                    detail: "Source-visible lifecycle operations are incomplete; missing cancellation [\(missingCancellation.joined(separator: ", "))], clearing [\(missingClearing.joined(separator: ", "))]."
                ))
            }
            for consumer in [lifecycle.resultConsumer, lifecycle.errorConsumer].compactMap({ $0 }) {
                let exists = snapshot.nodes.contains {
                    $0.kind == .declaration &&
                        Self.symbol($0.qualifiedName, matches: "\(owner.qualifiedName).\(consumer)")
                }
                if !exists {
                    findings.append(MemoryReviewFinding(
                        id: "ownership-policy-drift",
                        policyID: lifecycle.id,
                        outcome: .failed,
                        gateable: true,
                        detail: "Declared task result/error consumer '\(consumer)' is absent from '\(owner.qualifiedName)'."
                    ))
                }
            }
        }

        for resource in policy.uniqueResources {
            let candidates = snapshot.nodes.filter {
                [.nominalType, .uniqueResource].contains($0.kind) &&
                    Self.symbol($0.qualifiedName, matches: resource.type)
            }
            guard candidates.count == 1, let candidate = candidates.first else {
                findings.append(MemoryReviewFinding(
                    id: "ownership-policy-drift",
                    policyID: resource.type,
                    outcome: .failed,
                    gateable: true,
                    detail: "Declared unique resource '\(resource.type)' is missing or ambiguous."
                ))
                continue
            }
            if candidate.kind != .uniqueResource {
                findings.append(MemoryReviewFinding(
                    id: "copyable-unique-resource",
                    policyID: resource.type,
                    outcome: .failed,
                    gateable: true,
                    detail: "Repository policy declares '\(resource.type)' unique, but its source declaration is not noncopyable."
                ))
            }
            let requiredOperations = resource.terminalOperations + [resource.destructionFallback].compactMap { $0 }
            let missing = requiredOperations.filter { operation in
                !snapshot.nodes.contains {
                    $0.kind == .declaration &&
                        Self.symbol($0.qualifiedName, matches: "\(candidate.qualifiedName).\(operation)")
                }
            }
            if !missing.isEmpty {
                findings.append(MemoryReviewFinding(
                    id: "resource-terminal-path-missing",
                    policyID: resource.type,
                    outcome: .failed,
                    gateable: true,
                    detail: "Declared unique-resource operations are absent: \(missing.sorted().joined(separator: ", ")). Path completeness beyond declaration presence remains a separate semantic check."
                ))
            }
        }

        for cache in policy.caches {
            let matches = snapshot.nodes.filter {
                $0.kind == .cache && Self.symbol($0.qualifiedName, matches: cache.symbol)
            }
            if matches.count != 1 {
                findings.append(MemoryReviewFinding(
                    id: "ownership-policy-drift",
                    policyID: cache.symbol,
                    outcome: .failed,
                    gateable: true,
                    detail: "Declared cache '\(cache.symbol)' is missing or ambiguous in the source snapshot."
                ))
            }
        }
        for cache in snapshot.nodes where cache.kind == .cache {
            let declared = policy.caches.contains {
                Self.symbol(cache.qualifiedName, matches: $0.symbol)
            }
            if !declared {
                findings.append(MemoryReviewFinding(
                    id: "unbounded-cache-policy",
                    policyID: cache.qualifiedName,
                    outcome: .advisory,
                    gateable: false,
                    detail: "Cache-like storage '\(cache.qualifiedName)' has no repository-declared count/cost/eviction contract; external policy may exist."
                ))
            }
        }
        return findings
    }

    private static func symbol(_ lhs: String, matches rhs: String) -> Bool {
        lhs == rhs || lhs.hasSuffix("." + rhs) || rhs.hasSuffix("." + lhs)
    }

    private func hotPathFindings(
        policy: MemoryPolicy,
        changedPaths: Set<String>,
        baseWorkspace: WorkspaceSnapshot,
        candidateWorkspace: WorkspaceSnapshot,
        baseCompiler: CompilerOwnershipEvidenceStore?,
        candidateCompiler: CompilerOwnershipEvidenceStore?,
        baseRuntime: RuntimeMemoryEvidenceStore?,
        candidateRuntime: RuntimeMemoryEvidenceStore?
    ) -> [MemoryReviewFinding] {
        var findings: [MemoryReviewFinding] = []
        for hotPath in policy.hotPaths {
            let declarations = hotPath.symbols.flatMap { symbol in
                baseWorkspace.index.declarations(matching: symbol) +
                    candidateWorkspace.index.declarations(matching: symbol)
            }
            let changed = declarations.contains { changedPaths.contains($0.path) }
            guard changed else { continue }

            if hotPath.requireCompilerOwnershipEvidenceOnChange || hotPath.compilerBudgets != nil {
                guard let baseCompiler, let candidateCompiler else {
                    findings.append(MemoryReviewFinding(
                        id: "memory-evidence-missing",
                        policyID: hotPath.id,
                        outcome: .failed,
                        gateable: true,
                        detail: "Protected hot path changed without a baseline/candidate compiler-ownership evidence pair."
                    ))
                    continue
                }
                let identities = matchedFunctionIdentities(
                    symbols: hotPath.symbols,
                    baseline: baseCompiler.manifest,
                    candidate: candidateCompiler.manifest
                )
                guard !identities.isEmpty else {
                    findings.append(MemoryReviewFinding(
                        id: "memory-review-scope-incomplete",
                        policyID: hotPath.id,
                        outcome: .failed,
                        gateable: true,
                        detail: "Compiler-ownership evidence does not map every protected symbol to a common function scope.",
                        evidenceSHA256: [baseCompiler.manifestSHA256, candidateCompiler.manifestSHA256]
                    ))
                    continue
                }
                let comparison = CompilerOwnershipEvidenceComparator.compare(
                    baseline: baseCompiler.manifest,
                    candidate: candidateCompiler.manifest,
                    functionIdentities: identities
                )
                guard comparison.outcome == .comparable else {
                    findings.append(MemoryReviewFinding(
                        id: "compiler-ownership-evidence-incomparable",
                        policyID: hotPath.id,
                        outcome: .failed,
                        gateable: true,
                        detail: comparison.reason ?? "Compiler-ownership evidence is incomparable.",
                        evidenceSHA256: [baseCompiler.manifestSHA256, candidateCompiler.manifestSHA256]
                    ))
                    continue
                }
                if let budget = hotPath.compilerBudgets {
                    findings += compilerBudgetFindings(
                        hotPathID: hotPath.id,
                        budget: budget,
                        comparison: comparison,
                        evidence: [baseCompiler.manifestSHA256, candidateCompiler.manifestSHA256]
                    )
                }
            }

            for scenarioID in hotPath.runtimeScenarios {
                guard let candidateRuntime, candidateRuntime.manifest.scenario.id == scenarioID else {
                    findings.append(MemoryReviewFinding(
                        id: "memory-evidence-missing",
                        policyID: hotPath.id,
                        outcome: .failed,
                        gateable: true,
                        detail: "Protected hot path requires fresh runtime scenario '\(scenarioID)'."
                    ))
                    continue
                }
                let budgets = policy.runtimeBudgets.filter { $0.scenario == scenarioID }
                if budgets.isEmpty {
                    findings.append(MemoryReviewFinding(
                        id: "runtime-memory-observation",
                        policyID: hotPath.id,
                        outcome: .advisory,
                        gateable: false,
                        detail: "Runtime scenario '\(scenarioID)' was supplied without a declared budget.",
                        evidenceSHA256: [candidateRuntime.manifestSHA256]
                    ))
                }
                for budget in budgets {
                    findings += runtimeBudgetFindings(
                        hotPathID: hotPath.id,
                        budget: budget,
                        baseline: baseRuntime,
                        candidate: candidateRuntime
                    )
                }
            }
        }
        return findings
    }

    private func matchedFunctionIdentities(
        symbols: [String],
        baseline: CompilerOwnershipEvidenceManifest,
        candidate: CompilerOwnershipEvidenceManifest
    ) -> Set<String> {
        func matches(_ identity: String) -> Bool {
            symbols.contains { identity == $0 || identity.hasSuffix("." + $0) || $0.hasSuffix("." + identity) }
        }
        let old = Set(baseline.coverage.flatMap(\.functions).map(\.identity).filter(matches))
        let new = Set(candidate.coverage.flatMap(\.functions).map(\.identity).filter(matches))
        return old.intersection(new)
    }

    private func compilerBudgetFindings(
        hotPathID: String,
        budget: CompilerOwnershipBudget,
        comparison: CompilerOwnershipComparison,
        evidence: [String]
    ) -> [MemoryReviewFinding] {
        let limits: [(CompilerOwnershipFactKind, Int?)] = [
            (.copyOperation, budget.maximumCopySiteDelta),
            (.destroyOperation, budget.maximumDestroySiteDelta),
            (.retainOperation, budget.maximumRetainSiteDelta),
            (.releaseOperation, budget.maximumReleaseSiteDelta),
            (.heapObjectAllocationSite, budget.maximumHeapAllocationSiteDelta),
            (.boxAllocationSite, budget.maximumBoxAllocationSiteDelta),
            (.closureContextAllocationSite, budget.maximumClosureContextSiteDelta),
        ]
        return limits.compactMap { kind, limit in
            guard let limit,
                  let delta = comparison.deltas.first(where: { $0.factKind == kind }),
                  delta.delta > limit else { return nil }
            return MemoryReviewFinding(
                id: "compiler-ownership-budget-regression",
                policyID: hotPathID,
                outcome: .failed,
                gateable: true,
                detail: "\(kind.rawValue) delta \(delta.delta) exceeds declared maximum \(limit).",
                evidenceSHA256: evidence
            )
        }
    }

    private func runtimeBudgetFindings(
        hotPathID: String,
        budget: RuntimeMemoryBudget,
        baseline: RuntimeMemoryEvidenceStore?,
        candidate: RuntimeMemoryEvidenceStore
    ) -> [MemoryReviewFinding] {
        guard let candidateMetric = candidate.metric(id: budget.metric) else {
            return [MemoryReviewFinding(
                id: "memory-review-scope-incomplete",
                policyID: hotPathID,
                outcome: .failed,
                gateable: true,
                detail: "Runtime scenario lacks metric '\(budget.metric)'.",
                evidenceSHA256: [candidate.manifestSHA256]
            )]
        }
        guard candidateMetric.samples.count >= budget.minimumSamples else {
            return [MemoryReviewFinding(
                id: "runtime-memory-insufficient-samples",
                policyID: hotPathID,
                outcome: .failed,
                gateable: true,
                detail: "Metric '\(budget.metric)' has \(candidateMetric.samples.count) samples; policy requires \(budget.minimumSamples).",
                evidenceSHA256: [candidate.manifestSHA256]
            )]
        }
        let candidateValue = RuntimeMemoryEvidenceStore.summary(
            candidateMetric.samples,
            statistic: budget.statistic
        )
        var results: [MemoryReviewFinding] = []
        if let maximum = budget.maximumAbsoluteValue, candidateValue > maximum {
            results.append(MemoryReviewFinding(
                id: "memory-scenario-budget-regression",
                policyID: hotPathID,
                outcome: .failed,
                gateable: true,
                detail: "Candidate \(budget.statistic.rawValue) \(candidateValue) exceeds absolute budget \(maximum) for '\(budget.metric)'.",
                evidenceSHA256: [candidate.manifestSHA256]
            ))
        }
        if let maximumVariance = budget.maximumVariance {
            let mean = candidateMetric.samples.reduce(0, +) / Double(candidateMetric.samples.count)
            let variance = candidateMetric.samples.reduce(0) { $0 + pow($1 - mean, 2) } /
                Double(candidateMetric.samples.count)
            if variance > maximumVariance {
                results.append(MemoryReviewFinding(
                    id: "runtime-memory-variance-exceeded",
                    policyID: hotPathID,
                    outcome: .failed,
                    gateable: true,
                    detail: "Candidate variance \(variance) exceeds declared maximum \(maximumVariance).",
                    evidenceSHA256: [candidate.manifestSHA256]
                ))
            }
        }
        if budget.maximumAbsoluteRegression != nil || budget.maximumRelativeRegression != nil {
            guard let baseline,
                  let baselineMetric = baseline.metric(id: budget.metric),
                  baselineMetric.samples.count >= budget.minimumSamples else {
                results.append(MemoryReviewFinding(
                    id: "memory-evidence-missing",
                    policyID: hotPathID,
                    outcome: .failed,
                    gateable: true,
                    detail: "Regression budget requires a baseline metric with sufficient samples."
                ))
                return results
            }
            let matched = RuntimeMemoryEvidenceComparator.compare(
                baseline: baseline.manifest,
                candidate: candidate.manifest
            )
            guard matched.outcome == .comparable else {
                results.append(MemoryReviewFinding(
                    id: "runtime-memory-evidence-incomparable",
                    policyID: hotPathID,
                    outcome: .failed,
                    gateable: true,
                    detail: matched.reason ?? "Runtime evidence is incomparable.",
                    evidenceSHA256: [baseline.manifestSHA256, candidate.manifestSHA256]
                ))
                return results
            }
            let baselineValue = RuntimeMemoryEvidenceStore.summary(
                baselineMetric.samples,
                statistic: budget.statistic
            )
            let absolute = candidateValue - baselineValue
            if let maximum = budget.maximumAbsoluteRegression, absolute > maximum {
                results.append(MemoryReviewFinding(
                    id: "memory-scenario-budget-regression",
                    policyID: hotPathID,
                    outcome: .failed,
                    gateable: true,
                    detail: "Absolute regression \(absolute) exceeds declared maximum \(maximum).",
                    evidenceSHA256: [baseline.manifestSHA256, candidate.manifestSHA256]
                ))
            }
            if let maximum = budget.maximumRelativeRegression {
                guard baselineValue != 0 else {
                    results.append(MemoryReviewFinding(
                        id: "runtime-memory-relative-baseline-zero",
                        policyID: hotPathID,
                        outcome: .failed,
                        gateable: true,
                        detail: "Relative regression cannot be assessed from a zero baseline."
                    ))
                    return results
                }
                let relative = absolute / baselineValue
                if relative > maximum {
                    results.append(MemoryReviewFinding(
                        id: "memory-scenario-budget-regression",
                        policyID: hotPathID,
                        outcome: .failed,
                        gateable: true,
                        detail: "Relative regression \(relative) exceeds declared maximum \(maximum).",
                        evidenceSHA256: [baseline.manifestSHA256, candidate.manifestSHA256]
                    ))
                }
            }
        }
        return results
    }

    private static func isValidDate(_ value: String) -> Bool {
        guard value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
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
