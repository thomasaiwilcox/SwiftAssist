import Foundation

extension ChangeReviewPipeline {
    func healthReport(_ input: RepositoryHealthInput) -> RepositoryHealthReport {
        let workspace = input.workspace
        let configuration = input.configuration
        let policy = input.policy
        let analysis = input.analysis
        let identity = repositoryHealthIdentity(
            workspace: workspace,
            configuration: configuration,
            policy: policy
        )
        let counts = repositoryHealthCounts(workspace: workspace, analysis: analysis)
        let metrics = repositoryHealthMetrics(
            input: input,
            identity: identity,
            counts: counts
        )
        let leads = counts.singleConformerProtocols > 0
            ? ["Single-conformer protocol candidates exist; syntax completeness does not establish whether each seam is justified."]
            : []
        return RepositoryHealthReport(
            schemaVersion: 1, format: "swiftassist-repository-health",
            proposalReference: ReviewProposalReference(relevantSections: ["§13 Longitudinal repository health"]),
            snapshotSHA256: workspace.sourceSnapshotSHA256,
            scopeIdentitySHA256: identity.scopeSHA256,
            policySHA256: identity.policySHA256,
            configurationSHA256: identity.configurationSHA256,
            registrySHA256: identity.registrySHA256,
            productionLines: counts.productionLines,
            sourceFiles: workspace.sourceFiles.count,
            declarations: workspace.index.declarations.count,
            publicSymbols: counts.publicSymbols,
            protocols: counts.protocols,
            singleConformerProtocols: counts.singleConformerProtocols,
            dependencyEdges: counts.dependencyEdges,
            metrics: metrics,
            reviewLeads: leads,
            notEstablished: [
                "Whether observed boundaries are justified by ownership, deployment, or build constraints.",
                "Files per feature unless a feature specification explicitly defines the current change.",
                "Agent context cost unless a matched benchmark artifact is explicitly linked.",
                "Dependency cycles unless authoritative project topology is available.",
            ]
        )
    }

    func repositoryHealthIdentity(
        workspace: WorkspaceSnapshot,
        configuration: Configuration,
        policy: ReviewPolicy?
    ) -> RepositoryHealthIdentity {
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
        return RepositoryHealthIdentity(
            scopeSHA256: SHA256Digest.hexDigest(scopeIdentity),
            policySHA256: SHA256Digest.hexDigest(policyData),
            configurationSHA256: configurationIdentity(configuration, root: workspace.projectRoot),
            registrySHA256: SHA256Digest.hexDigest(RuleEngine.defaultRegistry.fingerprint)
        )
    }

    func repositoryHealthCounts(
        workspace: WorkspaceSnapshot,
        analysis: AnalyzerResult
    ) -> RepositoryHealthCounts {
        let declarations = workspace.index.declarations
        let publicSymbolCount = workspace.sourceFiles.flatMap(\.symbols).filter {
            $0.accessibility == .public || $0.accessibility == .open
        }.count
        let protocols = declarations.filter { $0.kind == .protocol }
        let singleConformerCount = protocols.filter { value in
            let leaf = value.qualifiedName.split(separator: ".").last.map(String.init) ?? value.qualifiedName
            return workspace.index.conformers(of: leaf).count == 1
        }.count
        let dependencyEdges = edges(workspace)
        let dependencyGraph = DependencyGraph()
        let internalModules = Set(workspace.sourceFiles.map(\.moduleName))
        for module in internalModules.sorted() {
            dependencyGraph.addNode(DependencyNode(name: module, type: .module, filePath: ""))
        }
        for edge in dependencyEdges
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
        return RepositoryHealthCounts(
            productionLines: productionLines(workspace),
            publicSymbols: publicSymbolCount,
            protocols: protocols.count,
            singleConformerProtocols: singleConformerCount,
            dependencyEdges: dependencyEdges.count,
            dependencyCycles: dependencyGraph.findCycles().count,
            topologyIsAuthoritative: topologyIsAuthoritative,
            duplicationPackets: uniqueDuplicationPackets(analysis.violations),
            fragmentationPackets: uniqueFragmentationPackets(analysis.violations).count
        )
    }

