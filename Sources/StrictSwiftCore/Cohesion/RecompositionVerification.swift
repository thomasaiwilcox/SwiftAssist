import Foundation
import SwiftParser
import SwiftSyntax

public extension RecompositionEngine {
    /// Verifies selected families in an isolated workspace and publishes the
    /// exact planned operations only after every configured gate passes.
    ///
    /// Review approval authorizes the cohesion decision. It does not bypass
    /// hashes, parsing, topology, semantic-import, build, test, API, StrictSwift,
    /// diff, or idempotence checks.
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

    /// Restores exact original bytes from an interrupted final publication.
    @discardableResult
    func recover(projectRoot: URL) throws -> Bool {
        try RecompositionTransaction.recover(projectRoot: projectRoot.standardizedFileURL)
    }
}

private extension RecompositionEngine {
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

    func verifyBaseline(
        environment: ShadowVerificationEnvironment,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) -> VerificationStage<BaselineVerificationEvidence> {
        let baseline = runVerificationCommands(
            phase: "baseline",
            workspace: environment.workspace.root,
            scratch: environment.scratch,
            configuration: configuration,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
        guard !baseline.failed else {
            return .init(value: nil, checks: baseline.checks, commands: baseline.records)
        }
        guard configuration.requireAPIStability else {
            return .init(
                value: .init(commands: baseline, apiDigest: nil),
                checks: baseline.checks + [
                    .init(
                        name: "public-api-surface",
                        status: .skipped,
                        detail: "Disabled by recomposition.verification.requireAPIStability."
                    ),
                ],
                commands: baseline.records
            )
        }
        let api = runAPISurfaceExtraction(
            phase: "baseline",
            workspace: environment.workspace.root,
            scratch: environment.scratch,
            allowNetworkPackageResolution: allowNetworkPackageResolution,
            customOutputs: baseline.outputs
        )
        return .init(
            value: api.failed ? nil : .init(commands: baseline, apiDigest: api.digest),
            checks: baseline.checks + api.checks,
            commands: baseline.records + api.records
        )
    }

    func renderAndValidateShadow(
        plan: RecompositionPlan,
        application: RecompositionApplicationContext,
        environment: ShadowVerificationEnvironment,
        configuration: RecompositionVerificationConfiguration
    ) throws -> VerificationStage<RenderedVerificationEvidence> {
        let declarationDigestBefore = try declarationSurfaceDigest(
            paths: plan.sources.map(\.path),
            projectRoot: environment.workspace.root
        )
        do {
            try applyToShadow(application.operations, projectRoot: environment.workspace.root)
        } catch {
            return .init(
                value: nil,
                checks: [.init(name: "shadow-render", status: .failed, detail: error.localizedDescription)],
                commands: []
            )
        }
        let pathsAfter = pathsAfterApplying(plan: plan, operations: application.operations)
        let declarationDigestAfter = try declarationSurfaceDigest(
            paths: pathsAfter,
            projectRoot: environment.workspace.root
        )
        guard declarationDigestAfter == declarationDigestBefore else {
            return .init(
                value: nil,
                checks: [
                    .init(
                        name: "shadow-render",
                        status: .passed,
                        detail: "Every changed Swift file parses and matches its planned output hash."
                    ),
                    .init(
                        name: "declaration-preservation",
                        status: .failed,
                        detail: "The multiset of source-location-independent declaration bodies changed."
                    ),
                ],
                commands: []
            )
        }
        let requiresFingerprint = application.selectedFamilies.contains {
            $0.cautions.contains(where: { $0.hasPrefix("Import sets differ") })
        }
        let semanticCommands = configuration.commands.filter {
            $0.name.lowercased().contains("semantic-reference")
        }
        var checks: [RecompositionVerificationResult] = [
            .init(
                name: "shadow-render",
                status: .passed,
                detail: "Every changed Swift file parses and matches its planned output hash."
            ),
            .init(
                name: "declaration-preservation",
                status: .passed,
                detail: "All declaration bodies, attributes, and internal order are byte-identical."
            ),
        ]
        guard !requiresFingerprint || !semanticCommands.isEmpty else {
            checks.append(
                .init(
                    name: "semantic-reference-fingerprint",
                    status: .failed,
                    detail: "Import sets differ, but no structured 'semantic-reference' verification command is configured; StrictSwift abstained."
                )
            )
            return .init(value: nil, checks: checks, commands: [])
        }
        return .init(
            value: .init(
                pathsAfter: pathsAfter,
                requiresExternalSemanticFingerprint: requiresFingerprint,
                semanticCommands: semanticCommands
            ),
            checks: checks,
            commands: []
        )
    }

    func verifyPostCommands(
        baseline: BaselineVerificationEvidence,
        environment: ShadowVerificationEnvironment,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) -> VerificationStage<CommandPhaseResult> {
        let post = runVerificationCommands(
            phase: "post-recomposition",
            workspace: environment.workspace.root,
            scratch: environment.scratch,
            configuration: configuration,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
        guard !post.failed else {
            return .init(value: nil, checks: post.checks, commands: post.records)
        }
        let baselineDiagnostics = normalizedDiagnostics(
            baseline.commands.outputs,
            workspace: environment.workspace.root,
            scratch: environment.scratch
        )
        let postDiagnostics = normalizedDiagnostics(
            post.outputs,
            workspace: environment.workspace.root,
            scratch: environment.scratch
        )
        guard baselineDiagnostics == postDiagnostics else {
            return .init(
                value: nil,
                checks: post.checks + [
                    .init(
                        name: "compiler-diagnostics",
                        status: .failed,
                        detail: "Normalized warning/error diagnostics changed after recomposition."
                    ),
                ],
                commands: post.records
            )
        }
        return .init(
            value: post,
            checks: post.checks + [
                .init(
                    name: "compiler-diagnostics",
                    status: .passed,
                    detail: "Normalized build diagnostics are unchanged."
                ),
            ],
            commands: post.records
        )
    }

    func verifySemanticFingerprint(
        rendered: RenderedVerificationEvidence,
        baseline: CommandPhaseResult,
        post: CommandPhaseResult,
        environment: ShadowVerificationEnvironment
    ) -> VerificationStage<Void> {
        if rendered.requiresExternalSemanticFingerprint {
            let names = rendered.semanticCommands.map(\.name)
            let baselineFingerprint = outputDigest(
                baseline.outputs,
                names: names,
                workspace: environment.workspace.root,
                scratch: environment.scratch
            )
            let postFingerprint = outputDigest(
                post.outputs,
                names: names,
                workspace: environment.workspace.root,
                scratch: environment.scratch
            )
            guard baselineFingerprint == postFingerprint else {
                return .init(
                    value: nil,
                    checks: [
                        .init(
                            name: "semantic-reference-fingerprint",
                            status: .failed,
                            detail: "The configured semantic reference fingerprint changed."
                        ),
                    ],
                    commands: []
                )
            }
        }
        return .init(
            value: (),
            checks: [
                .init(
                    name: "semantic-reference-fingerprint",
                    status: .passed,
                    detail: rendered.requiresExternalSemanticFingerprint
                        ? "Configured before/after semantic reference fingerprints match."
                        : "Declarations moved under an identical exact import set; reference source and visible imports are unchanged."
                ),
            ],
            commands: []
        )
    }

    func verifyPostAPISurface(
        baselineDigest: String?,
        post: CommandPhaseResult,
        environment: ShadowVerificationEnvironment,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) -> VerificationStage<Void> {
        guard configuration.requireAPIStability else {
            return .init(value: (), checks: [], commands: [])
        }
        let api = runAPISurfaceExtraction(
            phase: "post-recomposition",
            workspace: environment.workspace.root,
            scratch: environment.scratch,
            allowNetworkPackageResolution: allowNetworkPackageResolution,
            customOutputs: post.outputs
        )
        guard !api.failed, api.digest == baselineDigest else {
            return .init(
                value: nil,
                checks: api.checks + [
                    .init(
                        name: "public-api-comparison",
                        status: .failed,
                        detail: "Normalized public symbol graphs/API command output changed."
                    ),
                ],
                commands: api.records
            )
        }
        return .init(
            value: (),
            checks: api.checks + [
                .init(
                    name: "public-api-comparison",
                    status: .passed,
                    detail: "Normalized public API surfaces are identical, ignoring source locations."
                ),
            ],
            commands: api.records
        )
    }

    func verifyShadowOutcome(
        application: RecompositionApplicationContext,
        environment: ShadowVerificationEnvironment,
        configuration: Configuration
    ) async throws -> VerificationStage<Void> {
        guard shadowDiffMatches(
            originalFileHashes: environment.originalFileHashes,
            operations: application.operations,
            shadow: environment.workspace
        ) else {
            return .init(
                value: nil,
                checks: [
                    .init(
                        name: "declared-diff",
                        status: .failed,
                        detail: "The shadow workspace diff contains a change outside the declared operation set."
                    ),
                ],
                commands: []
            )
        }
        let replanned = try await plan(
            paths: [environment.workspace.root],
            projectRoot: environment.workspace.root,
            configuration: configuration
        )
        let nonIdempotent = replanned.families.filter {
            application.selectedIDs.contains($0.id) && !$0.operationIDs.isEmpty
        }
        guard nonIdempotent.isEmpty else {
            return .init(
                value: nil,
                checks: [
                    .init(
                        name: "declared-diff",
                        status: .passed,
                        detail: "The shadow workspace diff contains only declared operations."
                    ),
                    .init(
                        name: "idempotence",
                        status: .failed,
                        detail: "Replanning still proposes operations for: \(nonIdempotent.map(\.id).sorted().joined(separator: ", "))."
                    ),
                ],
                commands: []
            )
        }
        return .init(
            value: (),
            checks: [
                .init(
                    name: "declared-diff",
                    status: .passed,
                    detail: "The shadow workspace diff contains only declared operations."
                ),
                .init(
                    name: "idempotence",
                    status: .passed,
                    detail: "A second planning pass proposes no operation for the selected families."
                ),
            ],
            commands: []
        )
    }

    func publishRecomposition(
        plan: RecompositionPlan,
        application: RecompositionApplicationContext,
        pathsAfter: [String]
    ) throws -> VerificationStage<PublicationResult> {
        try validateCurrentSourceHashes(plan.sources, projectRoot: application.root)
        let applied: [String]
        do {
            applied = try RecompositionTransaction.commit(
                operations: application.operations,
                projectRoot: application.root
            )
        } catch {
            return .init(
                value: nil,
                checks: [
                    .init(
                        name: "pre-commit-revalidation",
                        status: .passed,
                        detail: "The real workspace still matches every planned source hash."
                    ),
                    .init(
                        name: "atomic-publication",
                        status: .failed,
                        detail: error.localizedDescription
                    ),
                ],
                commands: []
            )
        }
        let afterDigest = try sourceDigest(paths: pathsAfter, projectRoot: application.root)
        return .init(
            value: .init(appliedOperations: applied, afterDigest: afterDigest),
            checks: [
                .init(
                    name: "pre-commit-revalidation",
                    status: .passed,
                    detail: "The real workspace still matches every planned source hash."
                ),
                .init(
                    name: "atomic-publication",
                    status: .passed,
                    detail: "Published exact operations with a persistent rollback journal."
                ),
            ],
            commands: []
        )
    }

    func validatePlanBindings(
        _ plan: RecompositionPlan,
        projectRoot: URL,
        configuration: Configuration
    ) throws {
        guard plan.toolVersion == Self.toolVersion else {
            throw RecompositionError.invalidPlan(
                "tool version \(plan.toolVersion) does not match \(Self.toolVersion)"
            )
        }
        guard plan.projectRootSHA256 == SHA256Digest.hexDigest(projectRoot.path) else {
            throw RecompositionError.invalidPlan("project root fingerprint changed")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard plan.configurationSHA256 ==
                SHA256Digest.hexDigest(try encoder.encode(configuration)) else {
            throw RecompositionError.invalidPlan("configuration fingerprint changed")
        }
        let topologyLines = plan.sources.sorted { $0.path < $1.path }.map {
            "\($0.path)|\($0.target)|\($0.module)|\($0.sourceRole.rawValue)|\($0.topologyProvenance.rawValue)"
        }
        guard plan.topologySHA256 ==
                SHA256Digest.hexDigest(topologyLines.joined(separator: "\n")) else {
            throw RecompositionError.invalidPlan("topology fingerprint is inconsistent")
        }
        let snapshotLines = plan.sources.sorted { $0.path < $1.path }.map {
            "\($0.path)|\($0.sha256)"
        }
        guard plan.sourceSnapshotSHA256 ==
                SHA256Digest.hexDigest(snapshotLines.joined(separator: "\n")) else {
            throw RecompositionError.invalidPlan("source snapshot fingerprint is inconsistent")
        }
        try validateCurrentSourceHashes(plan.sources, projectRoot: projectRoot)
    }

    func validateCurrentSourceHashes(
        _ sources: [RecompositionSourceSnapshot],
        projectRoot: URL
    ) throws {
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        for source in sources {
            let url = try resolver.containedURL(for: source.path)
            guard let data = try? Data(contentsOf: url),
                  SHA256Digest.hexDigest(data) == source.sha256 else {
                throw RecompositionError.staleSource(source.path)
            }
        }
    }

    func validateCanonicalPlanning(
        _ savedPlan: RecompositionPlan,
        projectRoot: URL,
        configuration: Configuration
    ) throws {
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: configuration.recomposition
        )
        let currentSources = try savedPlan.sources.map { snapshot in
            let url = try resolver.containedURL(for: snapshot.path)
            let moduleName: String
            switch snapshot.topologyProvenance {
            case .configured, .conventional:
                moduleName = "Unknown"
            case .explicitTarget, .projectEvidence, .swiftPM:
                moduleName = snapshot.module
            }
            return try SourceFile(
                url: url,
                moduleName: moduleName,
                classification: SourceClassification(
                    role: snapshot.sourceRole,
                    targetName: snapshot.topologyProvenance == .explicitTarget
                        ? snapshot.target
                        : nil,
                    source: snapshot.topologyProvenance == .explicitTarget
                        ? .authoritativeTarget
                        : .assumedProduction
                )
            )
        }
        let evidenceTargets = Dictionary(uniqueKeysWithValues: savedPlan.sources.compactMap {
            $0.topologyProvenance == .projectEvidence
                ? ($0.path, $0.target)
                : nil
        })
        let regenerated = try RecompositionPlanner(
            projectRoot: projectRoot,
            configuration: configuration,
            projectEvidenceTargets: evidenceTargets
        ).makePlan(sourceFiles: currentSources)
        guard regenerated.operations == savedPlan.operations,
              regenerated.sources == savedPlan.sources,
              regenerated.families == savedPlan.families else {
            throw RecompositionError.invalidPlan(
                "saved families or operations do not match a fresh deterministic planning pass"
            )
        }
    }

    func selectedFamilies(
        in plan: RecompositionPlan,
        requested: Set<String>?,
        approvals: Set<String>
    ) throws -> [RecompositionFamily] {
        let byID = Dictionary(uniqueKeysWithValues: plan.families.map { ($0.id, $0) })
        let selection: Set<String>
        if let requested {
            selection = requested.union(approvals)
        } else {
            selection = Set(plan.families.filter {
                $0.assessment == .automatic && !$0.operationIDs.isEmpty
            }.map(\.id)).union(approvals)
        }
        for id in selection where byID[id] == nil {
            throw RecompositionError.familyNotFound(id)
        }
        for id in approvals {
            guard let family = byID[id], family.assessment == .review else {
                throw RecompositionError.invalidPlan(
                    "approval '\(id)' does not identify a review family"
                )
            }
        }
        return try selection.sorted().map { id in
            guard let family = byID[id] else {
                throw RecompositionError.familyNotFound(id)
            }
            switch family.assessment {
            case .automatic:
                return family
            case .review:
                guard approvals.contains(id) else {
                    throw RecompositionError.approvalRequired(id)
                }
                return family
            case .protected:
                throw RecompositionError.verificationFailed(
                    "family '\(id)' is protected"
                )
            case .blocked:
                throw RecompositionError.verificationFailed(
                    "family '\(id)' is blocked"
                )
            }
        }
    }

    func validateOperationSet(
        _ operations: [RecompositionOperation],
        selectedFamilies: [RecompositionFamily],
        projectRoot: URL
    ) throws {
        if selectedFamilies.contains(where: { $0.operationIDs.isEmpty }) {
            throw RecompositionError.invalidPlan(
                "a selected review family is advisory-only and has no mechanical operations"
            )
        }
        guard Set(operations.map(\.path)).count == operations.count else {
            throw RecompositionError.invalidPlan(
                "selected families contain conflicting operations for the same path"
            )
        }
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        for operation in operations {
            _ = try resolver.containedURL(
                for: operation.path,
                allowMissingLeaf: operation.kind == .create
            )
            switch operation.kind {
            case .create:
                guard operation.expectedSHA256 == nil,
                      operation.newContent != nil,
                      operation.outputSHA256 != nil else {
                    throw RecompositionError.invalidPlan(
                        "invalid create operation '\(operation.id)'"
                    )
                }
            case .replace:
                guard operation.expectedSHA256 != nil,
                      operation.newContent != nil,
                      operation.outputSHA256 != nil else {
                    throw RecompositionError.invalidPlan(
                        "invalid replace operation '\(operation.id)'"
                    )
                }
            case .delete:
                guard operation.expectedSHA256 != nil,
                      operation.newContent == nil,
                      operation.outputSHA256 == nil else {
                    throw RecompositionError.invalidPlan(
                        "invalid delete operation '\(operation.id)'"
                    )
                }
            }
        }
    }

    func prepareVerificationCommands(
        phase: String,
        workspace: URL,
        scratch: URL,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) -> CommandPreparation {
        var preparation = CommandPreparation(
            commands: configuration.commands,
            checks: disabledVerificationChecks(phase: phase, configuration: configuration),
            failure: nil
        )
        let customNames = configuration.commands.map { $0.name.lowercased() }
        let hasPackage = FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent("Package.swift").path
        )
        let resolutionArguments = allowNetworkPackageResolution
            ? []
            : ["--disable-sandbox", "--disable-automatic-resolution"]

        preparation.failure = appendDefaultBuildCommand(
            to: &preparation.commands,
            phase: phase,
            scratch: scratch,
            configuration: configuration,
            customNames: customNames,
            hasPackage: hasPackage,
            resolutionArguments: resolutionArguments
        )
        guard preparation.failure == nil else { return preparation }
        preparation.failure = appendDefaultTestCommand(
            to: &preparation.commands,
            checks: &preparation.checks,
            phase: phase,
            workspace: workspace,
            scratch: scratch,
            configuration: configuration,
            customNames: customNames,
            hasPackage: hasPackage,
            resolutionArguments: resolutionArguments
        )
        guard preparation.failure == nil else { return preparation }
        preparation.failure = appendDefaultStrictSwiftCommand(
            to: &preparation.commands,
            phase: phase,
            configuration: configuration,
            customNames: customNames
        )
        return preparation
    }

    func disabledVerificationChecks(
        phase: String,
        configuration: RecompositionVerificationConfiguration
    ) -> [RecompositionVerificationResult] {
        [
            (configuration.requireBuild, "build", "requireBuild"),
            (configuration.requireTests, "tests", "requireTests"),
            (configuration.requireStrictSwift, "strictswift", "requireStrictSwift"),
        ].compactMap { required, name, setting in
            guard !required else { return nil }
            return .init(
                name: "\(phase):\(name)",
                status: .skipped,
                detail: "Disabled by recomposition.verification.\(setting)."
            )
        }
    }

    func appendDefaultBuildCommand(
        to commands: inout [RecompositionVerificationCommand],
        phase: String,
        scratch: URL,
        configuration: RecompositionVerificationConfiguration,
        customNames: [String],
        hasPackage: Bool,
        resolutionArguments: [String]
    ) -> RecompositionVerificationResult? {
        guard configuration.requireBuild,
              !customNames.contains(where: { $0.contains("build") }) else {
            return nil
        }
        guard hasPackage else {
            return .init(
                name: "\(phase):build",
                status: .failed,
                detail: "No SwiftPM manifest or configured build command is available."
            )
        }
        commands.append(
            .init(
                name: "swiftpm-build",
                executable: "swift",
                arguments: ["build", "--scratch-path", scratch.path] + resolutionArguments
            )
        )
        return nil
    }

    func appendDefaultTestCommand(
        to commands: inout [RecompositionVerificationCommand],
        checks: inout [RecompositionVerificationResult],
        phase: String,
        workspace: URL,
        scratch: URL,
        configuration: RecompositionVerificationConfiguration,
        customNames: [String],
        hasPackage: Bool,
        resolutionArguments: [String]
    ) -> RecompositionVerificationResult? {
        guard configuration.requireTests,
              !customNames.contains(where: { $0.contains("test") }) else {
            return nil
        }
        guard hasPackage else {
            return configuration.allowMissingTests ? nil : .init(
                name: "\(phase):tests",
                status: .failed,
                detail: "No SwiftPM manifest or configured test command is available."
            )
        }
        let manifest = (try? String(
            contentsOf: workspace.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )) ?? ""
        let hasDeclaredTests = FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent("Tests").path
        ) || manifest.contains(".testTarget")
        guard hasDeclaredTests else {
            if configuration.allowMissingTests {
                checks.append(
                    .init(
                        name: "\(phase):tests",
                        status: .skipped,
                        detail: "No SwiftPM test target was found; allowed by configuration."
                    )
                )
                return nil
            }
            return .init(
                name: "\(phase):tests",
                status: .failed,
                detail: "No SwiftPM test target or configured test command is available."
            )
        }
        commands.append(
            .init(
                name: "swiftpm-test",
                executable: "swift",
                arguments: ["test", "--scratch-path", scratch.path] + resolutionArguments
            )
        )
        return nil
    }

