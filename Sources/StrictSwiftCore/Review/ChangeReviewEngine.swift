import Foundation

public struct ChangeReviewRequest: Sendable {
    public let projectRoot: URL
    public let baseRevision: String?
    public let beforeDirectory: URL?
    public let policy: ReviewPolicy?
    public let specification: FeatureSpecification?
    public let benchmarkRuns: [ReviewBenchmarkReference]
    public let evaluationDate: String

    public init(
        projectRoot: URL,
        baseRevision: String? = "HEAD",
        beforeDirectory: URL? = nil,
        policy: ReviewPolicy? = nil,
        specification: FeatureSpecification? = nil,
        benchmarkRuns: [ReviewBenchmarkReference] = [],
        evaluationDate: String = ReviewEvaluationClock.todayUTC()
    ) {
        self.projectRoot = projectRoot
        self.baseRevision = baseRevision
        self.beforeDirectory = beforeDirectory
        self.policy = policy
        self.specification = specification
        self.benchmarkRuns = benchmarkRuns
        self.evaluationDate = evaluationDate
    }
}

public struct ChangeReviewEngine: Sendable {
    public init() {}

    public func repositoryContentSHA256(at projectRoot: URL) throws -> String {
        try contentSnapshot(at: projectRoot.resolvingSymlinksInPath().standardizedFileURL).sha256
    }

