import Foundation

extension ChangeReviewPipeline {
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
        var result = declaredRequirementResults(specification)
        if let scope = featureScopeResult(specification, changedPaths: changedPaths) {
            result.append(scope)
        }
        result += specification.constraints.map {
            evaluateConstraint(
                $0,
                specification: specification,
                metrics: metrics,
                declarations: declarations,
                workspace: workspace
            )
        }
        return result
    }

    func declaredRequirementResults(
        _ specification: FeatureSpecification
    ) -> [ReviewRequirementResult] {
        specification.requirements.map { requirement in
            let declared = (specification.requiredEvidence ?? []).filter { $0.requirement == requirement.id }
            return ReviewRequirementResult(
                id: requirement.id, description: requirement.description,
                outcome: .unproven,
                evidence: declared.isEmpty
                    ? ["No deterministic evidence selector was declared."]
                    : declared.map { "Evidence \($0.id) requires runner \($0.runner) with selector \($0.selector); no bound execution record was supplied." }
            )
        }
    }

    func featureScopeResult(
        _ specification: FeatureSpecification,
        changedPaths: [String]
    ) -> ReviewRequirementResult? {
        guard let allowed = specification.scope?.allowedPaths, !allowed.isEmpty else { return nil }
        let outside = changedPaths.filter { !matchesAny($0, patterns: allowed) }
        return ReviewRequirementResult(
            id: "feature-scope",
            description: "Changed paths remain within the declared feature scope.",
            outcome: outside.isEmpty ? .satisfied : .violated,
            evidence: outside.isEmpty
                ? ["Every changed candidate path matches the declared allowedPaths."]
                : outside.sorted().map { "Outside declared scope: \($0)" }
        )
    }

    func evaluateConstraint(
        _ constraint: FeatureConstraint,
        specification: FeatureSpecification,
        metrics: ReviewMetrics,
        declarations: [ReviewDeclarationDelta],
        workspace: WorkspaceSnapshot
    ) -> ReviewRequirementResult {
        let evaluation: (ReviewRequirementResult.Outcome, [String])
        switch constraint.kind {
        case .maximumPublicSymbols:
            evaluation = evaluatePublicAPIGrowthConstraint(
                constraint, metrics: metrics, declarations: declarations
            )
        case .forbiddenImport:
            evaluation = evaluateForbiddenImportConstraint(constraint, workspace: workspace)
        case .requiredEvidence:
            evaluation = evaluateRequiredEvidenceConstraint(constraint, specification: specification)
        }
        return ReviewRequirementResult(
            id: constraint.id,
            description: "Feature constraint \(constraint.kind.rawValue)",
            outcome: evaluation.0,
            evidence: evaluation.1
        )
    }

    func evaluatePublicAPIGrowthConstraint(
        _ constraint: FeatureConstraint,
        metrics: ReviewMetrics,
        declarations: [ReviewDeclarationDelta]
    ) -> (ReviewRequirementResult.Outcome, [String]) {
        guard let maximum = constraint.maximum else {
            return (.unassessable, ["Constraint is missing maximum."])
        }
        let selectedModules = Set(constraint.modules ?? [])
        let growth = selectedModules.isEmpty
            ? metrics.syntaxPublicAPIGrowth
            : syntaxPublicAPIGrowth(declarations, modules: selectedModules)
        let actual = max(0, growth)
        return (
            actual <= maximum ? .satisfied : .violated,
            ["Observed \(actual) syntax-public API growth in the selected modules; maximum \(maximum)."]
        )
    }

    func syntaxPublicAPIGrowth(
        _ declarations: [ReviewDeclarationDelta],
        modules: Set<String>
    ) -> Int {
        declarations.reduce(0) { growth, declaration in
            let before = declaration.before.map {
                $0.isPublic && modules.contains($0.module) ? 1 : 0
            } ?? 0
            let after = declaration.after.map {
                $0.isPublic && modules.contains($0.module) ? 1 : 0
            } ?? 0
            return growth + after - before
        }
    }

    func evaluateForbiddenImportConstraint(
        _ constraint: FeatureConstraint,
        workspace: WorkspaceSnapshot
    ) -> (ReviewRequirementResult.Outcome, [String]) {
        guard let imported = constraint.value, let paths = constraint.paths, !paths.isEmpty else {
            return (.unassessable, ["Constraint requires paths and value."])
        }
        let matches = workspace.sourceFiles.filter { file in
            let path = WorkspaceLoader.relativePath(file.url, from: workspace.projectRoot)
            return matchesAny(path, patterns: paths) &&
                file.imports.contains { $0.moduleName == imported }
        }
        return (
            matches.isEmpty ? .satisfied : .violated,
            [matches.isEmpty
                ? "No selected source imports \(imported)."
                : "Selected paths import \(imported) in \(matches.count) source file(s)."]
        )
    }

    func evaluateRequiredEvidenceConstraint(
        _ constraint: FeatureConstraint,
        specification: FeatureSpecification
    ) -> (ReviewRequirementResult.Outcome, [String]) {
        guard let evidenceID = constraint.evidence else {
            return (.unassessable, ["Constraint is missing evidence."])
        }
        let declared = (specification.requiredEvidence ?? []).contains { $0.id == evidenceID }
        return (
            .unproven,
            [declared
                ? "Evidence \(evidenceID) is declared but no bound execution record was supplied."
                : "Evidence \(evidenceID) is not declared."]
        )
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

}