    func appendDefaultStrictSwiftCommand(
        to commands: inout [RecompositionVerificationCommand],
        phase: String,
        configuration: RecompositionVerificationConfiguration,
        customNames: [String]
    ) -> RecompositionVerificationResult? {
        guard configuration.requireStrictSwift,
              !customNames.contains(where: { $0.contains("strictswift") }) else {
            return nil
        }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        guard FileManager.default.fileExists(atPath: executable.path),
              executable.lastPathComponent.hasPrefix("strictswift") else {
            return .init(
                name: "\(phase):strictswift",
                status: .failed,
                detail: "The StrictSwift executable is unavailable and no custom StrictSwift command is configured."
            )
        }
        commands.append(
            .init(
                name: "strictswift-check",
                executable: executable.path,
                arguments: [
                    "check", "--format", "json", "--no-cache", "--no-violation-cache",
                ]
            )
        )
        return nil
    }

    func resolveVerificationCommand(
        _ command: RecompositionVerificationCommand,
        workspace: URL
    ) throws -> ResolvedVerificationCommand {
        let resolvedWorkspace = workspace.resolvingSymlinksInPath().standardizedFileURL
        let workingDirectory = try resolveVerificationWorkingDirectory(
            command.workingDirectory,
            workspace: workspace,
            resolvedWorkspace: resolvedWorkspace
        )
        let executable = try resolveVerificationExecutable(
            command.executable,
            workingDirectory: workingDirectory,
            resolvedWorkspace: resolvedWorkspace
        )
        return ResolvedVerificationCommand(
            executable: executable,
            workingDirectory: workingDirectory
        )
    }

