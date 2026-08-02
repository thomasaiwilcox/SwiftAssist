import Foundation

struct OpportunityResolvedEvidence {
    let task: OpportunityTaskBinding?
    let review: OpportunityReviewBinding
    let change: OpportunityChangeIndex
    let plan: OpportunityPlanBinding?
    let proof: OpportunityProofBinding?
    let gap: OpportunityGap
    let suggestions: OpportunitySuggestions
}

struct OpportunityChangeOverflow: Codable, Sendable {
    let schema: Int
    let format: String
    let paths: [OpportunityChangedPath]
    let declarations: [OpportunityChangedDeclaration]
}

public struct OpportunityEvidenceResolver: Sendable {
    public let registry: TransformationRegistry
    public let scenarioCatalog: EngineeringScenarioCatalog

    public init(
        registry: TransformationRegistry = .builtIn,
        scenarioCatalog: EngineeringScenarioCatalog = .builtIn
    ) {
        self.registry = registry
        self.scenarioCatalog = scenarioCatalog
    }

    func resolve(
        request: OpportunityObservationRequest,
        projectRoot: URL
    ) throws -> OpportunityResolvedEvidence {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let task = try taskBinding(request: request, root: root)
        let (review, reviewBinding) = try loadReview(request: request, root: root)
        let change = try changeIndex(review: review, projectRoot: root)
        guard change.productPathCount > 0 else {
            throw OpportunityDocumentError.invalidDocument(
                "the bound review contains no product change; governance-only reviews cannot record recipe gaps"
            )
        }
        let planValue = try loadPlan(request: request, review: review, root: root)
        let proofBinding = try loadProof(
            path: request.proofPath,
            planValue: planValue,
            review: review,
            root: root
        )
        let (gap, suggestions) = try gapAndSuggestions(
            request: request,
            planValue: planValue,
            proof: proofBinding
        )
        return OpportunityResolvedEvidence(
            task: task,
            review: reviewBinding,
            change: change,
            plan: planValue?.1,
            proof: proofBinding,
            gap: gap,
            suggestions: suggestions
        )
    }

    func validateEvidenceBindings(
        _ observation: RecipeOpportunityObservation,
        projectRoot: URL
    ) throws {
        guard let reviewPath = observation.review.artifact.repositoryRelativePath else {
            throw OpportunityDocumentError.artifactUnavailable(
                "observation review has no durable repository locator"
            )
        }
        let request = OpportunityObservationRequest(
            id: observation.id,
            topic: observation.topic,
            reviewPath: reviewPath,
            taskID: observation.task?.id,
            specificationPath: observation.task?.specification?.repositoryRelativePath,
            planPath: observation.plan?.artifact.repositoryRelativePath,
            proofPath: observation.proof?.artifact.repositoryRelativePath,
            category: observation.gap.category,
            attemptedRecipe: observation.gap.attemptedRecipe,
            recipesConsidered: observation.gap.recipesConsidered,
            rationale: observation.gap.rationale,
            recurrenceRationale: observation.suggestions.recurrenceRationale,
            semanticInputs: observation.suggestions.semanticInputs,
            candidateIntentFields: observation.suggestions.candidateIntentFields,
            stableOperations: observation.suggestions.stableOperations,
            verificationIdeas: observation.suggestions.verificationIdeas,
            refusalIdeas: observation.suggestions.refusalIdeas,
            possibleDestination: observation.suggestions.possibleDestination,
            supersedesObservationSHA256: observation.supersedesObservationSHA256
        )
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let task = try taskBinding(request: request, root: root)
        let (review, reviewBinding) = try loadReview(request: request, root: root)
        let change = try changeIndex(review: review, projectRoot: root, shouldPersistOverflow: false)
        let planValue = try loadPlan(request: request, review: review, root: root)
        let proof = try loadProof(
            path: request.proofPath,
            planValue: planValue,
            review: review,
            root: root
        )
        guard task == observation.task,
              reviewBinding == observation.review,
              change == observation.change,
              planValue?.1 == observation.plan,
              proof == observation.proof else {
            throw OpportunityDocumentError.artifactMismatch(
                "observation-derived evidence does not match its bound artifacts"
            )
        }
    }