    func repositoryHealthMetric(
        _ id: String,
        _ value: Int,
        workspace: WorkspaceSnapshot,
        identity: RepositoryHealthIdentity,
        unit: String = "count",
        scope: String = "configured-workspace",
        completeness: ImpactCompleteness = .authoritative,
        provenance: String = "workspace-snapshot"
    ) -> RepositoryHealthMetric {
        RepositoryHealthMetric(
            id: id,
            value: Double(value),
            unit: unit,
            sourceScope: scope,
            evidence: .deterministic,
            provenance: provenance,
            completeness: completeness,
            configurationSHA256: identity.configurationSHA256,
            registrySHA256: identity.registrySHA256,
            snapshotSHA256: workspace.sourceSnapshotSHA256
        )
    }

    func repositoryHealthMetrics(
        input: RepositoryHealthInput,
        identity: RepositoryHealthIdentity,
        counts: RepositoryHealthCounts
    ) -> [RepositoryHealthMetric] {
        let workspace = input.workspace
        let analysis = input.analysis
        var detailed = workspaceRepositoryHealthMetrics(
            workspace: workspace, identity: identity, counts: counts
        )
        detailed += analysisRepositoryHealthMetrics(
            workspace: workspace, configuration: input.configuration, policy: input.policy,
            analysis: analysis, managedBytes: input.managedBytes,
            conceptualOverlapCount: input.conceptualOverlapCount, identity: identity, counts: counts
        )
        detailed += repositoryHealthBreakdowns(
            workspace: workspace, analysis: analysis, identity: identity, counts: counts
        )
        detailed += repositoryHealthExecutionMetrics(
            workspace: workspace, benchmarkRuns: input.benchmarkRuns,
            executionDurations: input.executionDurations, identity: identity
        )
        if let featureFileCount = input.featureFileCount {
            detailed.append(repositoryHealthMetric(
                "feature.changed-files", featureFileCount,
                workspace: workspace, identity: identity, scope: "declared-feature"
            ))
        }
        return detailed.sorted { $0.id < $1.id }
    }

    func workspaceRepositoryHealthMetrics(
        workspace: WorkspaceSnapshot,
        identity: RepositoryHealthIdentity,
        counts: RepositoryHealthCounts
    ) -> [RepositoryHealthMetric] {
        func metric(
            _ id: String, _ value: Int, unit: String = "count",
            scope: String = "configured-workspace", completeness: ImpactCompleteness = .authoritative,
            provenance: String = "workspace-snapshot"
        ) -> RepositoryHealthMetric {
            repositoryHealthMetric(
                id, value, workspace: workspace, identity: identity,
                unit: unit, scope: scope, completeness: completeness, provenance: provenance
            )
        }
        return [
            metric("production-lines", counts.productionLines, unit: "lines", scope: "production"),
            metric("source-files", workspace.sourceFiles.count),
            metric("source-files.production", workspace.sourceFiles.filter { $0.sourceRole == .production }.count, scope: "production"),
            metric("source-files.test", workspace.sourceFiles.filter { $0.sourceRole == .test }.count, scope: "test"),
            metric("declarations", workspace.index.declarations.count),
            metric("syntax-public-declarations", counts.publicSymbols, completeness: .notProvenComplete),
            metric("protocols", counts.protocols),
            metric("single-conformer-protocol-candidates", counts.singleConformerProtocols, completeness: .conservative),
            metric("import-edges", counts.dependencyEdges),
            metric(
                "dependency-cycle-candidates", counts.dependencyCycles,
                completeness: counts.topologyIsAuthoritative ? .authoritative : .conservative,
                provenance: counts.topologyIsAuthoritative ? "project-graph" : "syntax-imports"
            ),
        ]
    }

