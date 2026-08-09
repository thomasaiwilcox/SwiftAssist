import Foundation

struct ChangeReviewPipeline: Sendable {
    func repositoryContentSHA256(at projectRoot: URL) throws -> String {
        try contentSnapshot(at: projectRoot.resolvingSymlinksInPath().standardizedFileURL).sha256
    }

    func review(_ request: ChangeReviewRequest) async throws -> ChangeReviewReport {
        let prepared = try prepareReview(request)
        defer { prepared.shadow?.cleanup() }
        let inventory = try await buildInventory(request: request, prepared: prepared)
        let evidence = try await collectEvidence(request: request, prepared: prepared, inventory: inventory)
        return makeReport(request: request, prepared: prepared, inventory: inventory, evidence: evidence)
    }

    struct SavedLineagePlan {
        let plan: TransformationPlan
        let path: String
        let sha256: String
        let managedPaths: [String]
    }

    struct PreparedReview {
        let candidateRoot: URL
        let configuration: Configuration
        let policy: ReviewPolicy?
        let baseRoot: URL
        let baseLabel: String
        let shadow: VerificationWorkspace?
    }

    struct ReviewInventory {
        let baseContent: ContentSnapshot
        let candidateContent: ContentSnapshot
        let baseWorkspace: WorkspaceSnapshot
        let candidateWorkspace: WorkspaceSnapshot
        let lineage: ValidatedLineage
        let representations: RepresentationRegistry?
        let files: [ReviewFileDelta]
        let declarations: [ReviewDeclarationDelta]
        let conformances: [ReviewConformanceDelta]
        let dependencies: [ReviewDependencyDelta]
    }

    struct ReviewEvidence {
        let analysis: AnalyzerResult
        let findings: [ReviewFindingLead]
        let duplicationPackets: [DuplicationDecisionPacket]
        let fragmentationPackets: [RecompositionDecisionPacket]
        let metrics: ReviewMetrics
        let policyResults: [ReviewPolicyResult]
        let requirements: [ReviewRequirementResult]
        let advisory: [String]
        let patternComparisons: [ReviewPatternComparison]
        let conceptualOverlap: [ReviewConceptualOverlapCandidate]
        let evidenceRecords: [ReviewEvidenceRecord]
        let health: RepositoryHealthReport
        let limitations: [String]
    }

    struct RepositoryHealthInput {
        let workspace: WorkspaceSnapshot
        let configuration: Configuration
        let policy: ReviewPolicy?
        let analysis: AnalyzerResult
        let featureFileCount: Int?
        let managedBytes: Int
        let benchmarkRuns: [ReviewBenchmarkReference]
        let executionDurations: [String: Int]
        let conceptualOverlapCount: Int
    }

    struct RepositoryHealthIdentity {
        let scopeSHA256: String
        let policySHA256: String
        let configurationSHA256: String
        let registrySHA256: String
    }

    struct RepositoryHealthCounts {
        let productionLines: Int
        let publicSymbols: Int
        let protocols: Int
        let singleConformerProtocols: Int
        let dependencyEdges: Int
        let dependencyCycles: Int
        let topologyIsAuthoritative: Bool
        let duplicationPackets: [DuplicationDecisionPacket]
        let fragmentationPackets: Int
    }

    struct ContentSnapshot {
        let entries: [ReviewContentEntry]
        let sha256: String
    }

    struct ValidatedLineage {
        let artifacts: [ReviewLineageArtifact]
        let managedPaths: [String]
        let managedBytes: Int
        let commandDurationsMilliseconds: [String: Int]
    }

    static let excludedComponents: Set<String> = [
        ".git", ".build", ".build-fresh", ".audit-build", ".swiftpm",
        "DerivedData", "Carthage", "Pods", "node_modules",
    ]

