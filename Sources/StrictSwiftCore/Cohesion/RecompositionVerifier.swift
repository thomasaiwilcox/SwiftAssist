import Foundation

struct RecompositionVerifier: Sendable {
    func verifyAndApply(
        _ plan: RecompositionPlan,
        projectRoot: URL,
        configuration: Configuration,
        familyIDs: Set<String>? = nil,
        approvedReviewFamilyIDs: Set<String> = [],
        approvalProvenance: [String: String] = [:],
        allowNetworkPackageResolution: Bool = false
    ) async throws -> RecompositionProofBundle {
        let application = try prepareRecompositionApplication(
            plan,
            projectRoot: projectRoot,
            configuration: configuration,
            familyIDs: familyIDs,
            approvals: approvedReviewFamilyIDs,
            approvalProvenance: approvalProvenance
        )
        var evidence = VerificationEvidence(checks: application.initialChecks)
        guard !application.selectedFamilies.isEmpty else {
            return application.proof(evidence: evidence, status: .passed)
        }

        guard let environment = evidence.capture(
            try prepareShadowWorkspace(for: application)
        ) else {
            return application.proof(evidence: evidence, status: .failed)
        }
        defer { environment.workspace.cleanup() }

        guard let rendered = evidence.capture(
            try verifyConfiguredGates(
                plan: plan,
                application: application,
                environment: environment,
                configuration: configuration.recomposition.verification,
                allowNetworkPackageResolution: allowNetworkPackageResolution
            )
        ) else {
            return application.proof(evidence: evidence, status: .failed)
        }

        guard evidence.capture(
            try await verifyShadowOutcome(
                application: application,
                environment: environment,
                configuration: configuration
            )
        ) != nil else {
            return application.proof(evidence: evidence, status: .failed)
        }

        guard let publication = evidence.capture(
            try publishRecomposition(
                plan: plan,
                application: application,
                pathsAfter: rendered.pathsAfter
            )
        ) else {
            return application.proof(evidence: evidence, status: .failed)
        }
        return application.proof(
            evidence: evidence,
            afterDigest: publication.afterDigest,
            appliedOperations: publication.appliedOperations,
            status: .passed
        )
    }

    struct CommandPhaseResult {
        let records: [RecompositionCommandRecord]
        let checks: [RecompositionVerificationResult]
        let outputs: [String: String]
        let failed: Bool
    }

    struct APISurfaceResult {
        let digest: String?
        let records: [RecompositionCommandRecord]
        let checks: [RecompositionVerificationResult]
        let failed: Bool
    }

    struct CommandPreparation {
        var commands: [RecompositionVerificationCommand]
        var checks: [RecompositionVerificationResult]
        var failure: RecompositionVerificationResult?
    }

    struct DefaultVerificationCommandContext {
        let phase: String
        let workspace: URL
        let scratch: URL
        let configuration: RecompositionVerificationConfiguration
        let customNames: [String]
        let hasPackage: Bool
        let resolutionArguments: [String]
    }

    struct ResolvedVerificationCommand {
        let executable: String
        let workingDirectory: URL
    }

    struct ExecutedVerificationCommand {
        let record: RecompositionCommandRecord
        let check: RecompositionVerificationResult
        let output: String
        let passed: Bool
    }

    struct RecompositionApplicationContext {
        let root: URL
        let planHash: String
        let selectedFamilies: [RecompositionFamily]
        let selectedIDs: Set<String>
        let operations: [RecompositionOperation]
        let approvals: Set<String>
        let approvalProvenance: [String: String]
        let beforeDigest: String
        let initialChecks: [RecompositionVerificationResult]

        func proof(
            evidence: VerificationEvidence,
            afterDigest: String? = nil,
            appliedOperations: [String] = [],
            status: RecompositionCheckStatus
        ) -> RecompositionProofBundle {
            RecompositionProofBundle(
                planSHA256: planHash,
                selectedFamilyIDs: Array(selectedIDs),
                approvedReviewFamilyIDs: Array(approvals),
                approvalProvenance: approvalProvenance,
                checks: evidence.checks,
                commands: evidence.commands,
                beforeSourceSnapshotSHA256: beforeDigest,
                afterSourceSnapshotSHA256: afterDigest ?? beforeDigest,
                appliedOperations: appliedOperations,
                status: status
            )
        }
    }

    struct VerificationEvidence {
        var checks: [RecompositionVerificationResult]
        var commands: [RecompositionCommandRecord] = []

        mutating func append<Value>(_ stage: VerificationStage<Value>) {
            checks.append(contentsOf: stage.checks)
            commands.append(contentsOf: stage.commands)
        }

        mutating func capture<Value>(_ stage: VerificationStage<Value>) -> Value? {
            append(stage)
            return stage.value
        }

        func stage<Value>(with value: Value?) -> VerificationStage<Value> {
            VerificationStage(value: value, checks: checks, commands: commands)
        }
    }

    struct VerificationStage<Value> {
        let value: Value?
        let checks: [RecompositionVerificationResult]
        let commands: [RecompositionCommandRecord]
    }

    struct ShadowVerificationEnvironment {
        let workspace: VerificationWorkspace
        let originalFileHashes: [String: String]
        let scratch: URL
    }

    struct BaselineVerificationEvidence {
        let commands: CommandPhaseResult
        let apiDigest: String?
    }