    func analysisRepositoryHealthMetrics(
        workspace: WorkspaceSnapshot,
        configuration: Configuration,
        policy: ReviewPolicy?,
        analysis: AnalyzerResult,
        managedBytes: Int,
        conceptualOverlapCount: Int,
        identity: RepositoryHealthIdentity,
        counts: RepositoryHealthCounts
    ) -> [RepositoryHealthMetric] {
        func metric(
            _ id: String, _ value: Int, unit: String = "count",
            completeness: ImpactCompleteness = .authoritative,
            provenance: String = "workspace-snapshot"
        ) -> RepositoryHealthMetric {
            repositoryHealthMetric(
                id, value, workspace: workspace, identity: identity,
                unit: unit, completeness: completeness, provenance: provenance
            )
        }
        return [
            metric("analysis-findings", analysis.violations.count, provenance: "analysis-result"),
            metric("analysis-findings.deterministic", analysis.violations.filter { $0.evidence == .deterministic }.count, provenance: "analysis-result"),
            metric("analysis-findings.advisory", analysis.violations.filter { $0.evidence == .advisory }.count, provenance: "analysis-result"),
            metric("suppressions", workspace.sourceFiles.reduce(0) {
                $0 + $1.suppressionTracker.directiveCount
            }),
            metric("baselined-findings", configuration.baseline?.violations.count ?? 0, provenance: "analysis-configuration"),
            metric("review-exceptions", policy?.exceptions.count ?? 0, provenance: "review-policy"),
            metric("managed-generated-bytes", managedBytes, unit: "bytes", provenance: "validated-transformation-lineage"),
            metric("fragmentation-packets", counts.fragmentationPackets, completeness: .conservative, provenance: "analysis-result"),
            metric("duplication-packets", counts.duplicationPackets.count, completeness: .conservative, provenance: "analysis-result"),
            metric("conceptual-overlap-candidates", conceptualOverlapCount, completeness: .conservative, provenance: "advisory-review-analysis"),
        ]
    }

    func repositoryHealthBreakdowns(
        workspace: WorkspaceSnapshot,
        analysis: AnalyzerResult,
        identity: RepositoryHealthIdentity,
        counts: RepositoryHealthCounts
    ) -> [RepositoryHealthMetric] {
        func metric(
            _ id: String, _ value: Int, scope: String = "configured-workspace",
            completeness: ImpactCompleteness = .authoritative,
            provenance: String = "workspace-snapshot"
        ) -> RepositoryHealthMetric {
            repositoryHealthMetric(
                id, value, workspace: workspace, identity: identity,
                scope: scope, completeness: completeness, provenance: provenance
            )
        }
        var detailed: [RepositoryHealthMetric] = []
        for classification in DuplicationClassification.allCases {
            detailed.append(metric(
                "duplication-packets.\(classification.rawValue)",
                counts.duplicationPackets.filter { $0.classification == classification }.count,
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
        detailed += Dictionary(grouping: workspace.index.declarations, by: \.kind).map { kind, values in
            metric("declarations.\(kind.rawValue)", values.count)
        }
        detailed += Dictionary(grouping: workspace.sourceFiles) {
            "\($0.sourceRole.rawValue).\($0.targetName ?? "unclassified")"
        }.map { group, values in
            metric("source-files.\(group)", values.count, scope: group)
        }
        return detailed
    }

    func repositoryHealthExecutionMetrics(
        workspace: WorkspaceSnapshot,
        benchmarkRuns: [ReviewBenchmarkReference],
        executionDurations: [String: Int],
        identity: RepositoryHealthIdentity
    ) -> [RepositoryHealthMetric] {
        var detailed: [RepositoryHealthMetric] = []
        for benchmark in benchmarkRuns {
            detailed.append(repositoryHealthMetric(
                "agent-context-bytes.\(benchmark.run.taskID).\(benchmark.run.method.rawValue)",
                benchmark.run.metrics.agentVisibleSourceBytes,
                workspace: workspace, identity: identity, unit: "bytes",
                scope: "matched-benchmark:\(benchmark.run.pairID)",
                completeness: .authoritative, provenance: "agent-benchmark-run"
            ))
        }
        for phase in executionDurations.keys.sorted() {
            detailed.append(repositoryHealthMetric(
                "transformation-command-duration.\(phase)", executionDurations[phase] ?? 0,
                workspace: workspace, identity: identity,
                unit: "milliseconds", scope: "validated-transformation-proofs",
                completeness: .authoritative, provenance: "transformation-proof"
            ))
        }
        return detailed
    }
}