    func prepareReview(_ request: ChangeReviewRequest) throws -> PreparedReview {
        guard isValidReviewDate(request.evaluationDate) else {
            throw ReviewError.invalidRequest("evaluationDate must be a valid YYYY-MM-DD date")
        }
        guard (request.baseRevision == nil) != (request.beforeDirectory == nil) else {
            throw ReviewError.invalidRequest("select exactly one of baseRevision or beforeDirectory")
        }
        if let policy = request.policy {
            try ReviewDocumentLoader.validate(policy)
        }
        if let specification = request.specification {
            try ReviewDocumentLoader.validate(specification)
        }

        let candidateRoot = request.projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let configuration = try Configuration.discoverAndLoad(in: candidateRoot)
        let policy = try request.policy ?? ReviewDocumentLoader.discoverPolicy(in: candidateRoot)
        if let beforeDirectory = request.beforeDirectory {
            let baseRoot = beforeDirectory.resolvingSymlinksInPath().standardizedFileURL
            return PreparedReview(
                candidateRoot: candidateRoot, configuration: configuration, policy: policy,
                baseRoot: baseRoot, baseLabel: baseRoot.path, shadow: nil
            )
        }
        guard let revision = request.baseRevision else {
            throw ReviewError.invalidRequest("a baseline is required")
        }
        do {
            let shadow = try VerificationWorkspace.create(
                projectRoot: candidateRoot,
                revision: revision,
                overlayCurrentContent: false
            )
            return PreparedReview(
                candidateRoot: candidateRoot, configuration: configuration, policy: policy,
                baseRoot: shadow.root, baseLabel: shadow.revisionIdentity ?? revision, shadow: shadow
            )
        } catch {
            throw ReviewError.baselineUnavailable(error.localizedDescription)
        }
    }

    func buildInventory(
        request: ChangeReviewRequest,
        prepared: PreparedReview
    ) async throws -> ReviewInventory {
        let baseContent = try contentSnapshot(at: prepared.baseRoot)
        let candidateContent = try contentSnapshot(at: prepared.candidateRoot)
        let loader = WorkspaceLoader()
        let baseRoot = prepared.baseRoot
        let candidateRoot = prepared.candidateRoot
        let configuration = prepared.configuration
        async let baseValue = loader.load(
            projectRoot: baseRoot,
            configuration: configuration
        )
        async let candidateValue = loader.load(
            projectRoot: candidateRoot,
            configuration: configuration
        )
        let (baseWorkspace, candidateWorkspace) = try await (baseValue, candidateValue)
        try validateBenchmarks(request.benchmarkRuns, candidate: candidateWorkspace)

        let lineage = try validatedLineage(in: candidateWorkspace)
        let generatedRoots = try configuredGeneratedRoots(in: prepared.candidateRoot)
        let files = classify(
            fileDeltas(base: baseContent.entries, candidate: candidateContent.entries),
            base: baseWorkspace,
            candidate: candidateWorkspace,
            managedPaths: Set(lineage.managedPaths),
            configuredGeneratedRoots: generatedRoots
        )
        return ReviewInventory(
            baseContent: baseContent,
            candidateContent: candidateContent,
            baseWorkspace: baseWorkspace,
            candidateWorkspace: candidateWorkspace,
            lineage: lineage,
            representations: try RepresentationRegistry.discover(in: prepared.candidateRoot),
            files: files,
            declarations: declarationDeltas(base: baseWorkspace, candidate: candidateWorkspace),
            conformances: conformanceDeltas(base: baseWorkspace, candidate: candidateWorkspace),
            dependencies: dependencyDeltas(base: baseWorkspace, candidate: candidateWorkspace)
        )
    }

    func validateBenchmarks(
        _ references: [ReviewBenchmarkReference],
        candidate: WorkspaceSnapshot
    ) throws {
        for reference in references {
            try reference.run.validate()
            guard SHA256Digest.isCanonicalHexDigest(reference.sha256) else {
                throw ReviewError.invalidRequest("benchmark '\(reference.path)' has an invalid artifact hash")
            }
            guard reference.run.sourceSnapshotSHA256 == candidate.sourceSnapshotSHA256 else {
                throw ReviewError.invalidRequest("benchmark '\(reference.path)' is stale for the candidate source snapshot")
            }
        }
    }

