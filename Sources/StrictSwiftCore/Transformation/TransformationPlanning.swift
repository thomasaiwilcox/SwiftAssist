import Foundation

private struct TransformationPlanEvaluation {
    let budgets: ArchitectureBudgets
    let metrics: TransformationMetrics
    let blockers: [String]
    let gaps: [TransformationGap]
    let assessment: TransformationAssessment
    let shouldOmitOperations: Bool
}

struct TransformationPlanner {
    let registry: TransformationRegistry

    func makePlan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy,
        contentStore: TransformationContentStore
    ) throws -> TransformationPlan {
        let recipe = try recipe(for: intent.recipe)
        let descriptor = recipe.descriptor
        try validatePlanningIntent(intent, descriptor: descriptor)
        if let blocked = try missingCapabilityPlan(
            intent: intent, snapshot: snapshot, descriptor: descriptor, policy: policy
        ) { return blocked }
        let draft = try recipe.plan(
            intent: intent,
            snapshot: snapshot,
            configuration: configuration,
            policy: policy
        )
        let evaluation = try evaluatePlanDraft(
            intent: intent,
            draft: draft,
            descriptor: descriptor,
            snapshot: snapshot,
            configuration: configuration,
            policy: policy
        )
        let operations = try materializeOperations(
            draft.operations,
            descriptor: descriptor,
            contentStore: contentStore,
            omit: evaluation.shouldOmitOperations
        )
        return TransformationPlan(
            toolVersion: TransformationEngine.toolVersion,
            recipe: descriptor.versionedID,
            recipeRegistrySHA256: registry.fingerprint,
            intentID: intent.id,
            intentSHA256: intent.sha256,
            projectRootSHA256: SHA256Digest.hexDigest(snapshot.projectRoot.path),
            sourceSnapshotSHA256: snapshot.sourceSnapshotSHA256,
            topologySHA256: snapshot.topologySHA256,
            sources: snapshot.sources,
            assessment: evaluation.assessment,
            changeContract: descriptor.verificationContract.changeContract,
            verificationContract: descriptor.verificationContract,
            ownership: draft.ownership,
            operations: operations,
            decisions: draft.decisions,
            approvals: evaluation.shouldOmitOperations ? [] : draft.approvals,
            manualExtensionPoints: draft.manualExtensionPoints,
            warnings: draft.warnings,
            blockers: evaluation.blockers,
            gaps: evaluation.gaps,
            budgets: evaluation.budgets,
            metrics: evaluation.metrics
        )
    }

    private func validatePlanningIntent(
        _ intent: TransformationIntent,
        descriptor: TransformationDescriptor
    ) throws {
        try descriptor.intentSchema.validate(intent)
        if let ownership = intent.ownership,
           !descriptor.supportedOwnershipModes.contains(ownership) {
            throw TransformationError.invalidIntent(
                "ownership '\(ownership.rawValue)' is unsupported by \(descriptor.versionedID)"
            )
        }
    }

    private func missingCapabilityPlan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        descriptor: TransformationDescriptor,
        policy: TransformationPolicy
    ) throws -> TransformationPlan? {
        let missing = descriptor.requiredPlanningCapabilities.filter { capability in
            snapshot.capability(capability)?.availability != .available
        }.sorted { $0.rawValue < $1.rawValue }
        guard !missing.isEmpty else { return nil }
        let reasons = missing.map { capability in
            snapshot.capability(capability)?.detail ?? "Capability \(capability.rawValue) is missing."
        }
        let gaps = zip(missing, reasons).map { capability, reason in
            gap(
                category: .missingPlanningCapability,
                source: .engine,
                summary: reason,
                potentiallyRecipeAddressable: false,
                missingEvidence: [capability.rawValue],
                recommendedAction: .updateRepositoryDeclaration
            )
        }
        return emptyBlockedPlan(
            intent: intent,
            snapshot: snapshot,
            descriptor: descriptor,
            policy: policy,
            blockers: reasons,
            gaps: gaps
        )
    }

    private func evaluatePlanDraft(
        intent: TransformationIntent,
        draft: TransformationDraft,
        descriptor: TransformationDescriptor,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationPlanEvaluation {
        let budgets = intersect(descriptor.architectureBudgets, policy.budgets)
        let metrics = metrics(for: draft, intent: intent, snapshot: snapshot)
        var blockers = draft.blockers
        var gaps = recipeGaps(draft)
        if let verification = missingVerification(descriptor: descriptor, draft: draft) {
            blockers.append(verification.summary)
            gaps.append(verification.gap)
        }
        let budgetFailures = budgetBlockers(metrics: metrics, budgets: budgets)
        blockers.append(contentsOf: budgetFailures)
        gaps.append(contentsOf: budgetFailures.map { summary in
            gap(
                category: .architectureBudgetExceeded,
                source: .policy,
                summary: summary,
                potentiallyRecipeAddressable: false,
                recommendedAction: .reviewRecipe
            )
        })
        let authorityFailures = try operationAuthorityBlockers(
            draft: draft,
            descriptor: descriptor,
            snapshot: snapshot,
            configuration: configuration,
            policy: policy
        )
        blockers.append(contentsOf: authorityFailures)
        gaps.append(contentsOf: authorityGaps(authorityFailures, operations: draft.operations))
        let omit = shouldOmitOperations(draft: draft, blockers: blockers)
        return TransformationPlanEvaluation(
            budgets: budgets,
            metrics: metrics,
            blockers: blockers,
            gaps: try uniqueGaps(gaps),
            assessment: planAssessment(draft: draft, blockers: blockers),
            shouldOmitOperations: omit
        )
    }

    private func recipeGaps(_ draft: TransformationDraft) -> [TransformationGap] {
        var gaps = draft.gaps
        gaps += draft.decisions.map { decision in
            gap(
                category: .decisionRequired,
                source: .recipe,
                summary: decision.prompt,
                potentiallyRecipeAddressable: false,
                relatedDecisionIDs: [decision.id],
                recommendedAction: .provideDecision
            )
        }
        gaps += draft.manualExtensionPoints.map { point in
            gap(
                category: .manualExtension,
                source: .recipe,
                summary: point,
                potentiallyRecipeAddressable: true,
                recommendedAction: .recordOpportunity
            )
        }
        let explicitlyTypedBlockers = Set(draft.gaps.map(\.summary))
        gaps += draft.blockers.filter { !explicitlyTypedBlockers.contains($0) }.map { summary in
            gap(
                category: draft.assessment == .protected ? .protectedSource : .blockedPlan,
                source: .recipe,
                summary: summary,
                potentiallyRecipeAddressable: draft.assessment != .protected,
                recommendedAction: draft.assessment == .protected ? .none : .recordOpportunity
            )
        }
        return gaps
    }

    private func missingVerification(
        descriptor: TransformationDescriptor,
        draft: TransformationDraft
    ) -> (summary: String, gap: TransformationGap)? {
        guard [.migration, .refactor].contains(descriptor.verificationContract.changeContract),
              !draft.operations.isEmpty,
              descriptor.verificationContract.recipeVerifier == nil else { return nil }
        let summary = "\(descriptor.versionedID) cannot emit \(descriptor.verificationContract.changeContract.rawValue) operations without a bound recipe verifier."
        return (
            summary,
            gap(
                category: .verificationUnavailable,
                source: .verifier,
                summary: summary,
                potentiallyRecipeAddressable: true,
                recommendedAction: .reviewRecipe
            )
        )
    }

    private func authorityGaps(
        _ failures: [String],
        operations: [TransformationDraftOperation]
    ) -> [TransformationGap] {
        failures.map { summary in
            gap(
                category: summary.contains("outside admitted roots") ||
                    summary.contains("protected by repository") ? .protectedSource : .unsupportedSourceShape,
                source: .policy,
                summary: summary,
                potentiallyRecipeAddressable: false,
                relatedPaths: operations.filter { summary.contains("'\($0.path)'") }.map(\.path),
                recommendedAction: .reviewRecipe
            )
        }
    }

    private func shouldOmitOperations(
        draft: TransformationDraft,
        blockers: [String]
    ) -> Bool {
        !draft.decisions.isEmpty || !blockers.isEmpty ||
            draft.assessment == .protected || draft.assessment == .blocked ||
            draft.assessment == .decisionsRequired
    }

    private func planAssessment(
        draft: TransformationDraft,
        blockers: [String]
    ) -> TransformationAssessment {
        if !draft.decisions.isEmpty { return .decisionsRequired }
        if !blockers.isEmpty { return draft.assessment == .protected ? .protected : .blocked }
        return draft.assessment
    }

    private func materializeOperations(
        _ draftOperations: [TransformationDraftOperation],
        descriptor: TransformationDescriptor,
        contentStore: TransformationContentStore,
        omit: Bool
    ) throws -> [TransformationOperation] {
        guard !omit else { return [] }
        return try draftOperations.map { operation in
            let outputHash = try operation.newContent.map { try contentStore.writeBlob($0) }
            return try materializedOperation(operation, descriptor: descriptor, outputHash: outputHash)
        }.sorted { $0.id < $1.id }
    }

    private func recreateOperations(
        _ draftOperations: [TransformationDraftOperation],
        descriptor: TransformationDescriptor,
        omit: Bool
    ) throws -> [TransformationOperation] {
        guard !omit else { return [] }
        return try draftOperations.map { operation in
            let outputHash = operation.newContent.map(SHA256Digest.hexDigest)
            return try materializedOperation(operation, descriptor: descriptor, outputHash: outputHash)
        }.sorted { $0.id < $1.id }
    }

    private func materializedOperation(
        _ operation: TransformationDraftOperation,
        descriptor: TransformationDescriptor,
        outputHash: String?
    ) throws -> TransformationOperation {
        try TransformationPathValidator.validate(operation.path)
        return TransformationOperation(
            id: SyntaxRecipeSupport.operationID(
                recipe: descriptor.versionedID,
                kind: operation.kind,
                path: operation.path
            ),
            kind: operation.kind,
            path: operation.path,
            expectedSHA256: operation.expectedSHA256,
            outputSHA256: outputHash,
            blobSHA256: outputHash,
            affectedSymbols: operation.affectedSymbols
        )
    }

    private func emptyBlockedPlan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        descriptor: TransformationDescriptor,
        policy: TransformationPolicy,
        blockers: [String],
        gaps: [TransformationGap]
    ) -> TransformationPlan {
        TransformationPlan(
            toolVersion: TransformationEngine.toolVersion,
            recipe: descriptor.versionedID,
            recipeRegistrySHA256: registry.fingerprint,
            intentID: intent.id,
            intentSHA256: intent.sha256,
            projectRootSHA256: SHA256Digest.hexDigest(snapshot.projectRoot.path),
            sourceSnapshotSHA256: snapshot.sourceSnapshotSHA256,
            topologySHA256: snapshot.topologySHA256,
            sources: snapshot.sources,
            assessment: .blocked,
            changeContract: descriptor.verificationContract.changeContract,
            verificationContract: descriptor.verificationContract,
            ownership: intent.ownership ?? descriptor.supportedOwnershipModes.sorted { $0.rawValue < $1.rawValue }.first ?? .inPlace,
            operations: [],
            decisions: [],
            approvals: [],
            manualExtensionPoints: [],
            warnings: [],
            blockers: blockers,
            gaps: gaps,
            budgets: intersect(descriptor.architectureBudgets, policy.budgets),
            metrics: TransformationMetrics(
                filesCreated: 0,
                filesReplaced: 0,
                filesDeleted: 0,
                generatedLines: 0,
                generatedBytes: 0,
                typesIntroduced: 0,
                protocolsIntroduced: 0,
                intentBytes: intent.canonicalData.count
            )
        )
    }

    private func gap(
        category: TransformationGapCategory,
        source: TransformationGapSource,
        summary: String,
        potentiallyRecipeAddressable: Bool,
        relatedDecisionIDs: [String] = [],
        relatedPaths: [String] = [],
        missingEvidence: [String] = [],
        recommendedAction: TransformationGapRecommendedAction
    ) -> TransformationGap {
        let identity = [
            category.rawValue, source.rawValue, summary,
            potentiallyRecipeAddressable ? "addressable" : "not-addressable",
            relatedDecisionIDs.sorted().joined(separator: ","),
            relatedPaths.sorted().joined(separator: ","),
            missingEvidence.sorted().joined(separator: ","),
            recommendedAction.rawValue,
        ].joined(separator: "|")
        return TransformationGap(
            id: "gap-\(SHA256Digest.hexDigest(identity).prefix(24))",
            category: category,
            source: source,
            summary: summary,
            potentiallyRecipeAddressable: potentiallyRecipeAddressable,
            relatedDecisionIDs: relatedDecisionIDs,
            relatedPaths: relatedPaths,
            missingEvidence: missingEvidence,
            recommendedAction: recommendedAction
        )
    }

    private func uniqueGaps(_ values: [TransformationGap]) throws -> [TransformationGap] {
        var byID: [String: TransformationGap] = [:]
        for value in values {
            if let existing = byID[value.id], existing != value {
                throw TransformationError.invalidPlan(
                    "gap ID '\(value.id)' has conflicting meanings"
                )
            }
            byID[value.id] = value
        }
        return byID.values.sorted { $0.id < $1.id }
    }

    func recipe(for versionedID: String) throws -> any TransformationRecipe {
        if let recipe = registry.recipe(for: versionedID) { return recipe }
        let id = versionedID.split(separator: "@").first.map(String.init) ?? versionedID
        if registry.descriptors.contains(where: { $0.id == id }) {
            throw TransformationError.unsupportedRecipeVersion(versionedID)
        }
        throw TransformationError.unknownRecipe(versionedID)
    }

    func descriptor(for versionedID: String) throws -> TransformationDescriptor {
        guard let descriptor = registry.descriptor(for: versionedID) else {
            throw TransformationError.unknownRecipe(versionedID)
        }
        return descriptor
    }

    private func metrics(
        for draft: TransformationDraft,
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot
    ) -> TransformationMetrics {
        let sourceByPath = Dictionary(uniqueKeysWithValues: snapshot.sourceFiles.map {
            (WorkspaceLoader.relativePath($0.url, from: snapshot.projectRoot), $0.source())
        })
        var generatedLines = 0
        var generatedBytes = 0
        for operation in draft.operations {
            guard let content = operation.newContent else { continue }
            if operation.kind == .replace, let old = sourceByPath[operation.path] {
                generatedLines += abs(content.split(separator: "\n", omittingEmptySubsequences: false).count - old.split(separator: "\n", omittingEmptySubsequences: false).count)
                generatedBytes += abs(content.utf8.count - old.utf8.count)
            } else {
                generatedLines += content.split(separator: "\n", omittingEmptySubsequences: false).count
                generatedBytes += content.utf8.count
            }
        }
        return TransformationMetrics(
            filesCreated: draft.operations.filter { $0.kind == .create }.count,
            filesReplaced: draft.operations.filter { $0.kind == .replace }.count,
            filesDeleted: draft.operations.filter { $0.kind == .delete }.count,
            generatedLines: generatedLines,
            generatedBytes: generatedBytes,
            typesIntroduced: draft.introducedTypes,
            protocolsIntroduced: draft.introducedProtocols,
            intentBytes: intent.canonicalData.count
        )
    }

    private func intersect(_ lhs: ArchitectureBudgets, _ rhs: ArchitectureBudgets) -> ArchitectureBudgets {
        ArchitectureBudgets(
            maximumFilesCreated: min(lhs.maximumFilesCreated, rhs.maximumFilesCreated),
            maximumTypesIntroduced: min(lhs.maximumTypesIntroduced, rhs.maximumTypesIntroduced),
            maximumProtocolsIntroduced: min(lhs.maximumProtocolsIntroduced, rhs.maximumProtocolsIntroduced),
            maximumGeneratedLines: min(lhs.maximumGeneratedLines, rhs.maximumGeneratedLines),
            maximumGeneratedBytes: min(lhs.maximumGeneratedBytes, rhs.maximumGeneratedBytes),
            maximumPublicAPIGrowth: min(lhs.maximumPublicAPIGrowth, rhs.maximumPublicAPIGrowth)
        )
    }

    private func budgetBlockers(metrics: TransformationMetrics, budgets: ArchitectureBudgets) -> [String] {
        var blockers: [String] = []
        if metrics.filesCreated > budgets.maximumFilesCreated {
            blockers.append(
                "Creates \(metrics.filesCreated) files; budget permits \(budgets.maximumFilesCreated)."
            )
        }
        if metrics.typesIntroduced > budgets.maximumTypesIntroduced {
            blockers.append(
                "Introduces \(metrics.typesIntroduced) types; budget permits \(budgets.maximumTypesIntroduced)."
            )
        }
        if metrics.protocolsIntroduced > budgets.maximumProtocolsIntroduced {
            blockers.append(
                "Introduces \(metrics.protocolsIntroduced) protocols; " +
                    "budget permits \(budgets.maximumProtocolsIntroduced)."
            )
        }
        if metrics.generatedLines > budgets.maximumGeneratedLines {
            blockers.append(
                "Generates \(metrics.generatedLines) lines; budget permits \(budgets.maximumGeneratedLines)."
            )
        }
        if metrics.generatedBytes > budgets.maximumGeneratedBytes {
            blockers.append(
                "Generates \(metrics.generatedBytes) bytes; budget permits \(budgets.maximumGeneratedBytes)."
            )
        }
        return blockers
    }

    private func operationAuthorityBlockers(
        draft: TransformationDraft,
        descriptor: TransformationDescriptor,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> [String] {
        var blockers: [String] = []
        let sourcesByPath = Dictionary(uniqueKeysWithValues: snapshot.sources.map { ($0.path, $0) })
        let classifier = SourceRoleClassifier(
            projectRoot: snapshot.projectRoot,
            mappings: configuration.advanced.scopeSettings.roleMappings
        )
        let managedRoots = descriptor.managedOutputRoots.isEmpty
            ? [policy.managedRoot]
            : descriptor.managedOutputRoots
        for operation in draft.operations {
            try TransformationPathValidator.validate(operation.path)
            if policy.isProtected(operation.path) {
                blockers.append(
                    "Operation '\(operation.path)' is protected by repository transformation policy."
                )
            }
            let role: SourceRole
            if let source = sourcesByPath[operation.path] {
                role = source.sourceRole
            } else {
                let url = snapshot.projectRoot.appendingPathComponent(operation.path)
                role = try classifier.classify(url).role
            }
            if !descriptor.supportedSourceRoles.contains(role) {
                blockers.append(
                    "Operation '\(operation.path)' has source role '\(role.rawValue)', which \(descriptor.versionedID) does not support."
                )
            }
            if draft.ownership == .managed,
               operation.kind != .delete,
               !managedRoots.contains(where: { Self.path(operation.path, isWithin: $0) }) {
                blockers.append(
                    "Managed operation '\(operation.path)' is outside admitted roots: \(managedRoots.sorted().joined(separator: ", "))."
                )
            }
        }
        return blockers.sorted()
    }

    private static func path(_ path: String, isWithin root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    func validateFreshPlan(
        savedPlan: TransformationPlan,
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws {
        let recipe = try recipe(for: savedPlan.recipe)
        let descriptor = recipe.descriptor
        try validatePlanningIntent(intent, descriptor: descriptor)
        let draft = try recipe.plan(
            intent: intent,
            snapshot: snapshot,
            configuration: configuration,
            policy: policy
        )
        let evaluation = try evaluatePlanDraft(
            intent: intent,
            draft: draft,
            descriptor: descriptor,
            snapshot: snapshot,
            configuration: configuration,
            policy: policy
        )
        let operations = try recreateOperations(
            draft.operations,
            descriptor: descriptor,
            omit: evaluation.shouldOmitOperations
        )
        let approvals = evaluation.shouldOmitOperations ? [] : draft.approvals.sorted { $0.id < $1.id }
        guard savedPlan.sources == snapshot.sources.sorted(by: { $0.path < $1.path }),
              savedPlan.assessment == evaluation.assessment,
              savedPlan.changeContract == descriptor.verificationContract.changeContract,
              savedPlan.schema < TransformationPlan.currentSchema ||
                savedPlan.verificationContract == descriptor.verificationContract,
              savedPlan.ownership == draft.ownership,
              savedPlan.operations == operations,
              savedPlan.decisions == draft.decisions.sorted(by: { $0.id < $1.id }),
              savedPlan.approvals == approvals,
              savedPlan.manualExtensionPoints == draft.manualExtensionPoints.sorted(),
              savedPlan.warnings == draft.warnings.sorted(),
              savedPlan.blockers == evaluation.blockers.sorted(),
              savedPlan.schema < TransformationPlan.currentSchema ||
                savedPlan.gapPackets == evaluation.gaps,
              savedPlan.budgets == evaluation.budgets,
              savedPlan.metrics == evaluation.metrics else {
            throw TransformationError.invalidPlan(
                "saved plan authority does not match a fresh deterministic planning pass"
            )
        }
    }
}
