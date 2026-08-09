import Foundation
import SwiftParser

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
        let plan = try TransformationPlanner(registry: registry).makePlan(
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
        try TransformationPlanner(registry: registry).validateFreshPlan(
            savedPlan: plan,
            intent: intent,
            snapshot: snapshot,
            configuration: configuration,
            policy: policy
        )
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
        let planner = TransformationPlanner(registry: registry)
        let descriptor = try planner.descriptor(for: preparation.plan.recipe)
        try validateEmbeddedContract(preparation.plan, descriptor: descriptor)
        let scratch = shadow.container.appendingPathComponent("swiftassist-scratch")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let verificationEnvironment = VerificationEnvironment(
            workspace: shadow.root,
            scratch: scratch,
            store: preparation.store,
            protectedRoot: preparation.root,
            allowNetwork: allowNetwork,
            swiftAssistExecutable: swiftAssistExecutable
        )
        var progress = try baselineProgress(
            preparation,
            shadow: shadow,
            descriptor: descriptor,
            environment: verificationEnvironment
        )
        if progress.failed { return failed(preparation, approvals: approvals, progress: progress) }
        progress = try renderProgress(preparation, shadow: shadow, descriptor: descriptor, progress: progress)
        if progress.failed { return failed(preparation, approvals: approvals, progress: progress) }
        progress = try await semanticProgress(preparation, shadow: shadow, descriptor: descriptor, progress: progress)
        if progress.failed { return failed(preparation, approvals: approvals, progress: progress) }
        progress = try postProgress(
            preparation,
            descriptor: descriptor,
            environment: verificationEnvironment,
            progress: progress
        )
        if progress.failed { return failed(preparation, approvals: approvals, progress: progress) }
        return try await publish(preparation, approvals: approvals, progress: progress)
    }

    private func baselineProgress(
        _ preparation: TransformationApplicationPreparation,
        shadow: VerificationWorkspace,
        descriptor: TransformationDescriptor,
        environment: VerificationEnvironment
    ) throws -> TransformationCampaignProgress {
        let baseline = try runVerificationCommands(
            phase: "baseline",
            descriptor: descriptor,
            policy: preparation.policy,
            environment: environment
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
        let recipe = try TransformationPlanner(registry: registry).recipe(
            for: preparation.plan.recipe
        )
        let transformed = try await WorkspaceLoader().load(projectRoot: shadow.root, configuration: preparation.configuration)
        let contract = ChangeContractVerifier.verify(
            plan: preparation.plan, descriptor: descriptor, before: preparation.snapshot,
            after: transformed, policy: preparation.policy
        )
        result.checks.append(contentsOf: contract.checks)
        result.failed = contract.failed
        guard !result.failed else { return result }
        let recipeVerification = try recipe.verify(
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
            let replanned = try recipe.plan(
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
        descriptor: TransformationDescriptor,
        environment: VerificationEnvironment,
        progress: TransformationCampaignProgress
    ) throws -> TransformationCampaignProgress {
        var result = progress
        let post = try runVerificationCommands(
            phase: "post",
            descriptor: descriptor,
            policy: preparation.policy,
            environment: environment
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
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw TransformationError.invalidPlan("plan exceeds 64 MiB")
        }
        return try decoder.decode(TransformationPlan.self, from: data)
    }

    public func canonicalPlanSHA256(_ plan: TransformationPlan) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return SHA256Digest.hexDigest(try encoder.encode(plan))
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
                      try SHA256Digest.hexDigest(contentsOf: url) == expected else {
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
            let data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
            guard let source = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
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

    private struct VerificationEnvironment {
        let workspace: URL
        let scratch: URL
        let store: TransformationContentStore
        let protectedRoot: URL
        let allowNetwork: Bool
        let swiftAssistExecutable: URL?
    }

    private func runVerificationCommands(
        phase: String,
        descriptor: TransformationDescriptor,
        policy: TransformationPolicy,
        environment: VerificationEnvironment
    ) throws -> VerificationRun {
        guard FileManager.default.fileExists(
            atPath: environment.workspace.appendingPathComponent("Package.swift").path
        ) else {
            return missingPackageRun(phase: phase, descriptor: descriptor)
        }
        let invocations = verificationInvocations(
            descriptor: descriptor,
            policy: policy,
            scratch: environment.scratch,
            swiftAssistExecutable: environment.swiftAssistExecutable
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
                workingDirectory: environment.workspace,
                denyNetwork: !environment.allowNetwork,
                denyWritesTo: [environment.protectedRoot],
                timeoutSeconds: policy.verification.commandTimeoutSeconds
            )
            try environment.store.writeLog(
                name: "\(phase)-\(invocation.name)",
                content: result.output
            )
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