    private func taskBinding(
        request: OpportunityObservationRequest,
        root: URL
    ) throws -> OpportunityTaskBinding? {
        guard let id = request.taskID else {
            guard request.specificationPath == nil else {
                throw OpportunityDocumentError.invalidDocument("specification requires taskID")
            }
            return nil
        }
        let specification: OpportunityArtifactReference?
        if let path = request.specificationPath {
            let url = try resolveInput(path, projectRoot: root)
            specification = try artifactReference(
                url: url, data: Data(contentsOf: url), projectRoot: root
            )
        } else {
            specification = nil
        }
        return OpportunityTaskBinding(id: id, specification: specification)
    }

    private func loadReview(
        request: OpportunityObservationRequest,
        root: URL
    ) throws -> (ChangeReviewReport, OpportunityReviewBinding) {
        let url = try resolveInput(request.reviewPath, projectRoot: root)
        let data = try Data(contentsOf: url)
        let review = try ReviewArtifactLoader.loadChangeReview(from: url)
        let binding = OpportunityReviewBinding(
            artifact: try artifactReference(url: url, data: data, projectRoot: root),
            base: portableBaseIdentity(review),
            candidate: portableCandidateIdentity(review),
            baseSnapshotSHA256: review.baseSnapshotSHA256,
            baseSourceSnapshotSHA256: review.baseSourceSnapshotSHA256,
            baseTopologySHA256: review.baseTopologySHA256,
            candidateSnapshotSHA256: review.candidateSnapshotSHA256,
            candidateSourceSnapshotSHA256: review.candidateSourceSnapshotSHA256,
            candidateTopologySHA256: review.candidateTopologySHA256,
            analysisConfigurationSHA256: review.analysisConfigurationSHA256,
            ruleRegistrySHA256: review.ruleRegistrySHA256,
            reviewPolicySHA256: review.reviewPolicySHA256,
            featureSpecificationSHA256: review.featureSpecificationSHA256,
            passed: review.passed
        )
        return (review, binding)
    }

    private func loadPlan(
        request: OpportunityObservationRequest,
        review: ChangeReviewReport,
        root: URL
    ) throws -> (TransformationPlan, OpportunityPlanBinding)? {
        guard let path = request.planPath else { return nil }
        let url = try resolveInput(path, projectRoot: root)
        let data = try Data(contentsOf: url)
        let plan: TransformationPlan = try OpportunityDocumentCodec.strictJSONDecode(from: url)
        try plan.validateContract()
        guard plan.sourceSnapshotSHA256 == review.baseSourceSnapshotSHA256,
              plan.topologySHA256 == review.baseTopologySHA256 else {
            throw OpportunityDocumentError.artifactMismatch(
                "plan source and topology identities do not match the review baseline"
            )
        }
        if let attempted = request.attemptedRecipe, attempted != plan.recipe {
            throw OpportunityDocumentError.artifactMismatch(
                "attempted recipe '\(attempted)' does not match plan recipe '\(plan.recipe)'"
            )
        }
        let canonicalHash = try TransformationEngine(registry: registry)
            .canonicalPlanSHA256(plan)
        let binding = OpportunityPlanBinding(
            artifact: try artifactReference(url: url, data: data, projectRoot: root),
            canonicalPlanSHA256: canonicalHash,
            recipe: plan.recipe,
            intentID: plan.intentID,
            intentSHA256: plan.intentSHA256,
            recipeRegistrySHA256: plan.recipeRegistrySHA256,
            sourceSnapshotSHA256: plan.sourceSnapshotSHA256,
            topologySHA256: plan.topologySHA256,
            assessment: plan.assessment,
            operationIDs: plan.operations.map(\.id).sorted(),
            affectedPaths: plan.operations.map(\.path).sorted(),
            affectedSymbols: Array(Set(plan.operations.flatMap(\.affectedSymbols))).sorted(),
            decisionIDs: plan.decisions.map(\.id).sorted(),
            approvalIDs: plan.approvals.map(\.id).sorted(),
            manualExtensionPoints: plan.manualExtensionPoints.sorted(),
            blockers: plan.blockers.sorted(),
            gaps: (plan.gaps ?? []).sorted { $0.id < $1.id },
            candidateContainsDeclaredOutputs: candidateContainsDeclaredOutputs(
                plan: plan,
                review: review
            )
        )
        return (plan, binding)
    }