    func collectEvidence(
        request: ChangeReviewRequest,
        prepared: PreparedReview,
        inventory: ReviewInventory
    ) async throws -> ReviewEvidence {
        let analysis = try await Analyzer(
            configuration: prepared.configuration,
            projectRoot: prepared.candidateRoot
        ).analyzeDetailed(snapshot: inventory.candidateWorkspace)
        let findings = changedFindings(
            violations: analysis.violations,
            files: inventory.files,
            candidateRoot: prepared.candidateRoot
        )
        let metrics = metrics(
            files: inventory.files,
            declarations: inventory.declarations,
            dependencies: inventory.dependencies,
            base: inventory.baseWorkspace,
            candidate: inventory.candidateWorkspace
        )
        let policyResults = evaluate(
            policy: prepared.policy,
            metrics: metrics,
            workspace: inventory.candidateWorkspace,
            evaluationDate: request.evaluationDate
        )
        let requirements = evaluate(
            specification: request.specification,
            metrics: metrics,
            declarations: inventory.declarations,
            workspace: inventory.candidateWorkspace,
            changedPaths: allChangedPaths(inventory.files)
        )
        let comparisons = patternComparisons(
            declarationDeltas: inventory.declarations,
            workspace: inventory.candidateWorkspace,
            policy: prepared.policy,
            evaluationDate: request.evaluationDate
        )
        let overlap = conceptualOverlapCandidates(
            declarationDeltas: inventory.declarations,
            workspace: inventory.candidateWorkspace,
            representations: inventory.representations,
            policy: prepared.policy
        )
        return ReviewEvidence(
            analysis: analysis,
            findings: findings,
            duplicationPackets: uniqueDuplicationPackets(analysis.violations),
            fragmentationPackets: uniqueFragmentationPackets(analysis.violations),
            metrics: metrics,
            policyResults: policyResults,
            requirements: requirements,
            advisory: advisoryLeads(
                declarationDeltas: inventory.declarations,
                metrics: metrics,
                workspace: inventory.candidateWorkspace
            ),
            patternComparisons: comparisons,
            conceptualOverlap: overlap,
            evidenceRecords: reviewEvidenceRecords(
                files: inventory.files,
                findings: findings,
                policyResults: policyResults,
                requirements: requirements,
                lineage: inventory.lineage.artifacts,
                benchmarks: request.benchmarkRuns
            ),
            health: healthReport(RepositoryHealthInput(
                workspace: inventory.candidateWorkspace,
                configuration: prepared.configuration,
                policy: prepared.policy,
                analysis: analysis,
                featureFileCount: request.specification == nil
                    ? nil
                    : inventory.files.filter { $0.kind != .removed }.count,
                managedBytes: inventory.lineage.managedBytes,
                benchmarkRuns: request.benchmarkRuns,
                executionDurations: inventory.lineage.commandDurationsMilliseconds,
                conceptualOverlapCount: overlap.count
            )),
            limitations: reviewLimitations(
                analysis: analysis,
                workspace: inventory.candidateWorkspace,
                candidateRoot: prepared.candidateRoot
            )
        )
    }

    func changedFindings(
        violations: [Violation],
        files: [ReviewFileDelta],
        candidateRoot: URL
    ) -> [ReviewFindingLead] {
        let changedPaths = Set(files.compactMap { $0.kind == .removed ? nil : $0.path })
        return violations.compactMap { violation -> ReviewFindingLead? in
            let path = WorkspaceLoader.relativePath(violation.location.file, from: candidateRoot)
            guard changedPaths.contains(path) else { return nil }
            return ReviewFindingLead(
                stableID: violation.stableId,
                ruleID: violation.ruleId,
                path: path,
                line: violation.location.line,
                message: violation.message,
                evidence: violation.evidence,
                provenance: violation.provenance,
                gateable: violation.gateable
            )
        }.sorted { ($0.path, $0.line, $0.ruleID) < ($1.path, $1.line, $1.ruleID) }
    }

    func allChangedPaths(_ files: [ReviewFileDelta]) -> [String] {
        Array(Set(files.flatMap { [$0.path, $0.previousPath].compactMap { $0 } })).sorted()
    }

    func reviewLimitations(
        analysis: AnalyzerResult,
        workspace: WorkspaceSnapshot,
        candidateRoot: URL
    ) -> [String] {
        var limitations = [
            "Architectural similarity and disproportionate-change leads are syntax-derived and advisory.",
            "Product behaviour is unproven unless a feature requirement names independently executed evidence.",
            "Finding IDs are reported for correlation; unmatched findings are not labelled newly introduced.",
            "The review command is read-only and does not authorise transformations.",
        ]
        limitations += workspace.capabilities.filter { !$0.authoritative }.map {
            "Capability \($0.capability.rawValue) is \($0.availability.rawValue) and non-authoritative: \($0.detail)"
        }
        limitations += analysis.skippedRules.map {
            "Rule \($0.ruleId) abstained: \($0.reason)"
        }
        limitations += analysis.classificationWarnings
        if let reason = analysis.semanticStatus.degradationReason {
            limitations.append(
                "Semantic analysis degraded from \(analysis.semanticStatus.requestedMode.rawValue) to \(analysis.semanticStatus.effectiveMode.rawValue): \(reason)"
            )
        }
        if repositoryUsesGitLFS(candidateRoot) {
            limitations.append(
                "Git LFS objects are never fetched by review; repository-content identity binds the pointer or materialized bytes present in each local snapshot."
            )
        }
        return Array(Set(limitations)).sorted()
    }