    public func review(_ request: ChangeReviewRequest) async throws -> ChangeReviewReport {
        guard isValidISODate(request.evaluationDate) else {
            throw ReviewError.invalidRequest("evaluationDate must be a valid YYYY-MM-DD date")
        }
        guard (request.baseRevision == nil) != (request.beforeDirectory == nil) else {
            throw ReviewError.invalidRequest("select exactly one of baseRevision or beforeDirectory")
        }
        let candidateRoot = request.projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let configuration = try Configuration.discoverAndLoad(in: candidateRoot)
        let policy: ReviewPolicy?
        if let explicit = request.policy {
            policy = explicit
        } else {
            policy = try ReviewDocumentLoader.discoverPolicy(in: candidateRoot)
        }

        let shadow: VerificationWorkspace?
        let baseRoot: URL
        let baseLabel: String
        if let beforeDirectory = request.beforeDirectory {
            shadow = nil
            baseRoot = beforeDirectory.resolvingSymlinksInPath().standardizedFileURL
            baseLabel = baseRoot.path
        } else if let revision = request.baseRevision {
            do {
                let materialized = try VerificationWorkspace.create(
                    projectRoot: candidateRoot,
                    revision: revision,
                    overlayCurrentContent: false
                )
                shadow = materialized
                baseRoot = materialized.root
                baseLabel = materialized.revisionIdentity ?? revision
            } catch {
                throw ReviewError.baselineUnavailable(error.localizedDescription)
            }
        } else {
            throw ReviewError.invalidRequest("a baseline is required")
        }
        defer { shadow?.cleanup() }

        let baseContent = try contentSnapshot(at: baseRoot)
        let candidateContent = try contentSnapshot(at: candidateRoot)
        let loader = WorkspaceLoader()
        async let baseWorkspaceValue = loader.load(projectRoot: baseRoot, configuration: configuration)
        async let candidateWorkspaceValue = loader.load(projectRoot: candidateRoot, configuration: configuration)
        let (baseWorkspace, candidateWorkspace) = try await (baseWorkspaceValue, candidateWorkspaceValue)
        for reference in request.benchmarkRuns {
            try reference.run.validate()
            guard SHA256Digest.isCanonicalHexDigest(reference.sha256) else {
                throw ReviewError.invalidRequest("benchmark '\(reference.path)' has an invalid artifact hash")
            }
            guard reference.run.sourceSnapshotSHA256 == candidateWorkspace.sourceSnapshotSHA256 else {
                throw ReviewError.invalidRequest("benchmark '\(reference.path)' is stale for the candidate source snapshot")
            }
        }
        let lineage = try validatedLineage(in: candidateWorkspace)
        let configuredGeneratedRoots = try configuredGeneratedRoots(in: candidateRoot)
        let representationRegistry = try RepresentationRegistry.discover(in: candidateRoot)

        let fileDeltas = classify(
            fileDeltas(base: baseContent.entries, candidate: candidateContent.entries),
            base: baseWorkspace,
            candidate: candidateWorkspace,
            managedPaths: Set(lineage.managedPaths),
            configuredGeneratedRoots: configuredGeneratedRoots
        )
        let declarationDeltas = declarationDeltas(
            base: baseWorkspace,
            candidate: candidateWorkspace
        )
        let conformanceDeltas = conformanceDeltas(base: baseWorkspace, candidate: candidateWorkspace)
        let dependencyDeltas = dependencyDeltas(base: baseWorkspace, candidate: candidateWorkspace)
        let changedPaths = Set(fileDeltas.compactMap { $0.kind == .removed ? nil : $0.path })
        let analysis = try await Analyzer(
            configuration: configuration,
            projectRoot: candidateRoot
        ).analyzeDetailed(snapshot: candidateWorkspace)
        let findings = analysis.violations.compactMap { violation -> ReviewFindingLead? in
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
        let duplicationPackets = uniqueDuplicationPackets(analysis.violations)
        let fragmentationPackets = uniqueFragmentationPackets(analysis.violations)

        let metrics = metrics(
            files: fileDeltas,
            declarations: declarationDeltas,
            dependencies: dependencyDeltas,
            base: baseWorkspace,
            candidate: candidateWorkspace
        )
        let policyResults = evaluate(
            policy: policy,
            metrics: metrics,
            workspace: candidateWorkspace,
            evaluationDate: request.evaluationDate
        )
        let requirements = evaluate(
            specification: request.specification,
            metrics: metrics,
            declarations: declarationDeltas,
            workspace: candidateWorkspace,
            changedPaths: Array(Set(fileDeltas.flatMap { [$0.path, $0.previousPath].compactMap { $0 } })).sorted()
        )
        let advisory = advisoryLeads(
            declarationDeltas: declarationDeltas,
            metrics: metrics,
            workspace: candidateWorkspace
        )
        let patternComparisons = patternComparisons(
            declarationDeltas: declarationDeltas, workspace: candidateWorkspace,
            policy: policy, evaluationDate: request.evaluationDate
        )
        let conceptualOverlap = conceptualOverlapCandidates(
            declarationDeltas: declarationDeltas, workspace: candidateWorkspace,
            representations: representationRegistry, policy: policy
        )
        let evidenceRecords = reviewEvidenceRecords(
            files: fileDeltas, findings: findings, policyResults: policyResults,
            requirements: requirements, lineage: lineage.artifacts,
            benchmarks: request.benchmarkRuns
        )
        let health = healthReport(
            workspace: candidateWorkspace,
            configuration: configuration,
            policy: policy,
            analysis: analysis,
            featureFileCount: request.specification == nil ? nil : fileDeltas.filter { $0.kind != .removed }.count,
            managedBytes: lineage.managedBytes,
            benchmarkRuns: request.benchmarkRuns,
            executionDurations: lineage.commandDurationsMilliseconds,
            conceptualOverlapCount: conceptualOverlap.count
        )
        var limitations = [
            "Architectural similarity and disproportionate-change leads are syntax-derived and advisory.",
            "Product behaviour is unproven unless a feature requirement names independently executed evidence.",
            "Finding IDs are reported for correlation; unmatched findings are not labelled newly introduced.",
            "The review command is read-only and does not authorise transformations.",
        ]
        limitations += candidateWorkspace.capabilities.filter { !$0.authoritative }.map {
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
        limitations = Array(Set(limitations)).sorted()
        return ChangeReviewReport(
            schemaVersion: ChangeReviewReport.currentSchemaVersion,
            format: "swiftassist-change-review",
            proposalReference: ReviewProposalReference(
                relevantSections: [
                    "§6.1 review change", "§7 Persisted artifacts and bindings",
                    "§10 Change inventory and proportionality", "§15 Evidence and gating model",
                ]
            ),
            toolVersion: SwiftAssistVersion.current,
            base: baseLabel,
            candidate: candidateRoot.path,
            evaluationDate: request.evaluationDate,
            baseSnapshotSHA256: baseContent.sha256,
            candidateSnapshotSHA256: candidateContent.sha256,
            baseSourceSnapshotSHA256: baseWorkspace.sourceSnapshotSHA256,
            candidateSourceSnapshotSHA256: candidateWorkspace.sourceSnapshotSHA256,
            baseTopologySHA256: baseWorkspace.topologySHA256,
            candidateTopologySHA256: candidateWorkspace.topologySHA256,
            analysisConfigurationSHA256: configurationIdentity(configuration, root: candidateRoot),
            ruleRegistrySHA256: SHA256Digest.hexDigest(RuleEngine.defaultRegistry.fingerprint),
            reviewPolicySHA256: documentIdentity(policy),
            featureSpecificationSHA256: request.specification.map { documentIdentity($0) },
            benchmarkSHA256: request.benchmarkRuns.map(\.sha256).sorted(),
            excludedRoots: Self.excludedComponents.sorted() + [
                ".swiftassist/artifacts", ".swiftassist/runs",
                ".swiftassist/reviews", ".strictswift/artifacts",
                ".strictswift/runs", ".strictswift/reviews",
            ],
            files: fileDeltas,
            declarations: declarationDeltas,
            conformances: conformanceDeltas,
            dependencies: dependencyDeltas,
            metrics: metrics,
            policyResults: policyResults,
            requirements: requirements,
            findings: findings,
            capabilities: candidateWorkspace.capabilities.sorted { $0.capability.rawValue < $1.capability.rawValue },
            skippedRules: analysis.skippedRules,
            semanticStatus: ReviewSemanticStatus(
                requestedMode: analysis.semanticStatus.requestedMode,
                effectiveMode: analysis.semanticStatus.effectiveMode,
                configurationSource: analysis.semanticStatus.configurationSource,
                degradationReason: analysis.semanticStatus.degradationReason
            ),
            evidenceRecords: evidenceRecords,
            duplicationPackets: duplicationPackets,
            fragmentationPackets: fragmentationPackets,
            linkedArtifacts: lineage.artifacts,
            linkedBenchmarks: request.benchmarkRuns.sorted { ($0.run.taskID, $0.run.method.rawValue, $0.path) < ($1.run.taskID, $1.run.method.rawValue, $1.path) },
            patternComparisons: patternComparisons,
            conceptualOverlap: conceptualOverlap,
            advisoryLeads: advisory,
            limitations: limitations,
            health: health,
            passed: policyResults.allSatisfy(\.passed) &&
                requirements.allSatisfy { $0.outcome != .violated } &&
                !findings.contains(where: \.gateable)
        )
    }

    public static func compare(
        baseline: RepositoryHealthReport,
        candidate: RepositoryHealthReport,
        baselineChallenge: TestChallengeReport? = nil,
        candidateChallenge: TestChallengeReport? = nil
    ) throws -> RepositoryHealthComparison {
        guard baseline.scopeIdentitySHA256 == candidate.scopeIdentitySHA256 else {
            throw ReviewError.invalidRequest("repository-health scope identities are incompatible")
        }
        guard baseline.policySHA256 == candidate.policySHA256 else {
            throw ReviewError.invalidRequest("repository-health policy identities are incompatible")
        }
        guard baseline.configurationSHA256 == candidate.configurationSHA256 else {
            throw ReviewError.invalidRequest("repository-health configuration identities are incompatible")
        }
        guard baseline.registrySHA256 == candidate.registrySHA256 else {
            throw ReviewError.invalidRequest("repository-health registry identities are incompatible")
        }
        func percent(_ before: Int, _ after: Int) -> Double {
            before == 0 ? (after == 0 ? 0 : 100) : Double(after - before) / Double(before) * 100
        }
        let loc = percent(baseline.productionLines, candidate.productionLines)
        let files = percent(baseline.sourceFiles, candidate.sourceFiles)
        var interpretation: [String] = []
        if files > loc + 10 {
            interpretation.append("Source-file growth materially exceeds production-line growth; fragmentation review is recommended.")
        }
        if candidate.singleConformerProtocols > baseline.singleConformerProtocols {
            interpretation.append("Single-conformer protocol count increased; confirm each new seam is intentional.")
        }
        var dimensions = compatibleMetricChanges(baseline: baseline, candidate: candidate)
        switch (baselineChallenge, candidateChallenge) {
        case (.none, .none): break
        case let (.some(before), .some(after)):
            guard before.operatorRegistrySHA256 == after.operatorRegistrySHA256,
                  before.testMode == after.testMode,
                  before.testScopeSHA256 == after.testScopeSHA256 else {
                throw ReviewError.invalidRequest("mutation challenge registry and test scope are incompatible")
            }
            dimensions += mutationDimensionChanges(baseline: before, candidate: after)
        default:
            throw ReviewError.invalidRequest("mutation comparison requires both baseline and candidate challenge artifacts")
        }
        dimensions.sort { $0.id < $1.id }
        return RepositoryHealthComparison(
            schemaVersion: 1,
            format: "swiftassist-repository-health-comparison",
            proposalReference: ReviewProposalReference(relevantSections: ["§13 Longitudinal repository health"]),
            baseline: baseline,
            candidate: candidate,
            productionLinePercentChange: loc,
            sourceFilePercentChange: files,
            declarationPercentChange: percent(baseline.declarations, candidate.declarations),
            publicSymbolPercentChange: percent(baseline.publicSymbols, candidate.publicSymbols),
            dimensions: dimensions,
            interpretation: interpretation
        )
    }

    private static func compatibleMetricChanges(
        baseline: RepositoryHealthReport,
        candidate: RepositoryHealthReport
    ) -> [RepositoryHealthDimensionChange] {
        let old = Dictionary(uniqueKeysWithValues: baseline.metrics.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.metrics.map { ($0.id, $0) })
        return Set(old.keys).intersection(new.keys).sorted().compactMap { id in
            guard let before = old[id], let after = new[id], before.unit == after.unit,
                  before.sourceScope == after.sourceScope,
                  before.completeness == after.completeness else { return nil }
            let percent = before.value == 0
                ? (after.value == 0 ? 0 : 100)
                : (after.value - before.value) / before.value * 100
            return RepositoryHealthDimensionChange(
                id: id, unit: before.unit, baseline: before.value,
                candidate: after.value, absoluteChange: after.value - before.value,
                percentChange: percent
            )
        }
    }

    private static func mutationDimensionChanges(
        baseline: TestChallengeReport,
        candidate: TestChallengeReport
    ) -> [RepositoryHealthDimensionChange] {
        func counts(_ report: TestChallengeReport) -> [String: Double] {
            var values: [String: Double] = [:]
            for mutation in report.mutations {
                let id = "mutation.\(report.testMode).\(mutation.operatorID).\(mutation.outcome.rawValue)"
                values[id, default: 0] += 1
            }
            return values
        }
        let old = counts(baseline), new = counts(candidate)
        return Set(old.keys).union(new.keys).sorted().map { id in
            let before = old[id] ?? 0, after = new[id] ?? 0
            let percent = before == 0 ? (after == 0 ? 0 : 100) : (after - before) / before * 100
            return RepositoryHealthDimensionChange(
                id: id, unit: "mutations", baseline: before, candidate: after,
                absoluteChange: after - before, percentChange: percent
            )
        }
    }
}

private extension ChangeReviewEngine {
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

    func isValidISODate(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: value).map { formatter.string(from: $0) == value } ?? false
    }

    func validatedLineage(in workspace: WorkspaceSnapshot) throws -> ValidatedLineage {
        struct SavedPlan {
            let plan: TransformationPlan
            let path: String
            let sha256: String
            let managedPaths: [String]
        }
        var plans: [String: SavedPlan] = [:]
        var proofValues: [(path: String, data: Data, proof: TransformationProofBundle)] = []
        for directoryName in [".swiftassist", ".strictswift"] {
            let directory = workspace.projectRoot.appendingPathComponent(directoryName)
            guard let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            ) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "json" {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                let data = try Data(contentsOf: url)
                let path = WorkspaceLoader.relativePath(url, from: workspace.projectRoot)
                if let plan = try? JSONDecoder().decode(TransformationPlan.self, from: data),
                   (try? plan.validateContract()) != nil, plan.ownership == .managed {
                    let hash = SHA256Digest.hexDigest(data)
                    let managed = plan.operations.compactMap { operation -> String? in
                        guard operation.kind != .delete,
                              let output = operation.outputSHA256 else { return nil }
                        let sourceURL = workspace.projectRoot.appendingPathComponent(operation.path)
                        guard let sourceData = try? Data(contentsOf: sourceURL),
                              SHA256Digest.hexDigest(sourceData) == output,
                              let source = String(data: sourceData, encoding: .utf8),
                              source.contains("Generated by SwiftAssist"),
                              source.contains("Recipe: \(plan.recipe)"),
                              source.contains("Intent: \(plan.intentID)") else { return nil }
                        return operation.path
                    }
                    guard !managed.isEmpty else { continue }
                    plans[hash] = SavedPlan(
                        plan: plan, path: path, sha256: hash, managedPaths: managed.sorted()
                    )
                } else if let proof = try? JSONDecoder().decode(TransformationProofBundle.self, from: data),
                          proof.schemaVersion == 1,
                          proof.format == "swiftassist-transformation-proof",
                          SHA256Digest.isCanonicalHexDigest(proof.planSHA256),
                          SHA256Digest.isCanonicalHexDigest(proof.beforeSourceSnapshotSHA256),
                          SHA256Digest.isCanonicalHexDigest(proof.afterSourceSnapshotSHA256) {
                    proofValues.append((path, data, proof))
                }
            }
        }
        var artifacts: [ReviewLineageArtifact] = plans.values.map { saved in
            ReviewLineageArtifact(
                kind: "transformation-plan", path: saved.path, sha256: saved.sha256,
                planSHA256: nil, intentID: saved.plan.intentID, recipe: saved.plan.recipe,
                affectedPaths: saved.managedPaths,
                affectedSymbols: saved.plan.operations
                    .filter { saved.managedPaths.contains($0.path) }
                    .flatMap(\.affectedSymbols).sorted(),
                verificationStatus: nil
            )
        }
        for value in proofValues {
            guard let saved = plans[value.proof.planSHA256],
                  value.proof.intentID == saved.plan.intentID,
                  value.proof.recipe == saved.plan.recipe,
                  value.proof.afterSourceSnapshotSHA256 == workspace.sourceSnapshotSHA256 else { continue }
            artifacts.append(ReviewLineageArtifact(
                kind: "transformation-proof", path: value.path,
                sha256: SHA256Digest.hexDigest(value.data),
                planSHA256: value.proof.planSHA256,
                intentID: saved.plan.intentID, recipe: saved.plan.recipe,
                affectedPaths: saved.managedPaths,
                affectedSymbols: saved.plan.operations
                    .filter { saved.managedPaths.contains($0.path) }
                    .flatMap(\.affectedSymbols).sorted(),
                verificationStatus: value.proof.status.rawValue
            ))
        }
        let managedPaths = Set(plans.values.flatMap(\.managedPaths)).sorted()
        let managedBytes = managedPaths.reduce(0) { total, path in
            total + ((try? Data(contentsOf: workspace.projectRoot.appendingPathComponent(path)).count) ?? 0)
        }
        var durations: [String: Int] = [:]
        for value in proofValues
        where plans[value.proof.planSHA256] != nil &&
            value.proof.afterSourceSnapshotSHA256 == workspace.sourceSnapshotSHA256 {
            for command in value.proof.commands {
                let phase = command.argv.contains(where: { $0 == "test" || $0.contains("test") })
                    ? "test"
                    : command.argv.contains(where: { $0 == "build" || $0.contains("build") }) ? "build" : "other"
                durations[phase, default: 0] += Int((command.durationSeconds * 1_000).rounded())
            }
        }
        return ValidatedLineage(
            artifacts: artifacts.sorted { ($0.kind, $0.path) < ($1.kind, $1.path) },
            managedPaths: managedPaths, managedBytes: managedBytes,
            commandDurationsMilliseconds: durations
        )
    }