    private func loadProof(
        path: String?,
        planValue: (TransformationPlan, OpportunityPlanBinding)?,
        review: ChangeReviewReport,
        root: URL
    ) throws -> OpportunityProofBinding? {
        guard let path else { return nil }
        guard let (plan, planBinding) = planValue else {
            throw OpportunityDocumentError.invalidDocument("proof requires a bound plan")
        }
        let url = try resolveInput(path, projectRoot: root)
        let data = try Data(contentsOf: url)
        let proof: TransformationProofBundle
        do {
            proof = try OpportunityDocumentCodec.strictJSONDecode(from: url)
        } catch {
            throw OpportunityDocumentError.invalidDocument(
                "proof cannot be decoded: \(error.localizedDescription)"
            )
        }
        try validate(
            proof: proof,
            plan: plan,
            canonicalPlanSHA256: planBinding.canonicalPlanSHA256
        )
        try validateProofSnapshot(proof, plan: plan, binding: planBinding, review: review)
        return OpportunityProofBinding(
            artifact: try artifactReference(url: url, data: data, projectRoot: root),
            planSHA256: proof.planSHA256,
            recipe: proof.recipe,
            intentID: proof.intentID,
            beforeSourceSnapshotSHA256: proof.beforeSourceSnapshotSHA256,
            afterSourceSnapshotSHA256: proof.afterSourceSnapshotSHA256,
            status: proof.status,
            checks: proof.checks.map {
                OpportunityProofCheck(name: $0.name, status: $0.status)
            },
            commandCount: proof.commands.count,
            appliedOperations: proof.appliedOperations.sorted(),
            matchesReviewCandidate: proof.afterSourceSnapshotSHA256 ==
                review.candidateSourceSnapshotSHA256
        )
    }

    private func validateProofSnapshot(
        _ proof: TransformationProofBundle,
        plan: TransformationPlan,
        binding: OpportunityPlanBinding,
        review: ChangeReviewReport
    ) throws {
        switch proof.status {
        case .passed:
            guard proof.afterSourceSnapshotSHA256 == review.candidateSourceSnapshotSHA256,
                  binding.candidateContainsDeclaredOutputs || plan.operations.isEmpty else {
                throw OpportunityDocumentError.artifactMismatch(
                    "passing proof outputs do not match the review candidate"
                )
            }
        case .failed:
            guard proof.afterSourceSnapshotSHA256 == review.baseSourceSnapshotSHA256 else {
                throw OpportunityDocumentError.artifactMismatch(
                    "failed proof after-source snapshot does not match the unchanged review baseline"
                )
            }
        case .skipped:
            throw OpportunityDocumentError.invalidDocument(
                "a transformation proof bundle cannot have an overall skipped status"
            )
        }
    }

    private func gapAndSuggestions(
        request: OpportunityObservationRequest,
        planValue: (TransformationPlan, OpportunityPlanBinding)?,
        proof: OpportunityProofBinding?
    ) throws -> (OpportunityGap, OpportunitySuggestions) {
        let attempted = request.attemptedRecipe ?? planValue?.1.recipe
        var considered = request.recipesConsidered
        if let attempted, !considered.contains(attempted) { considered.append(attempted) }
        let descriptor = attempted.flatMap { registry.descriptor(for: $0) }
        let descriptorSHA256 = try descriptor.map(OpportunityDocumentLoader.canonicalSHA256)
        let origin: OpportunityEvidenceOrigin = derivedCategory(
            plan: planValue?.0,
            proof: proof
        ) == request.category ? .engineDerived : .observerSupplied
        return (
            OpportunityGap(
                category: request.category,
                origin: origin,
                attemptedRecipe: attempted,
                attemptedRecipeInstalled: attempted.map { _ in descriptor != nil },
                attemptedRecipeDescriptorSHA256: descriptorSHA256,
                recipesConsidered: Array(Set(considered)).sorted(),
                rationale: request.rationale
            ),
            OpportunitySuggestions(
                recurrenceRationale: request.recurrenceRationale,
                semanticInputs: request.semanticInputs,
                candidateIntentFields: request.candidateIntentFields,
                stableOperations: request.stableOperations,
                verificationIdeas: request.verificationIdeas,
                refusalIdeas: request.refusalIdeas,
                possibleDestination: request.possibleDestination
            )
        )
    }

