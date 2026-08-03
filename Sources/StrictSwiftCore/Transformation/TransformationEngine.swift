import Foundation
import SwiftParser
import SwiftSyntax

private struct TransformationApplicationPreparation {
    let root: URL
    let plan: TransformationPlan
    let planHash: String
    let store: TransformationContentStore
    let intent: TransformationIntent
    let configuration: Configuration
    let policy: TransformationPolicy
    let snapshot: WorkspaceSnapshot
}

private struct TransformationCampaignProgress {
    var checks: [TransformationCheck]
    var commands: [TransformationCommandRecord]
    let baselineOutputs: [String: String]
    let hashesBefore: [String: String]
    var failed: Bool
}

private struct TransformationPlanEvaluation {
    let budgets: ArchitectureBudgets
    let metrics: TransformationMetrics
    let blockers: [String]
    let gaps: [TransformationGap]
    let assessment: TransformationAssessment
    let shouldOmitOperations: Bool
}

public struct TransformationEngine: Sendable {
    public static let toolVersion = SwiftAssistVersion.current
    public let registry: TransformationRegistry

    public init(registry: TransformationRegistry = .builtIn) {
        self.registry = registry
    }

    @discardableResult
    public func plan(
        intentURL: URL,
        projectRoot: URL,
        outputPlanURL: URL,
        paths: [URL] = []
    ) async throws -> (TransformationPlan, TransformationPlanSummary) {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let intent = try TransformationIntent.load(from: intentURL)
        let configuration = try Configuration.discoverAndLoad(in: root)
        let policy = try TransformationPolicy.discoverAndLoad(in: root)
        let snapshot = try await WorkspaceLoader().load(
            paths: paths,
            projectRoot: root,
            configuration: configuration
        )
        let store = TransformationContentStore(planURL: outputPlanURL)
        try store.prepare()
        try store.writeIntent(intent)
        let plan = try makePlan(
            intent: intent,
            snapshot: snapshot,
            configuration: configuration,
            policy: policy,
            contentStore: store
        )
        try writePlan(plan, to: outputPlanURL)
        return (plan, try summary(for: plan, planURL: outputPlanURL))
    }

    public func summary(for plan: TransformationPlan, planURL: URL) throws -> TransformationPlanSummary {
        let hash = try canonicalPlanSHA256(plan)
        return TransformationPlanSummary(
            status: plan.assessment,
            planSHA256: hash,
            recipe: plan.recipe,
            intentID: plan.intentID,
            operationCount: plan.operations.count,
            changedFiles: plan.operations.map(\.path).sorted(),
            affectedSymbols: Array(Set(plan.operations.flatMap(\.affectedSymbols))).sorted(),
            decisions: plan.decisions,
            approvals: plan.approvals,
            manualExtensionPoints: plan.manualExtensionPoints,
            blockers: plan.blockers,
            gaps: plan.gaps ?? [],
            metrics: plan.metrics,
            planArtifact: planURL.standardizedFileURL.path
        )
    }

    public func explain(identifier: String, in plan: TransformationPlan) -> String? {
        if let decision = plan.decisions.first(where: { $0.id == identifier }) {
            return "Decision \(decision.id)\n\(decision.prompt)\nAllowed: \(decision.allowedValues.joined(separator: ", "))\nImpact: \(decision.impact)"
        }
        if let approval = plan.approvals.first(where: { $0.id == identifier }) {
            return "Approval \(approval.id)\n\(approval.reason)"
        }
        if let operation = plan.operations.first(where: { $0.id == identifier }) {
            return "Operation \(operation.id)\n\(operation.kind.rawValue) \(operation.path)\nOutput: \(operation.outputSHA256 ?? "none")\nSymbols: \(operation.affectedSymbols.joined(separator: ", "))"
        }
        if let gap = (plan.gaps ?? []).first(where: { $0.id == identifier }) {
            return "Gap \(gap.id)\n\(gap.category.rawValue) from \(gap.source.rawValue)\n\(gap.summary)\nRecommended action: \(gap.recommendedAction.rawValue)"
        }
        return nil
    }