    func contentSnapshot(at root: URL) throws -> ContentSnapshot {
        try rejectInScopeSubmodules(at: root)
        let gitFiles = VerificationProcessRunner.run(
            executable: "git",
            arguments: ["-C", root.path, "ls-files", "-z", "--cached", "--others"],
            workingDirectory: root,
            timeoutSeconds: 60
        )
        if gitFiles.exitCode == 0 {
            let paths = gitFiles.output.split(separator: "\0").map(String.init).sorted()
            var entries: [ReviewContentEntry] = []
            for path in paths where !isExcluded(path) {
                guard !path.hasPrefix("../"), !path.hasPrefix("/") else {
                    throw ReviewError.invalidRequest("Git returned unsafe snapshot path '\(path)'")
                }
                let url = root.appendingPathComponent(path)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true {
                    throw ReviewError.invalidRequest("review snapshots do not follow symbolic link '\(path)'")
                }
                guard values.isRegularFile == true else { continue }
                let data = try Data(contentsOf: url)
                entries.append(ReviewContentEntry(path: path, sha256: SHA256Digest.hexDigest(data), byteCount: data.count))
            }
            return finalizedContentSnapshot(entries)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        ) else { return ContentSnapshot(entries: [], sha256: SHA256Digest.hexDigest("")) }
        var entries: [ReviewContentEntry] = []
        for case let url as URL in enumerator {
            let path = WorkspaceLoader.relativePath(url, from: root)
            if isExcluded(path) {
                enumerator.skipDescendants()
                continue
            }
            let components = path.split(separator: "/").map(String.init)
            if components.contains(where: Self.excludedComponents.contains) {
                enumerator.skipDescendants()
                continue
            }
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                throw ReviewError.invalidRequest("review snapshots do not follow symbolic link '\(path)'")
            }
            guard values.isRegularFile == true else { continue }
            let data = try Data(contentsOf: url)
            entries.append(ReviewContentEntry(
                path: path,
                sha256: SHA256Digest.hexDigest(data),
                byteCount: data.count
            ))
        }
        return finalizedContentSnapshot(entries)
    }

    func rejectInScopeSubmodules(at root: URL) throws {
        let topLevel = VerificationProcessRunner.run(
            executable: "git", arguments: ["-C", root.path, "rev-parse", "--show-toplevel"],
            workingDirectory: root, timeoutSeconds: 30
        )
        guard topLevel.exitCode == 0 else {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(".gitmodules").path) {
                throw ReviewError.invalidRequest("review snapshots do not support submodules")
            }
            return
        }
        let repositoryRoot = URL(
            fileURLWithPath: topLevel.output.trimmingCharacters(in: .whitespacesAndNewlines)
        ).standardizedFileURL
        let scope = WorkspaceLoader.relativePath(root, from: repositoryRoot)
        let status = VerificationProcessRunner.run(
            executable: "git", arguments: ["-C", repositoryRoot.path, "submodule", "status", "--recursive"],
            workingDirectory: repositoryRoot, timeoutSeconds: 30
        )
        guard status.exitCode == 0 else { return }
        let paths = status.output.split(separator: "\n").compactMap { line -> String? in
            let fields = line.drop(while: { $0 == " " || $0 == "-" || $0 == "+" || $0 == "U" })
                .split(whereSeparator: { $0 == " " || $0 == "\t" })
            return fields.count >= 2 ? String(fields[1]) : nil
        }
        let inScope = paths.filter { scope.isEmpty || $0 == scope || $0.hasPrefix(scope + "/") }
        guard inScope.isEmpty else {
            throw ReviewError.invalidRequest(
                "review snapshots do not support in-scope submodules: \(inScope.sorted().joined(separator: ", "))"
            )
        }
    }

    func repositoryUsesGitLFS(_ root: URL) -> Bool {
        guard let source = try? String(
            contentsOf: root.appendingPathComponent(".gitattributes"), encoding: .utf8
        ) else { return false }
        return source.range(of: "filter\\s*=\\s*lfs", options: .regularExpression) != nil
    }

    func finalizedContentSnapshot(_ values: [ReviewContentEntry]) -> ContentSnapshot {
        let entries = values.sorted { $0.path < $1.path }
        let identity = entries.map { "\($0.path)|\($0.sha256)|\($0.byteCount)" }.joined(separator: "\n")
        return ContentSnapshot(entries: entries, sha256: SHA256Digest.hexDigest(identity))
    }

    func documentIdentity<T: Encodable>(_ value: T?) -> String {
        guard let value else { return SHA256Digest.hexDigest("none") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256Digest.hexDigest((try? encoder.encode(value)) ?? Data())
    }

    func uniqueDuplicationPackets(_ violations: [Violation]) -> [DuplicationDecisionPacket] {
        var values: [String: DuplicationDecisionPacket] = [:]
        for packet in violations.compactMap(\.duplication) { values[packet.groupId] = packet }
        return values.keys.sorted().compactMap { values[$0] }
    }

    func uniqueFragmentationPackets(_ violations: [Violation]) -> [RecompositionDecisionPacket] {
        var values: [String: RecompositionDecisionPacket] = [:]
        for packet in violations.compactMap(\.recomposition) { values[packet.familyID] = packet }
        return values.keys.sorted().compactMap { values[$0] }
    }

    func reviewEvidenceRecords(
        files: [ReviewFileDelta], findings: [ReviewFindingLead],
        policyResults: [ReviewPolicyResult], requirements: [ReviewRequirementResult],
        lineage: [ReviewLineageArtifact], benchmarks: [ReviewBenchmarkReference]
    ) -> [ReviewEvidenceRecord] {
        var records = files.map { value in
            ReviewEvidenceRecord(
                id: SHA256Digest.hexDigest("workspace-delta|\(value.kind.rawValue)|\(value.previousPath ?? "")|\(value.path)|\(value.beforeSHA256 ?? "")|\(value.afterSHA256 ?? "")"),
                source: .workspaceDelta, classification: .deterministic,
                basis: "Exact repository-content SHA-256 identities.",
                artifactSHA256: value.afterSHA256 ?? value.beforeSHA256,
                paths: [value.previousPath, value.path].compactMap { $0 }.sorted(), symbols: []
            )
        }
        records += findings.map { value in
            ReviewEvidenceRecord(
                id: value.stableID, source: .analysisFinding,
                classification: value.evidence == .deterministic ? .deterministic : .advisory,
                basis: "Configured rule \(value.ruleID) using \(value.provenance.rawValue) evidence.",
                artifactSHA256: nil, paths: [value.path], symbols: []
            )
        }
        records += policyResults.map { value in
            ReviewEvidenceRecord(
                id: SHA256Digest.hexDigest("policy|\(value.id)|\(value.detail)"),
                source: .explicitReviewPolicy, classification: value.classification,
                basis: value.detail, artifactSHA256: nil, paths: [], symbols: []
            )
        }
        records += requirements.map { value in
            ReviewEvidenceRecord(
                id: SHA256Digest.hexDigest("requirement|\(value.id)|\(value.outcome.rawValue)|\(value.evidence.joined(separator: "|"))"),
                source: value.acceptedEvidence.isEmpty ? .featureSpecification : .testExecution,
                classification: value.outcome == .review ? .advisory :
                    value.outcome == .unproven || value.outcome == .unassessable ? .unproven : .policyDeterministic,
                basis: value.evidence.joined(separator: " "), artifactSHA256: nil,
                paths: [], symbols: []
            )
        }
        records += lineage.map { value in
            ReviewEvidenceRecord(
                id: value.sha256,
                source: value.kind == "transformation-proof" ? .transformationProof : .workspaceDelta,
                classification: .deterministic,
                basis: "Validated SwiftAssist \(value.kind) for intent \(value.intentID).",
                artifactSHA256: value.sha256, paths: value.affectedPaths,
                symbols: value.affectedSymbols
            )
        }
        records += benchmarks.map { value in
            ReviewEvidenceRecord(
                id: value.sha256, source: .historicalComparison,
                classification: .deterministic,
                basis: "Explicit agent benchmark run \(value.run.taskID) (\(value.run.method.rawValue)).",
                artifactSHA256: value.sha256, paths: [value.path], symbols: []
            )
        }
        return records.sorted { ($0.source.rawValue, $0.id) < ($1.source.rawValue, $1.id) }
    }

    func configurationIdentity(_ configuration: Configuration, root: URL) -> String {
        for path in [
            ".swiftassist.yml", "swiftassist.yml", ".swiftassist/config.yml",
            ".strictswift.yml", "strictswift.yml", ".strictswift/config.yml",
        ] {
            if let data = try? Data(contentsOf: root.appendingPathComponent(path)) {
                return SHA256Digest.hexDigest(data)
            }
        }
        let defaults = [configuration.schema.description, configuration.profile.rawValue,
                        configuration.include.sorted().joined(separator: "\0"),
                        configuration.exclude.sorted().joined(separator: "\0")].joined(separator: "|")
        return SHA256Digest.hexDigest(defaults)
    }

    func isExcluded(_ path: String) -> Bool {
        if path.hasPrefix(".swiftassist/artifacts/") || path.hasPrefix(".swiftassist/runs/") ||
            path.hasPrefix(".swiftassist/reviews/") || path.hasPrefix(".strictswift/artifacts/") ||
            path.hasPrefix(".strictswift/runs/") || path.hasPrefix(".strictswift/reviews/") {
            return true
        }
        return path.split(separator: "/").map(String.init).contains(where: Self.excludedComponents.contains)
    }

    func fileDeltas(base: [ReviewContentEntry], candidate: [ReviewContentEntry]) -> [ReviewFileDelta] {
        let old = Dictionary(uniqueKeysWithValues: base.map { ($0.path, $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.map { ($0.path, $0) })
        var removed = Set(old.keys).subtracting(Set(new.keys))
        var added = Set(new.keys).subtracting(Set(old.keys))
        var result: [ReviewFileDelta] = []
        let removedByHash = Dictionary(grouping: removed.compactMap { path in
            old[path].map { (path: path, entry: $0) }
        }, by: { $0.entry.sha256 })
        let addedByHash = Dictionary(grouping: added.compactMap { path in
            new[path].map { (path: path, entry: $0) }
        }, by: { $0.entry.sha256 })
        for hash in Set(removedByHash.keys).intersection(addedByHash.keys).sorted() {
            guard let former = removedByHash[hash], former.count == 1,
                  let latter = addedByHash[hash], latter.count == 1 else { continue }
            let before = former[0].path, after = latter[0].path
            removed.remove(before); added.remove(after)
            result.append(ReviewFileDelta(
                kind: .moved, path: after, previousPath: before,
                beforeSHA256: hash, afterSHA256: hash, byteDelta: 0
            ))
        }
        for path in Set(old.keys).intersection(Set(new.keys)).sorted() {
            guard let before = old[path], let after = new[path],
                  before.sha256 != after.sha256 else { continue }
            result.append(ReviewFileDelta(
                kind: .modified, path: path, previousPath: nil,
                beforeSHA256: before.sha256, afterSHA256: after.sha256,
                byteDelta: after.byteCount - before.byteCount
            ))
        }
        result += added.sorted().compactMap { path in
            guard let entry = new[path] else { return nil }
            return ReviewFileDelta(
                kind: .added, path: path, previousPath: nil, beforeSHA256: nil,
                afterSHA256: entry.sha256, byteDelta: entry.byteCount
            )
        }
        result += removed.sorted().compactMap { path in
            guard let entry = old[path] else { return nil }
            return ReviewFileDelta(
                kind: .removed, path: path, previousPath: nil,
                beforeSHA256: entry.sha256, afterSHA256: nil, byteDelta: -entry.byteCount
            )
        }
        return result.sorted { ($0.path, $0.kind.rawValue) < ($1.path, $1.kind.rawValue) }
    }

    func classify(
        _ values: [ReviewFileDelta],
        base: WorkspaceSnapshot,
        candidate: WorkspaceSnapshot,
        managedPaths: Set<String>,
        configuredGeneratedRoots: [String]
    ) -> [ReviewFileDelta] {
        let old = Dictionary(uniqueKeysWithValues: base.sources.map { ($0.path, $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.sources.map { ($0.path, $0) })
        return values.map { value in
            let identity = value.kind == .removed ? old[value.path] : new[value.path]
            let configuredGenerated = configuredGeneratedRoots.contains {
                value.path == $0 || value.path.hasPrefix($0 + "/")
            }
            return ReviewFileDelta(
                kind: value.kind,
                path: value.path,
                previousPath: value.previousPath,
                beforeSHA256: value.beforeSHA256,
                afterSHA256: value.afterSHA256,
                byteDelta: value.byteDelta,
                sourceRole: identity?.sourceRole,
                target: identity?.target,
                analysisSelection: identity == nil ? .notAnalyzed : .analyzed,
                ownership: managedPaths.contains(value.path)
                    ? "swiftassist-managed"
                    : configuredGenerated ? "configured-generated" : "unclassified"
            )
        }
    }

    func configuredGeneratedRoots(in root: URL) throws -> [String] {
        let names = [
            ".swiftassist/transform.yml", ".swiftassist/transform.yaml",
            ".strictswift/transform.yml", ".strictswift/transform.yaml",
        ]
        guard names.contains(where: {
            FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
        }) else { return [] }
        return [try TransformationPolicy.discoverAndLoad(in: root).managedRoot]
    }

    func declaration(_ value: IndexedDeclaration) -> ReviewDeclarationIdentity {
        return ReviewDeclarationIdentity(
            qualifiedName: value.qualifiedName, kind: value.kind, module: value.module,
            target: value.target, sourceRole: value.sourceRole,
            path: value.path, line: value.line, signature: value.signature,
            accessibility: value.accessibility,
            attributes: value.attributes,
            isAsync: value.isAsync,
            isThrowing: value.isThrowing,
            returnTypeSpelling: value.returnTypeSpelling,
            isPublic: value.accessibility == .public || value.accessibility == .open
        )
    }

    func conformanceDeltas(
        base: WorkspaceSnapshot, candidate: WorkspaceSnapshot
    ) -> [ReviewConformanceDelta] {
        func identity(_ value: IndexedConformance) -> ReviewConformanceIdentity {
            ReviewConformanceIdentity(
                typeName: value.typeName, protocolName: value.protocolName,
                path: value.path, line: value.line, provenance: value.provenance,
                completeness: .conservative
            )
        }
        func key(_ value: IndexedConformance) -> String {
            "\(value.typeName)|\(value.protocolName)|\(value.path)"
        }
        let oldGroups = Dictionary(grouping: base.index.conformances, by: key)
        let newGroups = Dictionary(grouping: candidate.index.conformances, by: key)
        var result: [ReviewConformanceDelta] = []
        for conformanceKey in Set(oldGroups.keys).union(newGroups.keys).sorted() {
            let old = (oldGroups[conformanceKey] ?? []).sorted { $0.line < $1.line }
            let new = (newGroups[conformanceKey] ?? []).sorted { $0.line < $1.line }
            if old.count > new.count {
                result += old.suffix(old.count - new.count).map {
                    ReviewConformanceDelta(kind: .removed, conformance: identity($0))
                }
            } else if new.count > old.count {
                result += new.suffix(new.count - old.count).map {
                    ReviewConformanceDelta(kind: .added, conformance: identity($0))
                }
            }
        }
        return result.sorted {
            ($0.conformance.path, $0.conformance.line, $0.kind.rawValue) <
                ($1.conformance.path, $1.conformance.line, $1.kind.rawValue)
        }
    }

    func declarationDeltas(
        base: WorkspaceSnapshot, candidate: WorkspaceSnapshot
    ) -> [ReviewDeclarationDelta] {
        let baseDeclarations = base.index.declarations
        let candidateDeclarations = candidate.index.declarations
        func key(_ value: IndexedDeclaration) -> String {
            "\(value.module)|\(value.kind.rawValue)|\(value.qualifiedName)"
        }
        let oldGroups = Dictionary(grouping: baseDeclarations, by: key)
        let newGroups = Dictionary(grouping: candidateDeclarations, by: key)
        var result: [ReviewDeclarationDelta] = []
        for identity in Set(oldGroups.keys).union(newGroups.keys).sorted() {
            var old = (oldGroups[identity] ?? []).sorted { ($0.path, $0.line, $0.signature) < ($1.path, $1.line, $1.signature) }
            var new = (newGroups[identity] ?? []).sorted { ($0.path, $0.line, $0.signature) < ($1.path, $1.line, $1.signature) }

            // Remove byte-equivalent declaration identities first so inserting an
            // overload or extension cannot shift every later declaration pairing.
            var oldIndex = old.count - 1
            while oldIndex >= 0, !old.isEmpty {
                if let newIndex = new.firstIndex(where: {
                    $0.path == old[oldIndex].path && $0.signature == old[oldIndex].signature
                }) {
                    old.remove(at: oldIndex)
                    new.remove(at: newIndex)
                }
                oldIndex -= 1
            }

            // Identical headers in another file are exact declaration moves.
            oldIndex = old.count - 1
            while oldIndex >= 0, !old.isEmpty {
                if let newIndex = new.firstIndex(where: { $0.signature == old[oldIndex].signature }) {
                    result.append(ReviewDeclarationDelta(
                        kind: .moved,
                        before: declaration(old[oldIndex]),
                        after: declaration(new[newIndex])
                    ))
                    old.remove(at: oldIndex)
                    new.remove(at: newIndex)
                }
                oldIndex -= 1
            }

            // Pair remaining declarations in their original file before using the
            // deterministic residual order for simultaneous move-and-edit cases.
            oldIndex = old.count - 1
            while oldIndex >= 0, !old.isEmpty {
                if let newIndex = new.firstIndex(where: { $0.path == old[oldIndex].path }) {
                    result.append(ReviewDeclarationDelta(
                        kind: .modified,
                        before: declaration(old[oldIndex]),
                        after: declaration(new[newIndex])
                    ))
                    old.remove(at: oldIndex)
                    new.remove(at: newIndex)
                }
                oldIndex -= 1
            }

            let paired = min(old.count, new.count)
            for index in 0..<paired {
                result.append(ReviewDeclarationDelta(
                    kind: old[index].path == new[index].path ? .modified : .moved,
                    before: declaration(old[index]),
                    after: declaration(new[index])
                ))
            }
            result += old.dropFirst(paired).map {
                ReviewDeclarationDelta(kind: .removed, before: declaration($0), after: nil)
            }
            result += new.dropFirst(paired).map {
                ReviewDeclarationDelta(kind: .added, before: nil, after: declaration($0))
            }
        }
        return result
    }

    func edges(_ workspace: WorkspaceSnapshot) -> Set<ReviewDependencyEdge> {
        Set(workspace.sourceFiles.flatMap { file in
            let path = WorkspaceLoader.relativePath(file.url, from: workspace.projectRoot)
            return file.imports.map {
                ReviewDependencyEdge(sourceModule: file.moduleName, importedModule: $0.moduleName, path: path)
            }
        })
    }

    func dependencyDeltas(
        base: WorkspaceSnapshot, candidate: WorkspaceSnapshot
    ) -> [ReviewDependencyDelta] {
        let old = edges(base), new = edges(candidate)
        return (new.subtracting(old).map { ReviewDependencyDelta(kind: .added, edge: $0) } +
                old.subtracting(new).map { ReviewDependencyDelta(kind: .removed, edge: $0) })
            .sorted { ($0.edge.sourceModule, $0.edge.importedModule, $0.edge.path, $0.kind.rawValue) <
                ($1.edge.sourceModule, $1.edge.importedModule, $1.edge.path, $1.kind.rawValue) }
    }

    func productionLines(_ workspace: WorkspaceSnapshot) -> Int {
        workspace.sourceFiles.filter { $0.sourceRole == .production }.reduce(0) {
            $0 + $1.source().split(separator: "\n", omittingEmptySubsequences: false).count
        }
    }

    func metrics(
        files: [ReviewFileDelta], declarations: [ReviewDeclarationDelta],
        dependencies: [ReviewDependencyDelta], base: WorkspaceSnapshot,
        candidate: WorkspaceSnapshot
    ) -> ReviewMetrics {
        let added = declarations.filter { $0.kind == .added }.compactMap(\.after)
        let removed = declarations.filter { $0.kind == .removed }.compactMap(\.before)
        let newlyPublic = declarations.compactMap { value -> ReviewDeclarationIdentity? in
            guard (value.kind == .modified || value.kind == .moved),
                  value.before?.isPublic == false, value.after?.isPublic == true else { return nil }
            return value.after
        }
        let noLongerPublic = declarations.compactMap { value -> ReviewDeclarationIdentity? in
            guard (value.kind == .modified || value.kind == .moved),
                  value.before?.isPublic == true, value.after?.isPublic == false else { return nil }
            return value.before
        }
        let publicAdded = added.filter(\.isPublic).count + newlyPublic.count
        let publicRemoved = removed.filter(\.isPublic).count + noLongerPublic.count
        let swiftFiles = files.filter { $0.path.hasSuffix(".swift") }
        return ReviewMetrics(
            filesAdded: swiftFiles.filter { $0.kind == .added }.count,
            filesRemoved: swiftFiles.filter { $0.kind == .removed }.count,
            filesModified: swiftFiles.filter { $0.kind == .modified }.count,
            declarationsAdded: added.count,
            declarationsRemoved: declarations.filter { $0.kind == .removed }.count,
            declarationsModified: declarations.filter { $0.kind == .modified }.count,
            protocolsAdded: added.filter { $0.kind == .protocol }.count,
            publicSymbolsAdded: publicAdded,
            publicSymbolsRemoved: publicRemoved,
            syntaxPublicAPIGrowth: publicAdded - publicRemoved,
            dependencyEdgesAdded: dependencies.filter { $0.kind == .added }.count,
            productionLineDelta: productionLines(candidate) - productionLines(base)
        )
    }

    func evaluate(
        policy: ReviewPolicy?, metrics: ReviewMetrics, workspace: WorkspaceSnapshot,
        evaluationDate: String
    ) -> [ReviewPolicyResult] {
        guard let policy else { return [] }
        var results: [ReviewPolicyResult] = []
        func budget(_ id: String, _ actual: Int, _ maximum: Int?) {
            guard let maximum else { return }
            results.append(ReviewPolicyResult(
                id: id, classification: .policyDeterministic, passed: actual <= maximum,
                actual: actual, maximum: maximum,
                detail: "Observed \(actual); declared maximum is \(maximum)."
            ))
        }
        budget("maximum-added-swift-files", metrics.filesAdded, policy.budgets?.maximumNewFiles)
        budget("maximum-added-declarations", metrics.declarationsAdded, policy.budgets?.maximumNewDeclarations)
        budget("maximum-added-protocols", metrics.protocolsAdded, policy.budgets?.maximumNewProtocols)
        budget(
            "maximum-syntax-public-api-growth",
            max(0, metrics.syntaxPublicAPIGrowth),
            policy.budgets?.maximumPublicSymbols
        )
        budget("maximum-added-imports", metrics.dependencyEdgesAdded, policy.budgets?.maximumNewModuleDependencies)
        results.append(contentsOf: exceptionResults(policy.exceptions, evaluationDate: evaluationDate))
        return results.sorted { $0.id < $1.id }
    }

    func exceptionResults(
        _ exceptions: [ReviewException], evaluationDate: String
    ) -> [ReviewPolicyResult] {
        return exceptions.compactMap { value in
            guard let reviewAfter = value.reviewAfter, reviewAfter < evaluationDate else {
                return nil
            }
            return ReviewPolicyResult(
                id: "expired-exception-\(value.id)", classification: .policyDeterministic,
                passed: false, actual: nil, maximum: nil,
                detail: "Review exception \(value.id) expired on \(reviewAfter)."
            )
        }
    }

    func evaluate(
        specification: FeatureSpecification?, metrics: ReviewMetrics,
        declarations: [ReviewDeclarationDelta],
        workspace: WorkspaceSnapshot, changedPaths: [String]
    ) -> [ReviewRequirementResult] {
        guard let specification else { return [] }
        var result = specification.requirements.map { requirement in
            let declared = (specification.requiredEvidence ?? []).filter { $0.requirement == requirement.id }
            return ReviewRequirementResult(
                id: requirement.id, description: requirement.description,
                outcome: .unproven,
                evidence: declared.isEmpty
                    ? ["No deterministic evidence selector was declared."]
                    : declared.map { "Evidence \($0.id) requires runner \($0.runner) with selector \($0.selector); no bound execution record was supplied." }
            )
        }
        if let allowed = specification.scope?.allowedPaths, !allowed.isEmpty {
            let outside = changedPaths.filter { !matchesAny($0, patterns: allowed) }
            result.append(ReviewRequirementResult(
                id: "feature-scope",
                description: "Changed paths remain within the declared feature scope.",
                outcome: outside.isEmpty ? .satisfied : .violated,
                evidence: outside.isEmpty
                    ? ["Every changed candidate path matches the declared allowedPaths."]
                    : outside.sorted().map { "Outside declared scope: \($0)" }
            ))
        }
        for constraint in specification.constraints {
            let evaluation: (ReviewRequirementResult.Outcome, [String])
            switch constraint.kind {
            case .maximumPublicSymbols:
                guard let maximum = constraint.maximum else {
                    evaluation = (.unassessable, ["Constraint is missing maximum."]); break
                }
                let selectedModules = Set(constraint.modules ?? [])
                let actual = declarations.filter { $0.kind == .added }.compactMap(\.after).filter {
                    $0.isPublic && (selectedModules.isEmpty || selectedModules.contains($0.module))
                }.count
                evaluation = (actual <= maximum ? .satisfied : .violated,
                              ["Observed \(actual) public symbols in the selected modules; maximum \(maximum)."])
            case .forbiddenImport:
                guard let imported = constraint.value, let paths = constraint.paths, !paths.isEmpty else {
                    evaluation = (.unassessable, ["Constraint requires paths and value."]); break
                }
                let matches = workspace.sourceFiles.filter { file in
                    let path = WorkspaceLoader.relativePath(file.url, from: workspace.projectRoot)
                    return matchesAny(path, patterns: paths) && file.imports.contains { $0.moduleName == imported }
                }
                evaluation = (matches.isEmpty ? .satisfied : .violated,
                              [matches.isEmpty ? "No selected source imports \(imported)." : "Selected paths import \(imported) in \(matches.count) source file(s)."])
            case .requiredEvidence:
                guard let evidenceID = constraint.evidence else {
                    evaluation = (.unassessable, ["Constraint is missing evidence."]); break
                }
                let declared = (specification.requiredEvidence ?? []).contains { $0.id == evidenceID }
                evaluation = (.unproven, [declared
                    ? "Evidence \(evidenceID) is declared but no bound execution record was supplied."
                    : "Evidence \(evidenceID) is not declared."])
            }
            result.append(ReviewRequirementResult(
                id: constraint.id, description: "Feature constraint \(constraint.kind.rawValue)",
                outcome: evaluation.0, evidence: evaluation.1
            ))
        }
        return result
    }

    func matchesAny(_ path: String, patterns: [String]) -> Bool {
        patterns.contains { pattern in
            let escaped = NSRegularExpression.escapedPattern(for: pattern)
                .replacingOccurrences(of: "\\*\\*", with: ".*")
                .replacingOccurrences(of: "\\*", with: "[^/]*")
                .replacingOccurrences(of: "\\?", with: "[^/]")
            return path.range(of: "^\(escaped)$", options: .regularExpression) != nil
        }
    }

    func patternComparisons(
        declarationDeltas: [ReviewDeclarationDelta],
        workspace: WorkspaceSnapshot,
        policy: ReviewPolicy?,
        evaluationDate: String
    ) -> [ReviewPatternComparison] {
        let added = declarationDeltas.filter { $0.kind == .added }.compactMap(\.after)
        var results: [ReviewPatternComparison] = []
        for pattern in policy?.patterns ?? [] {
            let excepted = Set((policy?.exceptions ?? []).filter {
                $0.check == "pattern-divergence" && !isExpired($0.reviewAfter, evaluationDate: evaluationDate)
            }.flatMap(\.symbols))
            let subjects = added.filter { candidate in
                pattern.subjects.contains {
                    $0.module == candidate.module && candidate.qualifiedName.hasSuffix($0.nameSuffix)
                } && !excepted.contains(candidate.qualifiedName)
            }
            for subjectIdentity in subjects {
                let subject = patternShape(subjectIdentity.qualifiedName, module: subjectIdentity.module, workspace: workspace)
                for reference in pattern.exemplars {
                    let exemplar = patternShape(reference.symbol, module: reference.module, workspace: workspace)
                    let id = SHA256Digest.hexDigest("\(pattern.id)|\(subjectIdentity.qualifiedName)|\(reference.module)|\(reference.symbol)")
                    guard let subject, let exemplar else {
                        results.append(ReviewPatternComparison(
                            id: id, patternID: pattern.id, subject: subject, exemplar: exemplar,
                            comparedTraits: pattern.compare.sorted(), differences: [],
                            evidence: .unproven, completeness: .unavailable,
                            assessment: "A declared subject or exemplar was unavailable in the configured workspace."
                        ))
                        continue
                    }
                    let differences = patternDifferences(subject, exemplar, traits: pattern.compare)
                    results.append(ReviewPatternComparison(
                        id: id, patternID: pattern.id, subject: subject, exemplar: exemplar,
                        comparedTraits: pattern.compare.sorted(), differences: differences,
                        evidence: differences.isEmpty ? .deterministic : .advisory,
                        completeness: pattern.compare.contains("observation-return-shape")
                            ? .conservative : .authoritative,
                        assessment: differences.isEmpty
                            ? "No difference was observed for the explicitly selected syntax traits."
                            : "The syntax differences are factual; whether the divergence is justified requires review."
                    ))
                }
            }
        }
        return results.sorted { $0.id < $1.id }
    }

    func patternShape(
        _ symbol: String, module: String, workspace: WorkspaceSnapshot
    ) -> ReviewPatternShape? {
        guard let root = workspace.index.declarations.first(where: {
            $0.module == module && ($0.qualifiedName == symbol || $0.name == symbol)
        }) else { return nil }
        let members = workspace.index.declarations.filter {
            $0.qualifiedName.hasPrefix(root.qualifiedName + ".") &&
                !$0.qualifiedName.dropFirst(root.qualifiedName.count + 1).contains(".")
        }.map {
            ReviewMemberShape(
                name: $0.name, kind: $0.kind, argumentLabels: $0.argumentLabels,
                accessibility: $0.accessibility, attributes: $0.attributes,
                isAsync: $0.isAsync, isThrowing: $0.isThrowing,
                isMutable: $0.isMutable, returnTypeSpelling: $0.returnTypeSpelling
            )
        }.sorted {
            ($0.name, $0.kind.rawValue, $0.argumentLabels.joined(separator: ":")) <
                ($1.name, $1.kind.rawValue, $1.argumentLabels.joined(separator: ":"))
        }
        let file = workspace.sourceFiles.first {
            WorkspaceLoader.relativePath($0.url, from: workspace.projectRoot) == root.path
        }
        let observationNames = Set(["AsyncStream", "AsyncThrowingStream", "Publisher", "Observable", "Observation"])
        let referenced = Set(workspace.index.references.filter { $0.path == root.path }.map(\.name))
        return ReviewPatternShape(
            symbol: root.qualifiedName, nominalKind: root.kind, module: root.module,
            target: root.target, accessibility: root.accessibility,
            attributes: root.attributes, inheritedTypeSpellings: root.inheritedTypeSpellings,
            members: members, imports: (file?.imports.map(\.moduleName) ?? []).sorted(),
            observationTypes: observationNames.intersection(referenced).sorted(),
            syntaxPublicDeclarationCount: ([root] + workspace.index.declarations.filter {
                $0.qualifiedName.hasPrefix(root.qualifiedName + ".")
            }).filter { $0.accessibility == .public || $0.accessibility == .open }.count
        )
    }

    func patternDifferences(
        _ subject: ReviewPatternShape,
        _ exemplar: ReviewPatternShape,
        traits: [String]
    ) -> [String] {
        var differences: [String] = []
        func compare<T: Equatable>(_ trait: String, _ lhs: T, _ rhs: T, _ detail: String) {
            if traits.contains(trait), lhs != rhs { differences.append(detail) }
        }
        compare("declaration-kind", subject.nominalKind, exemplar.nominalKind,
                "declaration kind \(subject.nominalKind.rawValue) versus \(exemplar.nominalKind.rawValue)")
        compare("attributes", subject.attributes, exemplar.attributes, "declaration attributes differ")
        let subjectIsolation = ([subject.nominalKind == .actor ? "actor" : nil].compactMap { $0 } +
            subject.attributes.filter { $0.contains("Actor") }).sorted()
        let exemplarIsolation = ([exemplar.nominalKind == .actor ? "actor" : nil].compactMap { $0 } +
            exemplar.attributes.filter { $0.contains("Actor") }).sorted()
        compare("isolation", subjectIsolation, exemplarIsolation, "actor/global-actor isolation differs")
        compare("inherited-types", subject.inheritedTypeSpellings, exemplar.inheritedTypeSpellings, "inherited type spellings differ")
        compare("access-control", subject.accessibility, exemplar.accessibility, "access control differs")
        compare("imports", subject.imports, exemplar.imports, "file imports differ")
        compare("target-membership", subject.target, exemplar.target, "target membership differs")
        compare("observation-return-shape", subject.observationTypes, exemplar.observationTypes, "observation type references differ")
        compare("syntax-public-count", subject.syntaxPublicDeclarationCount, exemplar.syntaxPublicDeclarationCount, "syntax-public declaration counts differ")
        compare("syntax-public-surface", subject.syntaxPublicDeclarationCount, exemplar.syntaxPublicDeclarationCount, "syntax-public declaration counts differ")
        compare("member-names", subject.members.map(\.name), exemplar.members.map(\.name), "member names differ")
        compare("argument-labels", subject.members.map(\.argumentLabels), exemplar.members.map(\.argumentLabels), "member argument labels differ")
        compare("method-effects", subject.members.map { [$0.isAsync, $0.isThrowing] }, exemplar.members.map { [$0.isAsync, $0.isThrowing] }, "member async/throws effects differ")
        compare("mutability", subject.members.map(\.isMutable), exemplar.members.map(\.isMutable), "member mutability differs")
        compare("return-type-spellings", subject.members.map(\.returnTypeSpelling), exemplar.members.map(\.returnTypeSpelling), "member return type spellings differ")
        return differences.sorted()
    }

    func conceptualOverlapCandidates(
        declarationDeltas: [ReviewDeclarationDelta],
        workspace: WorkspaceSnapshot,
        representations: RepresentationRegistry?,
        policy: ReviewPolicy?
    ) -> [ReviewConceptualOverlapCandidate] {
        let added = declarationDeltas.filter { $0.kind == .added }.compactMap(\.after).filter {
            [.actor, .class, .struct].contains($0.kind)
        }
        let addedNames = Set(added.map(\.qualifiedName))
        var results: [ReviewConceptualOverlapCandidate] = []
        for subject in added {
            let subjectMembers = memberShapes(of: subject.qualifiedName, workspace: workspace)
            let subjectReferences = referenceNames(forPath: subject.path, workspace: workspace)
            let subjectConsumers = Set(workspace.index.references(to: subject.qualifiedName).map(\.path))
            let subjectTests = Set(workspace.index.tests(relatedTo: subject.qualifiedName).map(\.qualifiedName))
            let bucket = workspace.index.declarations.filter {
                $0.module == subject.module && $0.kind == subject.kind &&
                    $0.qualifiedName != subject.qualifiedName && !addedNames.contains($0.qualifiedName)
            }.sorted { $0.qualifiedName < $1.qualifiedName }.prefix(50)
            for candidate in bucket {
                let candidateMembers = memberShapes(of: candidate.qualifiedName, workspace: workspace)
                let candidateReferences = referenceNames(forPath: candidate.path, workspace: workspace)
                let sharedMembers = subjectMembers.intersection(candidateMembers)
                let sharedReferences = subjectReferences.intersection(candidateReferences)
                guard sharedMembers.count >= 2 && sharedReferences.count >= 2 else { continue }
                let candidateConsumers = Set(workspace.index.references(to: candidate.qualifiedName).map(\.path))
                let candidateTests = Set(workspace.index.tests(relatedTo: candidate.qualifiedName).map(\.qualifiedName))
                let subjectLeaf = subject.qualifiedName.split(separator: ".").last.map(String.init) ?? subject.qualifiedName
                let candidateLeaf = candidate.qualifiedName.split(separator: ".").last.map(String.init) ?? candidate.qualifiedName
                let subjectFamily = representations?.family(matching: subject.qualifiedName) ??
                    representations?.family(matching: subjectLeaf)
                let candidateFamily = representations?.family(matching: candidate.qualifiedName) ??
                    representations?.family(matching: candidateLeaf)
                let sharedFamilies = subjectFamily?.id == candidateFamily?.id
                    ? [subjectFamily?.id].compactMap { $0 }
                    : []
                let exemplarPatterns = (policy?.patterns ?? []).filter { pattern in
                    pattern.subjects.contains {
                        $0.module == subject.module && subject.qualifiedName.hasSuffix($0.nameSuffix)
                    } && pattern.exemplars.contains {
                        $0.module == candidate.module &&
                            ($0.symbol == candidate.qualifiedName || $0.symbol == candidateLeaf)
                    }
                }.map(\.id).sorted()
                var differences: [String] = []
                let subjectOnly = subjectMembers.subtracting(candidateMembers)
                let candidateOnly = candidateMembers.subtracting(subjectMembers)
                if !subjectOnly.isEmpty { differences.append("subject-only members: \(subjectOnly.sorted().prefix(5).joined(separator: ", "))") }
                if !candidateOnly.isEmpty { differences.append("candidate-only members: \(candidateOnly.sorted().prefix(5).joined(separator: ", "))") }
                results.append(ReviewConceptualOverlapCandidate(
                    id: SHA256Digest.hexDigest("\(subject.qualifiedName)|\(candidate.qualifiedName)"),
                    subject: subject.qualifiedName, candidate: candidate.qualifiedName,
                    sharedMemberShapes: sharedMembers.sorted(),
                    sharedReferencedConcepts: sharedReferences.sorted(),
                    sharedConsumers: subjectConsumers.intersection(candidateConsumers).sorted(),
                    relatedTests: subjectTests.union(candidateTests).sorted(),
                    sharedRepresentationFamilies: sharedFamilies,
                    declaredExemplarPatterns: exemplarPatterns,
                    materialDifferences: differences,
                    completeness: .conservative,
                    evidence: .advisory
                ))
            }
        }
        return results.sorted { $0.id < $1.id }
    }

    func advisoryLeads(
        declarationDeltas: [ReviewDeclarationDelta], metrics: ReviewMetrics,
        workspace: WorkspaceSnapshot
    ) -> [String] {
        var leads: [String] = []
        let added = declarationDeltas.filter { $0.kind == .added }.compactMap(\.after)
        for value in added where value.kind == .protocol {
            let conformers = workspace.index.conformers(of: value.qualifiedName).count +
                workspace.index.conformers(of: value.qualifiedName.split(separator: ".").last.map(String.init) ?? value.qualifiedName).count
            if conformers <= 1 {
                leads.append("New protocol \(value.qualifiedName) has at most one syntax-visible conformer; justification review is recommended.")
            }
        }
        if metrics.filesAdded >= 5 && metrics.declarationsAdded > 0 && metrics.declarationsAdded <= metrics.filesAdded * 2 {
            leads.append("The change adds \(metrics.filesAdded) files for \(metrics.declarationsAdded) declarations; cohesion and fragmentation review is recommended.")
        }
        if added.contains(where: { $0.signature.contains("handler:") || $0.signature.contains("callback:") }) &&
            workspace.index.declarations.contains(where: { $0.signature.contains("AsyncStream") }) {
            leads.append("The change adds callback-shaped API while AsyncStream APIs exist; observation-convention review is recommended.")
        }
        return leads.sorted()
    }

    func memberShapes(of qualifiedName: String, workspace: WorkspaceSnapshot) -> Set<String> {
        Set(workspace.index.declarations.filter {
            $0.qualifiedName.hasPrefix(qualifiedName + ".")
        }.map { value in
            let effects = [
                value.isAsync ? "async" : nil,
                value.isThrowing ? "throws" : nil,
                value.isMutable ? "mutable" : nil,
            ].compactMap { $0 }.joined(separator: ",")
            return [
                value.kind.rawValue,
                value.name + "(" + value.argumentLabels.joined(separator: ",") + ")",
                effects,
                value.returnTypeSpelling ?? "_",
            ].joined(separator: "|")
        })
    }

    func referenceNames(forPath path: String, workspace: WorkspaceSnapshot) -> Set<String> {
        Set(workspace.index.references.filter { $0.path == path }.map(\.name))
    }

    func isExpired(_ value: String?, evaluationDate: String) -> Bool {
        value.map { $0 < evaluationDate } ?? false
    }

    func healthReport(
        workspace: WorkspaceSnapshot,
        configuration: Configuration,
        policy: ReviewPolicy?,
        analysis: AnalyzerResult,
        featureFileCount: Int?,
        managedBytes: Int,
        benchmarkRuns: [ReviewBenchmarkReference],
        executionDurations: [String: Int],
        conceptualOverlapCount: Int
    ) -> RepositoryHealthReport {
        let declarations = workspace.index.declarations
        let publicSymbolCount = workspace.sourceFiles.flatMap(\.symbols).filter {
            $0.accessibility == .public || $0.accessibility == .open
        }.count
        let protocols = declarations.filter { $0.kind == .protocol }
        let singleConformerCount = protocols.filter { value in
            let leaf = value.qualifiedName.split(separator: ".").last.map(String.init) ?? value.qualifiedName
            return workspace.index.conformers(of: leaf).count <= 1
        }.count
        let scopeIdentity = [
            configuration.advanced.scopeSettings.scope.rawValue,
            configuration.include.sorted().joined(separator: "\0"),
            configuration.exclude.sorted().joined(separator: "\0"),
        ].joined(separator: "|")
        let policyData: Data
        if let policy {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            policyData = (try? encoder.encode(policy)) ?? Data()
        } else {
            policyData = Data("none".utf8)
        }
        let configurationSHA = configurationIdentity(configuration, root: workspace.projectRoot)
        let registrySHA = SHA256Digest.hexDigest(RuleEngine.defaultRegistry.fingerprint)
        let dependencyGraph = DependencyGraph()
        let internalModules = Set(workspace.sourceFiles.map(\.moduleName))
        for module in internalModules.sorted() {
            dependencyGraph.addNode(DependencyNode(name: module, type: .module, filePath: ""))
        }
        for edge in edges(workspace)
        where internalModules.contains(edge.sourceModule) &&
            internalModules.contains(edge.importedModule) &&
            edge.sourceModule != edge.importedModule {
            dependencyGraph.addDependency(Dependency(
                from: edge.sourceModule, to: edge.importedModule,
                type: .importModule, strength: .strong
            ))
        }
        let topologyIsAuthoritative = workspace.capabilities.contains {
            $0.capability == .projectGraph && $0.authoritative
        }
        func metric(
            _ id: String, _ value: Int, unit: String = "count",
            scope: String = "configured-workspace", completeness: ImpactCompleteness = .authoritative,
            provenance: String = "workspace-snapshot"
        ) -> RepositoryHealthMetric {
            RepositoryHealthMetric(
                id: id, value: Double(value), unit: unit, sourceScope: scope,
                evidence: .deterministic, provenance: provenance,
                completeness: completeness, configurationSHA256: configurationSHA,
                registrySHA256: registrySHA, snapshotSHA256: workspace.sourceSnapshotSHA256
            )
        }
        var detailed: [RepositoryHealthMetric] = [
            metric("production-lines", productionLines(workspace), unit: "lines", scope: "production"),
            metric("source-files", workspace.sourceFiles.count),
            metric("source-files.production", workspace.sourceFiles.filter { $0.sourceRole == .production }.count, scope: "production"),
            metric("source-files.test", workspace.sourceFiles.filter { $0.sourceRole == .test }.count, scope: "test"),
            metric("declarations", declarations.count),
            metric("syntax-public-declarations", publicSymbolCount, completeness: .notProvenComplete),
            metric("protocols", protocols.count),
            metric("single-conformer-protocol-candidates", singleConformerCount, completeness: .conservative),
            metric("import-edges", edges(workspace).count),
            metric(
                "dependency-cycle-candidates", dependencyGraph.findCycles().count,
                completeness: topologyIsAuthoritative ? .authoritative : .conservative,
                provenance: topologyIsAuthoritative ? "project-graph" : "syntax-imports"
            ),
            metric("analysis-findings", analysis.violations.count, provenance: "analysis-result"),
            metric("analysis-findings.deterministic", analysis.violations.filter { $0.evidence == .deterministic }.count, provenance: "analysis-result"),
            metric("analysis-findings.advisory", analysis.violations.filter { $0.evidence == .advisory }.count, provenance: "analysis-result"),
            metric(
                "suppressions",
                workspace.sourceFiles.reduce(0) {
                    $0 + SuppressionParser
                        .parse(source: $1.source())
                        .count
                }
            ),
            metric("baselined-findings", configuration.baseline?.violations.count ?? 0, provenance: "analysis-configuration"),
            metric("review-exceptions", policy?.exceptions.count ?? 0, provenance: "review-policy"),
            metric("managed-generated-bytes", managedBytes, unit: "bytes", provenance: "validated-transformation-lineage"),
            metric("fragmentation-packets", uniqueFragmentationPackets(analysis.violations).count, completeness: .conservative, provenance: "analysis-result"),
            metric("duplication-packets", uniqueDuplicationPackets(analysis.violations).count, completeness: .conservative, provenance: "analysis-result"),
            metric("conceptual-overlap-candidates", conceptualOverlapCount, completeness: .conservative, provenance: "advisory-review-analysis"),
        ]
        for classification in DuplicationClassification.allCases {
            detailed.append(metric(
                "duplication-packets.\(classification.rawValue)",
                uniqueDuplicationPackets(analysis.violations).filter { $0.classification == classification }.count,
                completeness: .conservative, provenance: "analysis-result"
            ))
        }
        for category in RuleCategory.allCases {
            detailed.append(metric(
                "analysis-findings.category.\(category.rawValue)",
                analysis.violations.filter { $0.category == category }.count,
                provenance: "analysis-result"
            ))
        }
        for role in [SourceRole.production, .test] {
            detailed.append(metric(
                "analysis-findings.role.\(role.rawValue)",
                analysis.violations.filter { ($0.sourceRole ?? .production) == role }.count,
                scope: role.rawValue, provenance: "analysis-result"
            ))
        }
        detailed += Dictionary(grouping: declarations, by: \.kind).map { kind, values in
            metric("declarations.\(kind.rawValue)", values.count)
        }
        detailed += Dictionary(grouping: workspace.sourceFiles) {
            "\($0.sourceRole.rawValue).\($0.targetName ?? "unclassified")"
        }.map { group, values in
            metric("source-files.\(group)", values.count, scope: group)
        }
        if let featureFileCount {
            detailed.append(metric("feature.changed-files", featureFileCount, scope: "declared-feature"))
        }
        for benchmark in benchmarkRuns {
            detailed.append(metric(
                "agent-context-bytes.\(benchmark.run.taskID).\(benchmark.run.method.rawValue)",
                benchmark.run.metrics.agentVisibleSourceBytes, unit: "bytes",
                scope: "matched-benchmark:\(benchmark.run.pairID)",
                completeness: .authoritative, provenance: "agent-benchmark-run"
            ))
        }
        for phase in executionDurations.keys.sorted() {
            detailed.append(metric(
                "transformation-command-duration.\(phase)", executionDurations[phase] ?? 0,
                unit: "milliseconds", scope: "validated-transformation-proofs",
                completeness: .authoritative, provenance: "transformation-proof"
            ))
        }
        detailed.sort { $0.id < $1.id }
        let leads = singleConformerCount > 0
            ? ["Single-conformer protocol candidates exist; syntax completeness does not establish whether each seam is justified."]
            : []
        return RepositoryHealthReport(
            schemaVersion: 1, format: "swiftassist-repository-health",
            proposalReference: ReviewProposalReference(relevantSections: ["§13 Longitudinal repository health"]),
            snapshotSHA256: workspace.sourceSnapshotSHA256,
            scopeIdentitySHA256: SHA256Digest.hexDigest(scopeIdentity),
            policySHA256: SHA256Digest.hexDigest(policyData),
            configurationSHA256: configurationSHA,
            registrySHA256: registrySHA,
            productionLines: productionLines(workspace),
            sourceFiles: workspace.sourceFiles.count,
            declarations: declarations.count,
            publicSymbols: publicSymbolCount,
            protocols: protocols.count,
            singleConformerProtocols: singleConformerCount,
            dependencyEdges: edges(workspace).count,
            metrics: detailed,
            reviewLeads: leads,
            notEstablished: [
                "Whether observed boundaries are justified by ownership, deployment, or build constraints.",
                "Files per feature unless a feature specification explicitly defines the current change.",
                "Agent context cost unless a matched benchmark artifact is explicitly linked.",
                "Dependency cycles unless authoritative project topology is available.",
            ]
        )
    }
}