    private func changeIndex(
        review: ChangeReviewReport,
        projectRoot: URL,
        shouldPersistOverflow: Bool = true
    ) throws -> OpportunityChangeIndex {
        let allPaths = review.files.map { delta in
            OpportunityChangedPath(delta: delta, scope: scope(for: delta.path))
        }.sorted { ($0.path, $0.kind.rawValue) < ($1.path, $1.kind.rawValue) }
        let declarations = review.declarations.compactMap(OpportunityChangedDeclaration.init)
            .sorted { ($0.path, $0.line, $0.qualifiedName) < ($1.path, $1.line, $1.qualifiedName) }
        let productCount = allPaths.filter { $0.scope == .productChange }.count
        let governanceCount = allPaths.filter {
            $0.scope == .opportunityGovernanceChange
        }.count
        let operationalCount = allPaths.filter { $0.scope == .operationalArtifact }.count
        let needsOverflow = allPaths.count > OpportunityDocumentLimits.maximumIndexedPaths ||
            declarations.count > OpportunityDocumentLimits.maximumIndexedDeclarations
        let overflow: OpportunityArtifactReference?
        if needsOverflow {
            let payload = OpportunityChangeOverflow(
                schema: 1,
                format: "swiftassist-recipe-opportunity-change-overflow",
                paths: allPaths,
                declarations: declarations
            )
            if shouldPersistOverflow {
                overflow = try persistOverflow(payload, projectRoot: projectRoot)
            } else {
                let data = try OpportunityDocumentLoader.canonicalData(payload)
                let hash = SHA256Digest.hexDigest(data)
                overflow = OpportunityArtifactReference(
                    repositoryRelativePath: ".swiftassist/artifacts/opportunities/\(hash)",
                    contentSHA256: hash
                )
            }
        } else {
            overflow = nil
        }
        return OpportunityChangeIndex(
            productPathCount: productCount,
            governancePathCount: governanceCount,
            operationalArtifactCount: operationalCount,
            declarationCount: declarations.count,
            reviewFindingCount: review.findings.count,
            paths: Array(allPaths.prefix(OpportunityDocumentLimits.maximumIndexedPaths)),
            declarations: Array(
                declarations.prefix(OpportunityDocumentLimits.maximumIndexedDeclarations)
            ),
            reviewMetrics: review.metrics,
            overflow: overflow
        )
    }

    private func persistOverflow<T: Encodable>(
        _ value: T,
        projectRoot: URL
    ) throws -> OpportunityArtifactReference {
        let data = try OpportunityDocumentLoader.canonicalData(value)
        let hash = SHA256Digest.hexDigest(data)
        let relative = ".swiftassist/artifacts/opportunities/\(hash)"
        let url = projectRoot.appendingPathComponent(relative)
        try OpportunityPathSecurity.writeImmutableData(
            data,
            to: url,
            projectRoot: projectRoot
        )
        return OpportunityArtifactReference(
            repositoryRelativePath: relative,
            contentSHA256: hash
        )
    }

    private func derivedCategory(
        plan: TransformationPlan?,
        proof: OpportunityProofBinding?
    ) -> OpportunityGapCategory? {
        if proof?.status == .failed { return .verificationFailure }
        guard let plan else { return nil }
        return OpportunityGapCategory.engineDerived(
            gaps: plan.gapPackets,
            assessment: plan.assessment,
            hasManualExtension: !plan.manualExtensionPoints.isEmpty
        )
    }

    private func candidateContainsDeclaredOutputs(
        plan: TransformationPlan,
        review: ChangeReviewReport
    ) -> Bool {
        let byPath = Dictionary(uniqueKeysWithValues: review.files.map { ($0.path, $0) })
        return plan.operations.allSatisfy { operation in
            guard let delta = byPath[operation.path] else { return false }
            switch operation.kind {
            case .create, .replace:
                return delta.afterSHA256 == operation.outputSHA256
            case .delete:
                return delta.afterSHA256 == nil &&
                    (delta.kind == .removed || delta.kind == .moved)
            }
        }
    }