    public func verifyAndApply(
        planURL: URL,
        projectRoot: URL,
        approvals: Set<String>,
        approvalProvenance: [String: String],
        allowNetworkPackageResolution: Bool = false,
        swiftAssistExecutable: URL? = nil
    ) async throws -> TransformationProofBundle {
        let preparation = try await prepareApplication(
            planURL: planURL,
            projectRoot: projectRoot,
            approvals: approvals,
            approvalProvenance: approvalProvenance
        )
        if preparation.plan.operations.isEmpty {
            return satisfiedProof(preparation, approvals: approvalProvenance)
        }
        return try await runCampaign(
            preparation,
            approvals: approvalProvenance,
            allowNetwork: allowNetworkPackageResolution,
            swiftAssistExecutable: swiftAssistExecutable
        )
    }

    private func prepareApplication(
        planURL: URL,
        projectRoot: URL,
        approvals: Set<String>,
        approvalProvenance: [String: String]
    ) async throws -> TransformationApplicationPreparation {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let plan = try Self.readPlan(from: planURL)
        try plan.validateContract()
        guard plan.recipeRegistrySHA256 == registry.fingerprint else { throw TransformationError.staleRegistry }
        let store = TransformationContentStore(planURL: planURL)
        let intent = try store.readIntent()
        guard intent.sha256 == plan.intentSHA256, intent.id == plan.intentID,
              intent.recipe == plan.recipe else {
            throw TransformationError.invalidPlan("intent.json is not bound to this plan")
        }
        guard SHA256Digest.hexDigest(root.path) == plan.projectRootSHA256 else {
            throw TransformationError.invalidPlan("plan belongs to a different project root")
        }
        guard plan.decisions.isEmpty else { throw TransformationError.decisionsRequired(plan.decisions.map(\.id)) }
        guard plan.blockers.isEmpty,
              plan.assessment != .blocked,
              plan.assessment != .protected,
              plan.assessment != .decisionsRequired else {
            throw TransformationError.blocked(plan.blockers)
        }
        let missing = Set(plan.approvals.map(\.id)).subtracting(approvals)
        guard missing.isEmpty else { throw TransformationError.approvalRequired(Array(missing)) }
        for hash in plan.operations.compactMap(\.blobSHA256) {
            _ = try store.readBlob(hash)
        }
        let configuration = try Configuration.discoverAndLoad(in: root)
        let policy = try TransformationPolicy.discoverAndLoad(in: root)
        let snapshot = try await WorkspaceLoader().load(projectRoot: root, configuration: configuration)
        guard snapshot.sourceSnapshotSHA256 == plan.sourceSnapshotSHA256,
              snapshot.topologySHA256 == plan.topologySHA256 else { throw TransformationError.staleWorkspace }
        try validateFreshPlan(savedPlan: plan, intent: intent, snapshot: snapshot, configuration: configuration, policy: policy)
        let missingProvenance = plan.approvals.map(\.id).filter {
            approvalProvenance[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
        }
        guard missingProvenance.isEmpty else { throw TransformationError.approvalRequired(missingProvenance) }
        return TransformationApplicationPreparation(
            root: root, plan: plan, planHash: try canonicalPlanSHA256(plan), store: store,
            intent: intent, configuration: configuration, policy: policy, snapshot: snapshot
        )
    }

    private func satisfiedProof(
        _ preparation: TransformationApplicationPreparation,
        approvals: [String: String]
    ) -> TransformationProofBundle {
        let check = TransformationCheck(name: "idempotence", status: .passed, detail: "Intent is already satisfied; no publication is necessary.")
        return proof(preparation, approvals: approvals, checks: [bindingCheck(), check], commands: [], applied: [], afterHash: preparation.snapshot.sourceSnapshotSHA256)
    }

    private func runCampaign(
        _ preparation: TransformationApplicationPreparation,
        approvals: [String: String],
        allowNetwork: Bool,
        swiftAssistExecutable: URL?
    ) async throws -> TransformationProofBundle {
        let shadow = try VerificationWorkspace.create(projectRoot: preparation.root)
        defer { shadow.cleanup() }
        let descriptor = try descriptor(for: preparation.plan.recipe)
        try validateEmbeddedContract(preparation.plan, descriptor: descriptor)
        let scratch = shadow.container.appendingPathComponent("swiftassist-scratch")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        var progress = try baselineProgress(preparation, shadow: shadow, descriptor: descriptor, scratch: scratch, allowNetwork: allowNetwork, executable: swiftAssistExecutable)
        if progress.failed { return failed(preparation, approvals: approvals, progress: progress) }
        progress = try renderProgress(preparation, shadow: shadow, descriptor: descriptor, progress: progress)
        if progress.failed { return failed(preparation, approvals: approvals, progress: progress) }
        progress = try await semanticProgress(preparation, shadow: shadow, descriptor: descriptor, progress: progress)
        if progress.failed { return failed(preparation, approvals: approvals, progress: progress) }
        progress = try postProgress(preparation, shadow: shadow, descriptor: descriptor, scratch: scratch, allowNetwork: allowNetwork, executable: swiftAssistExecutable, progress: progress)
        if progress.failed { return failed(preparation, approvals: approvals, progress: progress) }
        return try await publish(preparation, approvals: approvals, progress: progress)
    }

    private func baselineProgress(
        _ preparation: TransformationApplicationPreparation,
        shadow: VerificationWorkspace,
        descriptor: TransformationDescriptor,
        scratch: URL,
        allowNetwork: Bool,
        executable: URL?
    ) throws -> TransformationCampaignProgress {
        let baseline = try runVerificationCommands(
            phase: "baseline", descriptor: descriptor, policy: preparation.policy,
            workspace: shadow.root, scratch: scratch, store: preparation.store,
            protectedRoot: preparation.root, allowNetwork: allowNetwork,
            swiftAssistExecutable: executable
        )
        return TransformationCampaignProgress(
            checks: [bindingCheck(), .init(name: "shadow-workspace", status: .passed, detail: "Created \(shadow.mode.rawValue) shadow of the exact dirty and untracked workspace.")] + baseline.checks,
            commands: baseline.commands, baselineOutputs: baseline.outputs,
            hashesBefore: try shadow.fileHashes(), failed: baseline.failed
        )
    }

    private func renderProgress(
        _ preparation: TransformationApplicationPreparation,
        shadow: VerificationWorkspace,
        descriptor: TransformationDescriptor,
        progress: TransformationCampaignProgress
    ) throws -> TransformationCampaignProgress {
        var result = progress
        do {
            try apply(preparation.plan.operations, contentStore: preparation.store, projectRoot: shadow.root)
            result.checks.append(.init(
                name: "shadow-operations",
                status: .passed,
                detail: "Applied only the \(preparation.plan.operations.count) declared operation(s) in shadow."
            ))
        } catch {
            result.checks.append(.init(name: "shadow-operations", status: .failed, detail: error.localizedDescription))
            result.failed = true
            return result
        }
        if descriptor.verificationContract.requiresParse {
            let failures = try parseFailures(operations: preparation.plan.operations, projectRoot: shadow.root)
            result.checks.append(.init(
                name: "swift-parse",
                status: failures.isEmpty ? .passed : .failed,
                detail: failures.isEmpty
                    ? "Every created or replaced Swift source parses without syntax errors."
                    : failures.joined(separator: "; ")
            ))
            result.failed = !failures.isEmpty
        } else {
            result.checks.append(.init(name: "swift-parse", status: .skipped, detail: "The recipe does not require Swift parsing."))
        }
        let after = try shadow.fileHashes()
        let changed = Set(result.hashesBefore.keys).union(after.keys).filter { result.hashesBefore[$0] != after[$0] }
        let declared = Set(preparation.plan.operations.map(\.path))
        result.checks.append(.init(
            name: "declared-diff",
            status: changed == declared ? .passed : .failed,
            detail: changed == declared
                ? "Shadow changes exactly match the declared operation set."
                : "Changed paths \(changed.sorted()) differ from declared paths \(declared.sorted())."
        ))
        result.failed = result.failed || changed != declared
        return result
    }

    private func semanticProgress(
        _ preparation: TransformationApplicationPreparation,
        shadow: VerificationWorkspace,
        descriptor: TransformationDescriptor,
        progress: TransformationCampaignProgress
    ) async throws -> TransformationCampaignProgress {
        var result = progress
        let transformed = try await WorkspaceLoader().load(projectRoot: shadow.root, configuration: preparation.configuration)
        let contract = ChangeContractVerifier.verify(
            plan: preparation.plan, descriptor: descriptor, before: preparation.snapshot,
            after: transformed, policy: preparation.policy
        )
        result.checks.append(contentsOf: contract.checks)
        result.failed = contract.failed
        guard !result.failed else { return result }
        let recipeVerification = try recipe(for: preparation.plan.recipe).verify(
            intent: preparation.intent,
            plan: preparation.plan,
            before: preparation.snapshot,
            after: transformed,
            projectRoot: shadow.root
        )
        result.checks.append(contentsOf: recipeVerification.checks)
        if let requiredVerifier = descriptor.verificationContract.recipeVerifier,
           !recipeVerification.checks.contains(where: { $0.name == requiredVerifier }) {
            result.checks.append(.init(
                name: requiredVerifier,
                status: .failed,
                detail: "The recipe did not produce its contractually required verifier check."
            ))
            result.failed = true
        } else {
            result.failed = recipeVerification.failed
        }
        guard !result.failed else { return result }
        if descriptor.verificationContract.requiresManagedDriftCheck,
           descriptor.verificationContract.changeContract != .managedGeneration {
            let managed = ChangeContractVerifier.verifyManagedProvenance(plan: preparation.plan, after: transformed)
            result.checks.append(contentsOf: managed.checks)
            result.failed = managed.failed
        }
        guard !result.failed else { return result }
        if descriptor.verificationContract.requiresIdempotence {
            let replanned = try recipe(for: preparation.plan.recipe).plan(
                intent: preparation.intent, snapshot: transformed,
                configuration: preparation.configuration, policy: preparation.policy
            )
            result.failed = !replanned.operations.isEmpty
            result.checks.append(.init(
                name: "idempotence", status: result.failed ? .failed : .passed,
                detail: result.failed ? "Fresh planning still produced \(replanned.operations.count) operation(s)." : "Replanning the transformed workspace produces no remaining operation."
            ))
        } else {
            result.checks.append(.init(name: "idempotence", status: .skipped, detail: "The recipe does not require replanning idempotence."))
        }
        return result
    }

    private func postProgress(
        _ preparation: TransformationApplicationPreparation,
        shadow: VerificationWorkspace,
        descriptor: TransformationDescriptor,
        scratch: URL,
        allowNetwork: Bool,
        executable: URL?,
        progress: TransformationCampaignProgress
    ) throws -> TransformationCampaignProgress {
        var result = progress
        let post = try runVerificationCommands(
            phase: "post", descriptor: descriptor, policy: preparation.policy,
            workspace: shadow.root, scratch: scratch, store: preparation.store,
            protectedRoot: preparation.root, allowNetwork: allowNetwork,
            swiftAssistExecutable: executable
        )
        result.checks.append(contentsOf: post.checks)
        result.commands.append(contentsOf: post.commands)
        result.failed = post.failed
        guard !result.failed, descriptor.verificationContract.changeContract == .equivalent else { return result }
        let matches = normalizedOutputs(result.baselineOutputs) == normalizedOutputs(post.outputs)
        result.checks.append(.init(
            name: "compiler-diagnostics", status: matches ? .passed : .failed,
            detail: matches ? "Normalized baseline and post-transformation command output is unchanged." : "Normalized baseline and post-transformation command output changed."
        ))
        result.failed = !matches
        return result
    }

    private func publish(
        _ preparation: TransformationApplicationPreparation,
        approvals: [String: String],
        progress: TransformationCampaignProgress
    ) async throws -> TransformationProofBundle {
        let current = try await WorkspaceLoader().load(projectRoot: preparation.root, configuration: preparation.configuration)
        guard current.sourceSnapshotSHA256 == preparation.snapshot.sourceSnapshotSHA256 else { throw TransformationError.staleWorkspace }
        let applied = try AtomicWorkspaceTransaction.commit(plan: preparation.plan, contentStore: preparation.store, projectRoot: preparation.root)
        let after = try await WorkspaceLoader().load(projectRoot: preparation.root, configuration: preparation.configuration)
        var checks = progress.checks
        checks.append(.init(name: "atomic-publication", status: .passed, detail: "Published \(applied.count) operation(s) under a durable rollback journal."))
        return proof(preparation, approvals: approvals, checks: checks, commands: progress.commands, applied: applied, afterHash: after.sourceSnapshotSHA256)
    }

    private func validateEmbeddedContract(
        _ plan: TransformationPlan,
        descriptor: TransformationDescriptor
    ) throws {
        guard plan.schema == TransformationPlan.currentSchema else { return }
        guard plan.verificationContract == descriptor.verificationContract,
              plan.changeContract == descriptor.verificationContract.changeContract else {
            throw TransformationError.invalidPlan("embedded verification contract does not match the registered recipe")
        }
    }

    private func bindingCheck() -> TransformationCheck {
        .init(name: "plan-bindings", status: .passed, detail: "Plan, intent, recipe registry, source snapshot, topology and content blobs are hash-bound and current.")
    }

    private func failed(
        _ preparation: TransformationApplicationPreparation,
        approvals: [String: String],
        progress: TransformationCampaignProgress
    ) -> TransformationProofBundle {
        failedProof(
            plan: preparation.plan, planHash: preparation.planHash, approvals: approvals,
            checks: progress.checks, commands: progress.commands,
            beforeHash: preparation.snapshot.sourceSnapshotSHA256
        )
    }

    private func proof(
        _ preparation: TransformationApplicationPreparation,
        approvals: [String: String],
        checks: [TransformationCheck],
        commands: [TransformationCommandRecord],
        applied: [String],
        afterHash: String
    ) -> TransformationProofBundle {
        TransformationProofBundle(
            schemaVersion: 1, format: "swiftassist-transformation-proof",
            planSHA256: preparation.planHash, recipe: preparation.plan.recipe,
            intentID: preparation.plan.intentID, approved: approvals, checks: checks,
            commands: commands, appliedOperations: applied,
            beforeSourceSnapshotSHA256: preparation.snapshot.sourceSnapshotSHA256,
            afterSourceSnapshotSHA256: afterHash, status: .passed, metrics: preparation.plan.metrics
        )
    }

    public func verifyManaged(
        intentsDirectory: URL,
        projectRoot: URL
    ) async throws -> [TransformationPlanSummary] {
        guard FileManager.default.fileExists(atPath: intentsDirectory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(
            at: intentsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ).filter { ["yml", "yaml", "json"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.path < $1.path }
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-managed-verify-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        var summaries: [TransformationPlanSummary] = []
        for intentURL in files {
            let intent = try TransformationIntent.load(from: intentURL)
            guard intent.ownership == .managed else { continue }
            let planURL = temporary.appendingPathComponent(intent.id).appendingPathComponent("plan.json")
            let (_, summary) = try await plan(
                intentURL: intentURL,
                projectRoot: projectRoot,
                outputPlanURL: planURL
            )
            summaries.append(summary)
        }
        return summaries.sorted { $0.intentID < $1.intentID }
    }

    public func recover(projectRoot: URL) throws -> Bool {
        try RecompositionTransaction.recover(projectRoot: projectRoot)
    }

    public static func readPlan(from url: URL) throws -> TransformationPlan {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(TransformationPlan.self, from: Data(contentsOf: url))
    }

    public func canonicalPlanSHA256(_ plan: TransformationPlan) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return SHA256Digest.hexDigest(try encoder.encode(plan))
    }

    private func makePlan(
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
            toolVersion: Self.toolVersion,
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
            toolVersion: Self.toolVersion,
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

    private func recipe(for versionedID: String) throws -> any TransformationRecipe {
        if let recipe = registry.recipe(for: versionedID) { return recipe }
        let id = versionedID.split(separator: "@").first.map(String.init) ?? versionedID
        if registry.descriptors.contains(where: { $0.id == id }) {
            throw TransformationError.unsupportedRecipeVersion(versionedID)
        }
        throw TransformationError.unknownRecipe(versionedID)
    }

    private func descriptor(for versionedID: String) throws -> TransformationDescriptor {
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

    private func validateFreshPlan(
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

    private func apply(
        _ operations: [TransformationOperation],
        contentStore: TransformationContentStore,
        projectRoot: URL
    ) throws {
        for operation in operations {
            let url = try AtomicWorkspaceTransaction.containedURL(
                operation.path,
                root: projectRoot,
                allowMissing: operation.kind == .create
            )
            let exists = FileManager.default.fileExists(atPath: url.path)
            if let expected = operation.expectedSHA256 {
                guard exists,
                      SHA256Digest.hexDigest(try Data(contentsOf: url)) == expected else {
                    throw TransformationError.staleWorkspace
                }
            } else if exists { throw TransformationError.staleWorkspace }
            switch operation.kind {
            case .create, .replace:
                guard let blob = operation.blobSHA256 else { throw TransformationError.invalidPlan("missing operation blob") }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contentStore.readBlob(blob).write(to: url, options: .atomic)
            case .delete:
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    private func parseFailures(operations: [TransformationOperation], projectRoot: URL) throws -> [String] {
        try operations.compactMap { operation in
            guard operation.kind != .delete, operation.path.hasSuffix(".swift") else { return nil }
            let url = projectRoot.appendingPathComponent(operation.path)
            let source = try String(contentsOf: url, encoding: .utf8)
            return Parser.parse(source: source).hasError ? "\(operation.path) contains parser recovery nodes" : nil
        }
    }

    private struct VerificationRun {
        let checks: [TransformationCheck]
        let commands: [TransformationCommandRecord]
        let outputs: [String: String]
        let failed: Bool
    }

    private struct VerificationInvocation {
        let name: String
        let executable: String
        let arguments: [String]
    }

    private func runVerificationCommands(
        phase: String,
        descriptor: TransformationDescriptor,
        policy: TransformationPolicy,
        workspace: URL,
        scratch: URL,
        store: TransformationContentStore,
        protectedRoot: URL,
        allowNetwork: Bool,
        swiftAssistExecutable: URL?
    ) throws -> VerificationRun {
        guard FileManager.default.fileExists(atPath: workspace.appendingPathComponent("Package.swift").path) else {
            return missingPackageRun(phase: phase, descriptor: descriptor)
        }
        let invocations = verificationInvocations(
            descriptor: descriptor,
            policy: policy,
            scratch: scratch,
            swiftAssistExecutable: swiftAssistExecutable
        )
        guard !invocations.isEmpty else { return disabledVerificationRun(phase: phase) }
        var checks: [TransformationCheck] = []
        var records: [TransformationCommandRecord] = []
        var outputs: [String: String] = [:]
        var failed = false
        for invocation in invocations {
            let result = VerificationProcessRunner.run(
                executable: invocation.executable,
                arguments: invocation.arguments,
                workingDirectory: workspace,
                denyNetwork: !allowNetwork,
                denyWritesTo: [protectedRoot],
                timeoutSeconds: policy.verification.commandTimeoutSeconds
            )
            try store.writeLog(name: "\(phase)-\(invocation.name)", content: result.output)
            outputs[invocation.name] = result.output
            records.append(
                TransformationCommandRecord(
                    argv: [invocation.executable] + invocation.arguments,
                    exitCode: result.exitCode,
                    outputSHA256: SHA256Digest.hexDigest(result.output),
                    durationSeconds: result.durationSeconds
                )
            )
            let passed = result.exitCode == 0 && !result.timedOut
            checks.append(
                TransformationCheck(
                    name: "\(phase)-\(invocation.name)",
                    status: passed ? .passed : .failed,
                    detail: passed
                        ? "Command passed; full output is stored in the plan bundle."
                        : verificationFailureDetail(result)
                )
            )
            failed = failed || !passed
            if !passed { break }
        }
        return VerificationRun(checks: checks, commands: records, outputs: outputs, failed: failed)
    }

    private func missingPackageRun(
        phase: String,
        descriptor: TransformationDescriptor
    ) -> VerificationRun {
        let required = descriptor.verificationContract.requiresBuild ||
            descriptor.verificationContract.requiresTests
        return VerificationRun(
            checks: [TransformationCheck(
                name: "\(phase)-build-tests",
                status: required ? .failed : .skipped,
                detail: required
                    ? "The recipe requires build or test verification, but no Package.swift exists."
                    : "No Package.swift exists and the recipe does not require build or test verification."
            )],
            commands: [],
            outputs: [:],
            failed: required
        )
    }

    private func verificationInvocations(
        descriptor: TransformationDescriptor,
        policy: TransformationPolicy,
        scratch: URL,
        swiftAssistExecutable: URL?
    ) -> [VerificationInvocation] {
        var invocations: [VerificationInvocation] = []
        if descriptor.verificationContract.requiresBuild || policy.verification.build {
            invocations.append(.init(
                name: "build",
                executable: "swift",
                arguments: ["build", "--disable-sandbox", "--scratch-path", scratch.path]
            ))
        }
        if descriptor.verificationContract.requiresTests || policy.verification.test {
            invocations.append(.init(
                name: "test",
                executable: "swift",
                arguments: ["test", "--disable-sandbox", "--scratch-path", scratch.path]
            ))
        }
        if policy.verification.strictSwiftCheck,
           let swiftAssistExecutable,
           FileManager.default.isExecutableFile(atPath: swiftAssistExecutable.path) {
            invocations.append(.init(
                name: "swiftassist",
                executable: swiftAssistExecutable.path,
                arguments: [
                    "check", ".", "--format", "json", "--fail-on-error", "true",
                    "--semantic", "off", "--scope", "all", "--no-cache",
                    "--no-violation-cache",
                ]
            ))
        }
        return invocations
    }

    private func disabledVerificationRun(phase: String) -> VerificationRun {
        VerificationRun(
            checks: [TransformationCheck(
                name: "\(phase)-build-tests",
                status: .skipped,
                detail: "Build and test verification are disabled by policy."
            )],
            commands: [],
            outputs: [:],
            failed: false
        )
    }

    private func verificationFailureDetail(_ result: VerificationProcessResult) -> String {
        if result.timedOut {
            return "Command timed out; full output is stored in the plan bundle."
        }
        return "Command failed with exit code \(result.exitCode); full output is stored in the plan bundle."
    }

    private func normalizedOutputs(_ outputs: [String: String]) -> [String: String] {
        outputs.mapValues { output in
            output.split(separator: "\n")
                .map(String.init)
                .filter { line in
                    let lower = line.lowercased()
                    return lower.contains("warning:") || lower.contains("error:")
                }
                .map { $0.replacingOccurrences(of: "\\", with: "/") }
                .sorted()
                .joined(separator: "\n")
        }
    }

    private func failedProof(
        plan: TransformationPlan,
        planHash: String,
        approvals: [String: String],
        checks: [TransformationCheck],
        commands: [TransformationCommandRecord],
        beforeHash: String
    ) -> TransformationProofBundle {
        TransformationProofBundle(
            schemaVersion: 1,
            format: "swiftassist-transformation-proof",
            planSHA256: planHash,
            recipe: plan.recipe,
            intentID: plan.intentID,
            approved: approvals,
            checks: checks,
            commands: commands,
            appliedOperations: [],
            beforeSourceSnapshotSHA256: beforeHash,
            afterSourceSnapshotSHA256: beforeHash,
            status: .failed,
            metrics: plan.metrics
        )
    }

    private func writePlan(_ plan: TransformationPlan, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(plan).write(to: url, options: .atomic)
    }
}