    func resolveVerificationWorkingDirectory(
        _ configured: String?,
        workspace: URL,
        resolvedWorkspace: URL
    ) throws -> URL {
        guard let configured else { return resolvedWorkspace }
        guard !configured.hasPrefix("/") else {
            throw VerificationCommandResolutionError.invalid(
                "Custom command working directories must be project-relative."
            )
        }
        let candidate = workspace.appendingPathComponent(configured).standardizedFileURL
            .resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path == resolvedWorkspace.path ||
                candidate.path.hasPrefix(resolvedWorkspace.path + "/") else {
            throw VerificationCommandResolutionError.invalid(
                "Custom command working directory escapes the shadow workspace."
            )
        }
        return candidate
    }

    func resolveVerificationExecutable(
        _ configured: String,
        workingDirectory: URL,
        resolvedWorkspace: URL
    ) throws -> String {
        guard configured.contains("/"), !configured.hasPrefix("/") else {
            return configured
        }
        let candidate = workingDirectory.appendingPathComponent(configured)
            .standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(resolvedWorkspace.path + "/") else {
            throw VerificationCommandResolutionError.invalid(
                "A project-relative custom executable escapes the shadow workspace."
            )
        }
        return candidate.path
    }

    func executeVerificationCommand(
        _ command: RecompositionVerificationCommand,
        resolved: ResolvedVerificationCommand,
        phase: String,
        workspace: URL,
        allowMissingTests: Bool,
        allowNetworkPackageResolution: Bool
    ) -> ExecutedVerificationCommand {
        var environment = command.environment
        environment["STRICTSWIFT_RECOMPOSITION_WORKSPACE"] = workspace.path
        environment["STRICTSWIFT_RECOMPOSITION_PHASE"] = phase
        let result = VerificationProcessRunner.run(
            executable: resolved.executable,
            arguments: command.arguments,
            workingDirectory: resolved.workingDirectory,
            environment: environment,
            denyNetwork: !allowNetworkPackageResolution,
            timeoutSeconds: command.timeoutSeconds
        )
        var passed = result.exitCode == 0
        var status: RecompositionCheckStatus = passed ? .passed : .failed
        var detail = passed ? "Command completed successfully." : commandFailureDetail(result)
        if command.name == "swiftpm-test", !outputReportsExecutedTests(result.output) {
            passed = allowMissingTests
            status = allowMissingTests ? .skipped : .failed
            detail = allowMissingTests
                ? "SwiftPM reported no executed tests; allowed by configuration."
                : "SwiftPM reported no executed tests; missing tests cause abstention by default."
        }
        return ExecutedVerificationCommand(
            record: .init(
                name: command.name,
                phase: phase,
                executable: command.executable,
                arguments: command.arguments,
                exitCode: result.exitCode,
                outputSHA256: SHA256Digest.hexDigest(result.output),
                durationSeconds: result.durationSeconds
            ),
            check: .init(
                name: "\(phase):\(command.name)",
                status: status,
                detail: detail,
                durationSeconds: result.durationSeconds
            ),
            output: result.output,
            passed: passed
        )
    }