    private func validate(
        proof: TransformationProofBundle,
        plan: TransformationPlan,
        canonicalPlanSHA256: String
    ) throws {
        guard proof.schemaVersion == 1,
              proof.format == "swiftassist-transformation-proof" else {
            throw OpportunityDocumentError.unsupportedSchema(
                "expected swiftassist-transformation-proof schema 1"
            )
        }
        guard proof.planSHA256 == canonicalPlanSHA256,
              proof.recipe == plan.recipe,
              proof.intentID == plan.intentID,
              proof.beforeSourceSnapshotSHA256 == plan.sourceSnapshotSHA256 else {
            throw OpportunityDocumentError.artifactMismatch(
                "proof does not match the canonical plan, recipe, intent, or source snapshot"
            )
        }
        let hashes = [
            proof.planSHA256,
            proof.beforeSourceSnapshotSHA256,
            proof.afterSourceSnapshotSHA256,
        ] + proof.commands.map(\.outputSHA256)
        guard hashes.allSatisfy(SHA256Digest.isCanonicalHexDigest) else {
            throw OpportunityDocumentError.invalidDocument(
                "proof contains a non-canonical SHA-256 value"
            )
        }
        guard proof.appliedOperations.allSatisfy(Set(plan.operations.map(\.id)).contains) else {
            throw OpportunityDocumentError.artifactMismatch(
                "proof names an operation absent from the plan"
            )
        }
        guard Set(proof.appliedOperations).count == proof.appliedOperations.count,
              Set(proof.checks.map(\.name)).count == proof.checks.count else {
            throw OpportunityDocumentError.invalidDocument(
                "proof contains duplicate applied operations or check names"
            )
        }
        guard Set(plan.approvals.map(\.id)).isSubset(of: Set(proof.approved.keys)) else {
            throw OpportunityDocumentError.artifactMismatch(
                "proof omits required plan approval provenance"
            )
        }
        if proof.status == .passed {
            guard !proof.checks.contains(where: { $0.status == .failed }),
                  Set(proof.appliedOperations) == Set(plan.operations.map(\.id)) else {
                throw OpportunityDocumentError.artifactMismatch(
                    "passing proof status is inconsistent with its checks or applied operations"
                )
            }
        } else if proof.status == .failed {
            guard proof.checks.contains(where: { $0.status == .failed }),
                  proof.appliedOperations.isEmpty,
                  proof.afterSourceSnapshotSHA256 == proof.beforeSourceSnapshotSHA256 else {
                throw OpportunityDocumentError.artifactMismatch(
                    "failed proof status is inconsistent with its checks, publication state, or source snapshot"
                )
            }
        }
    }

    private func artifactReference(
        url: URL,
        data: Data,
        projectRoot: URL
    ) throws -> OpportunityArtifactReference {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw OpportunityDocumentError.artifactUnavailable(url.path)
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let relative: String
        if resolved.path.hasPrefix(root.path + "/") {
            let candidate = WorkspaceLoader.relativePath(resolved, from: root)
            try validateRelative(candidate)
            relative = candidate
        } else {
            guard data.count <= 32_000_000 else {
                throw OpportunityDocumentError.invalidDocument(
                    "external evidence exceeds the 32 MB content-addressed import limit"
                )
            }
            let hash = SHA256Digest.hexDigest(data)
            relative = ".swiftassist/artifacts/opportunities/\(hash)"
            try OpportunityPathSecurity.writeImmutableData(
                data,
                to: root.appendingPathComponent(relative),
                projectRoot: root
            )
        }
        return OpportunityArtifactReference(
            repositoryRelativePath: relative,
            contentSHA256: SHA256Digest.hexDigest(data)
        )
    }

    private func resolveInput(_ path: String, projectRoot: URL) throws -> URL {
        let url = URL(fileURLWithPath: path, relativeTo: projectRoot).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw OpportunityDocumentError.artifactUnavailable(path)
        }
        return url
    }

    private func validateRelative(_ path: String) throws {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else {
            throw OpportunityDocumentError.unsafePath(path)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw OpportunityDocumentError.unsafePath(path)
        }
    }

    private func portableBaseIdentity(_ review: ChangeReviewReport) -> String {
        let baseURL = URL(fileURLWithPath: review.base)
        if baseURL.path == review.base, review.base.hasPrefix("/") {
            return "snapshot:\(review.baseSnapshotSHA256)"
        }
        return review.base
    }

    private func portableCandidateIdentity(_ review: ChangeReviewReport) -> String {
        let candidateURL = URL(fileURLWithPath: review.candidate)
        if candidateURL.path == review.candidate, review.candidate.hasPrefix("/") {
            return "snapshot:\(review.candidateSnapshotSHA256)"
        }
        return review.candidate
    }

    private func scope(for path: String) -> OpportunityChangeScope {
        if path.hasPrefix(".swiftassist/artifacts/") ||
            path.hasPrefix(".swiftassist/runs/") ||
            path.hasPrefix(".swiftassist/reviews/") ||
            path.hasPrefix(".strictswift/artifacts/") ||
            path.hasPrefix(".strictswift/runs/") ||
            path.hasPrefix(".strictswift/reviews/") {
            return .operationalArtifact
        }
        if path.hasPrefix(".swiftassist/") || path.hasPrefix(".strictswift/") {
            return .opportunityGovernanceChange
        }
        return .productChange
    }
}