    struct RenderedVerificationEvidence {
        let pathsAfter: [String]
        let requiresExternalSemanticFingerprint: Bool
        let semanticCommands: [RecompositionVerificationCommand]
    }

    struct PublicationResult {
        let appliedOperations: [String]
        let afterDigest: String
    }

    enum VerificationCommandResolutionError: LocalizedError {
        case invalid(String)

        var errorDescription: String? {
            switch self {
            case .invalid(let detail): detail
            }
        }
    }

    func prepareRecompositionApplication(
        _ plan: RecompositionPlan,
        projectRoot: URL,
        configuration: Configuration,
        familyIDs: Set<String>?,
        approvals: Set<String>,
        approvalProvenance: [String: String]
    ) throws -> RecompositionApplicationContext {
        try plan.validateContract()
        let root = projectRoot.standardizedFileURL
        let planHash = try Self.canonicalPlanSHA256(plan)
        try validatePlanBindings(plan, projectRoot: root, configuration: configuration)
        try validateCanonicalPlanning(plan, projectRoot: root, configuration: configuration)
        let families = try selectedFamilies(
            in: plan,
            requested: familyIDs,
            approvals: approvals
        )
        let selectedIDs = Set(families.map(\.id))
        let operations = plan.operations.filter { selectedIDs.contains($0.familyID) }
        try validateOperationSet(operations, selectedFamilies: families, projectRoot: root)
        return RecompositionApplicationContext(
            root: root,
            planHash: planHash,
            selectedFamilies: families,
            selectedIDs: selectedIDs,
            operations: operations,
            approvals: approvals,
            approvalProvenance: approvalProvenance,
            beforeDigest: try sourceDigest(paths: plan.sources.map(\.path), projectRoot: root),
            initialChecks: [
                .init(
                    name: "plan-bindings",
                    status: .passed,
                    detail: "Plan schema, tool, project, configuration, topology, paths, source hashes, and deterministic operations match a fresh planning pass."
                ),
                .init(
                    name: "family-selection",
                    status: .passed,
                    detail: families.isEmpty
                        ? "No automatically eligible or approved review families were selected."
                        : "Selected \(families.count) family or families with \(operations.count) declared operations."
                ),
            ]
        )
    }

    func prepareShadowWorkspace(
        for application: RecompositionApplicationContext
    ) throws -> VerificationStage<ShadowVerificationEnvironment> {
        let shadow: VerificationWorkspace
        do {
            shadow = try VerificationWorkspace.create(projectRoot: application.root)
        } catch {
            return VerificationStage(
                value: nil,
                checks: [
                    .init(
                        name: "shadow-workspace",
                        status: .failed,
                        detail: error.localizedDescription
                    ),
                ],
                commands: []
            )
        }
        let originalFileHashes: [String: String]
        do {
            originalFileHashes = try shadow.fileHashes()
        } catch {
            shadow.cleanup()
            return VerificationStage(
                value: nil,
                checks: [
                    .init(
                        name: "shadow-workspace",
                        status: .passed,
                        detail: "Created \(shadow.mode.rawValue) shadow of the exact working tree."
                    ),
                    .init(
                        name: "shadow-workspace-snapshot",
                        status: .failed,
                        detail: error.localizedDescription
                    ),
                ],
                commands: []
            )
        }
        let scratch = shadow.container.appendingPathComponent("swiftpm-scratch")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        return VerificationStage(
            value: ShadowVerificationEnvironment(
                workspace: shadow,
                originalFileHashes: originalFileHashes,
                scratch: scratch
            ),
            checks: [
                .init(
                    name: "shadow-workspace",
                    status: .passed,
                    detail: "Created \(shadow.mode.rawValue) shadow of the exact working tree."
                ),
            ],
            commands: []
        )
    }

    func verifyConfiguredGates(
        plan: RecompositionPlan,
        application: RecompositionApplicationContext,
        environment: ShadowVerificationEnvironment,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) throws -> VerificationStage<RenderedVerificationEvidence> {
        var evidence = VerificationEvidence(checks: [])
        guard let baseline = evidence.capture(
            verifyBaseline(
                environment: environment,
                configuration: configuration,
                allowNetworkPackageResolution: allowNetworkPackageResolution
            )
        ) else {
            return evidence.stage(with: nil)
        }
        guard let rendered = evidence.capture(
            try renderAndValidateShadow(
                plan: plan,
                application: application,
                environment: environment,
                configuration: configuration
            )
        ) else {
            return evidence.stage(with: nil)
        }
        guard let post = evidence.capture(
            verifyPostCommands(
                baseline: baseline,
                environment: environment,
                configuration: configuration,
                allowNetworkPackageResolution: allowNetworkPackageResolution
            )
        ) else {
            return evidence.stage(with: nil)
        }
        guard evidence.capture(
            verifySemanticFingerprint(
                rendered: rendered,
                baseline: baseline.commands,
                post: post,
                environment: environment
            )
        ) != nil else {
            return evidence.stage(with: nil)
        }
        guard evidence.capture(
            verifyPostAPISurface(
                baselineDigest: baseline.apiDigest,
                post: post,
                environment: environment,
                configuration: configuration,
                allowNetworkPackageResolution: allowNetworkPackageResolution
            )
        ) != nil else {
            return evidence.stage(with: nil)
        }
        return evidence.stage(with: rendered)
    }

}