    func runVerificationCommands(
        phase: String,
        workspace: URL,
        scratch: URL,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) -> CommandPhaseResult {
        let preparation = prepareVerificationCommands(
            phase: phase,
            workspace: workspace,
            scratch: scratch,
            configuration: configuration,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
        if let failure = preparation.failure {
            return CommandPhaseResult(
                records: [],
                checks: preparation.checks + [failure],
                outputs: [:],
                failed: true
            )
        }

        var records: [RecompositionCommandRecord] = []
        var checks = preparation.checks
        var outputs: [String: String] = [:]
        for command in preparation.commands {
            let resolved: ResolvedVerificationCommand
            do {
                resolved = try resolveVerificationCommand(command, workspace: workspace)
            } catch {
                checks.append(
                    .init(
                        name: "\(phase):\(command.name)",
                        status: .failed,
                        detail: error.localizedDescription
                    )
                )
                return CommandPhaseResult(
                    records: records,
                    checks: checks,
                    outputs: outputs,
                    failed: true
                )
            }
            let executed = executeVerificationCommand(
                command,
                resolved: resolved,
                phase: phase,
                workspace: workspace,
                allowMissingTests: configuration.allowMissingTests,
                allowNetworkPackageResolution: allowNetworkPackageResolution
            )
            records.append(executed.record)
            checks.append(executed.check)
            outputs[command.name] = executed.output
            guard executed.passed else {
                return CommandPhaseResult(
                    records: records,
                    checks: checks,
                    outputs: outputs,
                    failed: true
                )
            }
        }
        return CommandPhaseResult(
            records: records,
            checks: checks,
            outputs: outputs,
            failed: false
        )
    }

    func outputReportsExecutedTests(_ output: String) -> Bool {
        output.range(
            of: #"\b(?:Executed|Test run with) [1-9][0-9]* tests?\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    func runAPISurfaceExtraction(
        phase: String,
        workspace: URL,
        scratch: URL,
        allowNetworkPackageResolution: Bool,
        customOutputs: [String: String]
    ) -> APISurfaceResult {
        let customAPINames = customOutputs.keys.filter {
            let lower = $0.lowercased()
            return lower.contains("api") || lower.contains("symbol-graph")
        }
        if !customAPINames.isEmpty {
            return APISurfaceResult(
                digest: outputDigest(
                    customOutputs,
                    names: customAPINames,
                    workspace: workspace,
                    scratch: scratch
                ),
                records: [],
                checks: [
                    .init(
                        name: "\(phase):public-api-surface",
                        status: .passed,
                        detail: "Captured normalized output from configured API command(s)."
                    ),
                ],
                failed: false
            )
        }
        return runSwiftPMAPISurfaceExtraction(
            phase: phase,
            workspace: workspace,
            scratch: scratch,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
    }

    func runSwiftPMAPISurfaceExtraction(
        phase: String,
        workspace: URL,
        scratch: URL,
        allowNetworkPackageResolution: Bool
    ) -> APISurfaceResult {
        let packageManifest = workspace.appendingPathComponent("Package.swift")
        guard FileManager.default.fileExists(atPath: packageManifest.path) else {
            return APISurfaceResult(
                digest: nil,
                records: [],
                checks: [
                    .init(
                        name: "\(phase):public-api-surface",
                        status: .failed,
                        detail: "Public API verification requires SwiftPM or a configured API command."
                    ),
                ],
                failed: true
            )
        }
        let resolutionArguments = allowNetworkPackageResolution
            ? []
            : ["--disable-sandbox", "--disable-automatic-resolution"]
        let arguments = [
            "package", "--scratch-path", scratch.path,
        ] + resolutionArguments + [
            "dump-symbol-graph", "--skip-synthesized-members",
            "--omit-extension-block-symbols",
        ]
        let result = VerificationProcessRunner.run(
            executable: "swift",
            arguments: arguments,
            workingDirectory: workspace,
            denyNetwork: !allowNetworkPackageResolution,
            timeoutSeconds: 1_800
        )
        let record = RecompositionCommandRecord(
            name: "swiftpm-dump-symbol-graph",
            phase: phase,
            executable: "swift",
            arguments: arguments,
            exitCode: result.exitCode,
            outputSHA256: SHA256Digest.hexDigest(result.output),
            durationSeconds: result.durationSeconds
        )
        guard result.exitCode == 0,
              let digest = normalizedSymbolGraphDigest(under: scratch) else {
            return APISurfaceResult(
                digest: nil,
                records: [record],
                checks: [
                    .init(
                        name: "\(phase):public-api-surface",
                        status: .failed,
                        detail: result.exitCode == 0
                            ? "No symbol graph output was produced."
                            : commandFailureDetail(result),
                        durationSeconds: result.durationSeconds
                    ),
                ],
                failed: true
            )
        }
        return APISurfaceResult(
            digest: digest,
            records: [record],
            checks: [
                .init(
                    name: "\(phase):public-api-surface",
                    status: .passed,
                    detail: "Captured normalized SwiftPM public symbol graphs.",
                    durationSeconds: result.durationSeconds
                ),
            ],
            failed: false
        )
    }

    func applyToShadow(
        _ operations: [RecompositionOperation],
        projectRoot: URL
    ) throws {
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        for operation in operations {
            let url = try resolver.containedURL(
                for: operation.path,
                allowMissingLeaf: operation.kind == .create
            )
            let currentData = try? Data(contentsOf: url)
            if let expected = operation.expectedSHA256 {
                guard let currentData,
                      SHA256Digest.hexDigest(currentData) == expected else {
                    throw RecompositionError.staleSource(operation.path)
                }
            } else if currentData != nil {
                throw RecompositionError.staleSource(operation.path)
            }
            switch operation.kind {
            case .create, .replace:
                guard let content = operation.newContent,
                      let outputHash = operation.outputSHA256,
                      SHA256Digest.hexDigest(content) == outputHash else {
                    throw RecompositionError.invalidPlan(
                        "invalid rendered output for '\(operation.path)'"
                    )
                }
                let tree = Parser.parse(source: content)
                let checker = RecompositionSyntaxErrorChecker(viewMode: .sourceAccurate)
                checker.walk(tree)
                guard !checker.hasErrors else {
                    throw RecompositionError.verificationFailed(
                        "rendered source does not parse: \(operation.path)"
                    )
                }
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try Data(content.utf8).write(to: url, options: .atomic)
                guard let written = try? Data(contentsOf: url),
                      SHA256Digest.hexDigest(written) == outputHash else {
                    throw RecompositionError.verificationFailed(
                        "rendered output hash mismatch: \(operation.path)"
                    )
                }
            case .delete:
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    func declarationSurfaceDigest(
        paths: [String],
        projectRoot: URL
    ) throws -> String {
        var declarations: [String] = []
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        for path in paths.sorted() {
            let url = try resolver.containedURL(for: path)
            let sourceFile = try SourceFile(url: url)
            let inventory = SourceDocumentInventory(
                sourceFile: sourceFile,
                projectRoot: projectRoot
            )
            declarations.append(
                contentsOf: inventory.items.compactMap { item in
                    if case .importDeclaration = item.kind { return nil }
                    return SHA256Digest.hexDigest(item.coreSource)
                }
            )
        }
        return SHA256Digest.hexDigest(declarations.sorted().joined(separator: "\n"))
    }

    func pathsAfterApplying(
        plan: RecompositionPlan,
        operations: [RecompositionOperation]
    ) -> [String] {
        var paths = Set(plan.sources.map(\.path))
        for operation in operations {
            switch operation.kind {
            case .create, .replace:
                paths.insert(operation.path)
            case .delete:
                paths.remove(operation.path)
            }
        }
        return paths.sorted()
    }

    func shadowDiffMatches(
        originalFileHashes: [String: String],
        operations: [RecompositionOperation],
        shadow: VerificationWorkspace
    ) -> Bool {
        var expected = originalFileHashes
        for operation in operations {
            switch operation.kind {
            case .create, .replace:
                guard let outputSHA256 = operation.outputSHA256 else {
                    return false
                }
                expected[operation.path] = outputSHA256
            case .delete:
                expected.removeValue(forKey: operation.path)
            }
        }
        guard let actual = try? shadow.fileHashes() else {
            return false
        }
        return actual == expected
    }

    func sourceDigest(paths: [String], projectRoot: URL) throws -> String {
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        let lines = try paths.sorted().map { path -> String in
            let data = try Data(contentsOf: resolver.containedURL(for: path))
            return "\(path)|\(SHA256Digest.hexDigest(data))"
        }
        return SHA256Digest.hexDigest(lines.joined(separator: "\n"))
    }

    static func canonicalPlanSHA256(_ plan: RecompositionPlan) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return SHA256Digest.hexDigest(try encoder.encode(plan))
    }

    func normalizedDiagnostics(
        _ outputs: [String: String],
        workspace: URL,
        scratch: URL
    ) -> String {
        let diagnosticLines = outputs.keys.sorted().flatMap { name in
            outputs[name, default: ""].split(separator: "\n").compactMap { line -> String? in
                let value = String(line)
                guard value.contains("error:") || value.contains("warning:") else {
                    return nil
                }
                return normalizeOutput(value, workspace: workspace, scratch: scratch)
            }
        }
        return diagnosticLines.sorted().joined(separator: "\n")
    }

    func outputDigest(
        _ outputs: [String: String],
        names: [String],
        workspace: URL,
        scratch: URL
    ) -> String {
        let normalized = names.sorted().map { name in
            "\(name)\n\(normalizeOutput(outputs[name, default: ""], workspace: workspace, scratch: scratch))"
        }
        return SHA256Digest.hexDigest(normalized.joined(separator: "\n"))
    }

    func normalizeOutput(_ output: String, workspace: URL, scratch: URL) -> String {
        output
            .replacingOccurrences(of: workspace.path, with: "{workspace}")
            .replacingOccurrences(of: scratch.path, with: "{scratch}")
            .split(separator: "\n")
            .filter { !$0.hasPrefix("[") || !$0.contains("/") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func normalizedSymbolGraphDigest(under root: URL) -> String? {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return nil
        }
        var graphs: [String] = []
        for case let url as URL in enumerator
        where url.lastPathComponent.hasSuffix(".symbols.json") ||
                url.pathExtension == "symbolgraph" {
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }
            let normalized = removeSourceLocations(from: object)
            guard let encoded = try? JSONSerialization.data(
                withJSONObject: normalized,
                options: [.sortedKeys]
            ) else {
                continue
            }
            graphs.append(SHA256Digest.hexDigest(encoded))
        }
        guard !graphs.isEmpty else { return nil }
        return SHA256Digest.hexDigest(graphs.sorted().joined(separator: "\n"))
    }

    func removeSourceLocations(from value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            let pairs: [(String, Any)] = dictionary.compactMap { key, value in
                if key == "location" || key == "sourceOrigin" {
                    return nil
                }
                return (key, removeSourceLocations(from: value))
            }
            return Dictionary<String, Any>(uniqueKeysWithValues: pairs)
        }
        if let array = value as? [Any] {
            return array.map(removeSourceLocations)
        }
        return value
    }

    func commandFailureDetail(_ result: VerificationProcessResult) -> String {
        if result.timedOut {
            return "Command timed out."
        }
        let suffix = String(result.output.suffix(4_000))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return suffix.isEmpty
            ? "Command exited with status \(result.exitCode)."
            : "Command exited with status \(result.exitCode): \(suffix)"
    }

}

private final class RecompositionSyntaxErrorChecker: SyntaxVisitor {
    var hasErrors = false

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        if token.presence == .missing {
            hasErrors = true
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: UnexpectedNodesSyntax) -> SyntaxVisitorContinueKind {
        hasErrors = true
        return .skipChildren
    }
}