    func makeReport(
        request: ChangeReviewRequest,
        prepared: PreparedReview,
        inventory: ReviewInventory,
        evidence: ReviewEvidence
    ) -> ChangeReviewReport {
        ChangeReviewReport(
            schemaVersion: ChangeReviewReport.currentSchemaVersion,
            format: "swiftassist-change-review",
            proposalReference: ReviewProposalReference(
                relevantSections: [
                    "§6.1 review change", "§7 Persisted artifacts and bindings",
                    "§10 Change inventory and proportionality", "§15 Evidence and gating model",
                ]
            ),
            toolVersion: SwiftAssistVersion.current,
            base: prepared.baseLabel,
            candidate: prepared.candidateRoot.path,
            evaluationDate: request.evaluationDate,
            baseSnapshotSHA256: inventory.baseContent.sha256,
            candidateSnapshotSHA256: inventory.candidateContent.sha256,
            baseSourceSnapshotSHA256: inventory.baseWorkspace.sourceSnapshotSHA256,
            candidateSourceSnapshotSHA256: inventory.candidateWorkspace.sourceSnapshotSHA256,
            baseTopologySHA256: inventory.baseWorkspace.topologySHA256,
            candidateTopologySHA256: inventory.candidateWorkspace.topologySHA256,
            analysisConfigurationSHA256: configurationIdentity(
                prepared.configuration,
                root: prepared.candidateRoot
            ),
            ruleRegistrySHA256: SHA256Digest.hexDigest(RuleEngine.defaultRegistry.fingerprint),
            reviewPolicySHA256: documentIdentity(prepared.policy),
            featureSpecificationSHA256: request.specification.map { documentIdentity($0) },
            benchmarkSHA256: request.benchmarkRuns.map(\.sha256).sorted(),
            excludedRoots: Self.excludedComponents.sorted() + [
                ".swiftassist/artifacts", ".swiftassist/runs",
                ".swiftassist/reviews", ".strictswift/artifacts",
                ".strictswift/runs", ".strictswift/reviews",
            ],
            files: inventory.files,
            declarations: inventory.declarations,
            conformances: inventory.conformances,
            dependencies: inventory.dependencies,
            metrics: evidence.metrics,
            policyResults: evidence.policyResults,
            requirements: evidence.requirements,
            findings: evidence.findings,
            capabilities: inventory.candidateWorkspace.capabilities.sorted {
                $0.capability.rawValue < $1.capability.rawValue
            },
            skippedRules: evidence.analysis.skippedRules,
            semanticStatus: ReviewSemanticStatus(
                requestedMode: evidence.analysis.semanticStatus.requestedMode,
                effectiveMode: evidence.analysis.semanticStatus.effectiveMode,
                configurationSource: evidence.analysis.semanticStatus.configurationSource,
                degradationReason: evidence.analysis.semanticStatus.degradationReason
            ),
            evidenceRecords: evidence.evidenceRecords,
            duplicationPackets: evidence.duplicationPackets,
            fragmentationPackets: evidence.fragmentationPackets,
            linkedArtifacts: inventory.lineage.artifacts,
            linkedBenchmarks: request.benchmarkRuns.sorted {
                ($0.run.taskID, $0.run.method.rawValue, $0.path) <
                    ($1.run.taskID, $1.run.method.rawValue, $1.path)
            },
            patternComparisons: evidence.patternComparisons,
            conceptualOverlap: evidence.conceptualOverlap,
            advisoryLeads: evidence.advisory,
            limitations: evidence.limitations,
            health: evidence.health,
            passed: evidence.policyResults.allSatisfy(\.passed) &&
                evidence.requirements.allSatisfy { $0.outcome != .violated } &&
                !evidence.findings.contains(where: \.gateable)
        )
    }

}
