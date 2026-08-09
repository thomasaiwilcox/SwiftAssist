import Foundation

extension MemoryReviewEngine {
    func expiredUnsafeBoundaryFindings(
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

    func strictMemorySafetyFindings(
        policy: MemoryPolicy,
        projectEvidence: ProjectEvidenceStore?,
        compilerEvidence: CompilerOwnershipEvidenceStore?
    ) -> [MemoryReviewFinding] {
        guard let strict = policy.strictMemorySafety else { return [] }
        var findings: [MemoryReviewFinding] = []

        if !strict.requiredTargets.isEmpty {
            if let projectEvidence {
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
            } else {
                findings.append(MemoryReviewFinding(
                    id: "memory-evidence-missing",
                    policyID: "strict-memory-safety",
                    outcome: .failed,
                    gateable: true,
                    detail: "Strict memory safety target policy requires validated project evidence."
                ))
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

    func repositoryContractFindings(
        policy: MemoryPolicy,
        snapshot: OwnershipMemorySnapshot
    ) -> [MemoryReviewFinding] {
        lifecycleContractFindings(policy.lifecycles, snapshot: snapshot) +
            uniqueResourceContractFindings(policy.uniqueResources, snapshot: snapshot) +
            cacheContractFindings(policy.caches, snapshot: snapshot)
    }

    private func lifecycleContractFindings(
        _ lifecycles: [MemoryLifecyclePolicy],
        snapshot: OwnershipMemorySnapshot
    ) -> [MemoryReviewFinding] {
        var findings: [MemoryReviewFinding] = []
        for lifecycle in lifecycles {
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
        return findings
    }

    private func uniqueResourceContractFindings(
        _ resources: [MemoryUniqueResourcePolicy],
        snapshot: OwnershipMemorySnapshot
    ) -> [MemoryReviewFinding] {
        var findings: [MemoryReviewFinding] = []
        for resource in resources {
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
        return findings
    }

    private func cacheContractFindings(
        _ caches: [MemoryCachePolicy],
        snapshot: OwnershipMemorySnapshot
    ) -> [MemoryReviewFinding] {
        var findings: [MemoryReviewFinding] = []
        for cache in caches {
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
            let declared = caches.contains {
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

    func hotPathFindings(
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
                findings += compilerHotPathFindings(
                    hotPath: hotPath,
                    baseline: baseCompiler,
                    candidate: candidateCompiler
                )
            }

            findings += runtimeHotPathFindings(
                hotPath: hotPath,
                budgets: policy.runtimeBudgets,
                baseline: baseRuntime,
                candidate: candidateRuntime
            )
        }
        return findings
    }

    private func compilerHotPathFindings(
        hotPath: MemoryHotPathPolicy,
        baseline: CompilerOwnershipEvidenceStore?,
        candidate: CompilerOwnershipEvidenceStore?
    ) -> [MemoryReviewFinding] {
        guard let baseline, let candidate else {
            return [MemoryReviewFinding(
                id: "memory-evidence-missing",
                policyID: hotPath.id,
                outcome: .failed,
                gateable: true,
                detail: "Protected hot path changed without a baseline/candidate compiler-ownership evidence pair."
            )]
        }
        let identities = matchedFunctionIdentities(
            symbols: hotPath.symbols,
            baseline: baseline.manifest,
            candidate: candidate.manifest
        )
        guard !identities.isEmpty else {
            return [MemoryReviewFinding(
                id: "memory-review-scope-incomplete",
                policyID: hotPath.id,
                outcome: .failed,
                gateable: true,
                detail: "Compiler-ownership evidence does not map every protected symbol to a common function scope.",
                evidenceSHA256: [baseline.manifestSHA256, candidate.manifestSHA256]
            )]
        }
        let comparison = CompilerOwnershipEvidenceComparator.compare(
            baseline: baseline.manifest,
            candidate: candidate.manifest,
            functionIdentities: identities
        )
        guard comparison.outcome == .comparable else {
            return [MemoryReviewFinding(
                id: "compiler-ownership-evidence-incomparable",
                policyID: hotPath.id,
                outcome: .failed,
                gateable: true,
                detail: comparison.reason ?? "Compiler-ownership evidence is incomparable.",
                evidenceSHA256: [baseline.manifestSHA256, candidate.manifestSHA256]
            )]
        }
        guard let budget = hotPath.compilerBudgets else { return [] }
        return compilerBudgetFindings(
            hotPathID: hotPath.id,
            budget: budget,
            comparison: comparison,
            evidence: [baseline.manifestSHA256, candidate.manifestSHA256]
        )
    }

    private func runtimeHotPathFindings(
        hotPath: MemoryHotPathPolicy,
        budgets: [RuntimeMemoryBudget],
        baseline: RuntimeMemoryEvidenceStore?,
        candidate: RuntimeMemoryEvidenceStore?
    ) -> [MemoryReviewFinding] {
        var findings: [MemoryReviewFinding] = []
        for scenarioID in hotPath.runtimeScenarios {
            guard let candidate, candidate.manifest.scenario.id == scenarioID else {
                findings.append(MemoryReviewFinding(
                    id: "memory-evidence-missing",
                    policyID: hotPath.id,
                    outcome: .failed,
                    gateable: true,
                    detail: "Protected hot path requires fresh runtime scenario '\(scenarioID)'."
                ))
                continue
            }
            let scenarioBudgets = budgets.filter { $0.scenario == scenarioID }
            if scenarioBudgets.isEmpty {
                findings.append(MemoryReviewFinding(
                    id: "runtime-memory-observation",
                    policyID: hotPath.id,
                    outcome: .advisory,
                    gateable: false,
                    detail: "Runtime scenario '\(scenarioID)' was supplied without a declared budget.",
                    evidenceSHA256: [candidate.manifestSHA256]
                ))
            }
            for budget in scenarioBudgets {
                findings += runtimeBudgetFindings(
                    hotPathID: hotPath.id,
                    budget: budget,
                    baseline: baseline,
                    candidate: candidate
                )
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
            results += runtimeRegressionFindings(
                hotPathID: hotPathID,
                budget: budget,
                baseline: baseline,
                candidate: candidate,
                candidateValue: candidateValue
            )
        }
        return results
    }

    private func runtimeRegressionFindings(
        hotPathID: String,
        budget: RuntimeMemoryBudget,
        baseline: RuntimeMemoryEvidenceStore?,
        candidate: RuntimeMemoryEvidenceStore,
        candidateValue: Double
    ) -> [MemoryReviewFinding] {
        guard let baseline,
              let baselineMetric = baseline.metric(id: budget.metric),
              baselineMetric.samples.count >= budget.minimumSamples else {
            return [MemoryReviewFinding(
                id: "memory-evidence-missing",
                policyID: hotPathID,
                outcome: .failed,
                gateable: true,
                detail: "Regression budget requires a baseline metric with sufficient samples."
            )]
        }
        let matched = RuntimeMemoryEvidenceComparator.compare(
            baseline: baseline.manifest,
            candidate: candidate.manifest
        )
        guard matched.outcome == .comparable else {
            return [MemoryReviewFinding(
                id: "runtime-memory-evidence-incomparable",
                policyID: hotPathID,
                outcome: .failed,
                gateable: true,
                detail: matched.reason ?? "Runtime evidence is incomparable.",
                evidenceSHA256: [baseline.manifestSHA256, candidate.manifestSHA256]
            )]
        }
        let baselineValue = RuntimeMemoryEvidenceStore.summary(
            baselineMetric.samples,
            statistic: budget.statistic
        )
        let absolute = candidateValue - baselineValue
        var findings: [MemoryReviewFinding] = []
        if let maximum = budget.maximumAbsoluteRegression, absolute > maximum {
            findings.append(MemoryReviewFinding(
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
                findings.append(MemoryReviewFinding(
                    id: "runtime-memory-relative-baseline-zero",
                    policyID: hotPathID,
                    outcome: .failed,
                    gateable: true,
                    detail: "Relative regression cannot be assessed from a zero baseline."
                ))
                return findings
            }
            let relative = absolute / baselineValue
            if relative > maximum {
                findings.append(MemoryReviewFinding(
                    id: "memory-scenario-budget-regression",
                    policyID: hotPathID,
                    outcome: .failed,
                    gateable: true,
                    detail: "Relative regression \(relative) exceeds declared maximum \(maximum).",
                    evidenceSHA256: [baseline.manifestSHA256, candidate.manifestSHA256]
                ))
            }
        }
        return findings
    }
}
