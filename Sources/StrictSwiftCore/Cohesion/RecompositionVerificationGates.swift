import Foundation

extension RecompositionVerifier {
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
        let replanned = try await RecompositionEngine().plan(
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

}
