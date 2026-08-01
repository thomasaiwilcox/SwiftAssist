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
        try plan.validateContract()
        let root = projectRoot.standardizedFileURL
        let planHash = try Self.canonicalPlanSHA256(plan)
        var checks: [RecompositionVerificationResult] = []
        var commandRecords: [RecompositionCommandRecord] = []

        try validatePlanBindings(
            plan,
            projectRoot: root,
            configuration: configuration
        )
        try validateCanonicalPlanning(
            plan,
            projectRoot: root,
            configuration: configuration
        )
        checks.append(
            .init(
                name: "plan-bindings",
                status: .passed,
                detail: "Plan schema, tool, project, configuration, topology, paths, source hashes, and deterministic operations match a fresh planning pass."
            )
        )

        let selectedFamilies = try selectedFamilies(
            in: plan,
            requested: familyIDs,
            approvals: approvedReviewFamilyIDs
        )
        let selectedIDs = Set(selectedFamilies.map(\.id))
        let operations = plan.operations.filter { selectedIDs.contains($0.familyID) }
        try validateOperationSet(
            operations,
            selectedFamilies: selectedFamilies,
            projectRoot: root
        )
        checks.append(
            .init(
                name: "family-selection",
                status: .passed,
                detail: selectedFamilies.isEmpty
                    ? "No automatically eligible or approved review families were selected."
                    : "Selected \(selectedFamilies.count) family or families with \(operations.count) declared operations."
            )
        )

        let beforeDigest = try sourceDigest(
            paths: plan.sources.map(\.path),
            projectRoot: root
        )
        if selectedFamilies.isEmpty {
            return RecompositionProofBundle(
                planSHA256: planHash,
                selectedFamilyIDs: [],
                approvedReviewFamilyIDs: Array(approvedReviewFamilyIDs),
                approvalProvenance: approvalProvenance,
                checks: checks,
                beforeSourceSnapshotSHA256: beforeDigest,
                afterSourceSnapshotSHA256: beforeDigest,
                appliedOperations: [],
                status: .passed
            )
        }

        let shadow: RecompositionShadowWorkspace
        do {
            shadow = try RecompositionShadowWorkspace.create(projectRoot: root)
        } catch {
            checks.append(
                .init(
                    name: "shadow-workspace",
                    status: .failed,
                    detail: error.localizedDescription
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }
        defer { shadow.cleanup() }
        checks.append(
            .init(
                name: "shadow-workspace",
                status: .passed,
                detail: "Created \(shadow.mode.rawValue) shadow of the exact working tree."
            )
        )
        let shadowFilesBefore: [String: String]
        do {
            shadowFilesBefore = try shadow.fileHashes()
        } catch {
            checks.append(
                .init(
                    name: "shadow-workspace-snapshot",
                    status: .failed,
                    detail: error.localizedDescription
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }

        let scratch = shadow.container.appendingPathComponent("swiftpm-scratch")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let baseline = runVerificationCommands(
            phase: "baseline",
            workspace: shadow.root,
            scratch: scratch,
            configuration: configuration.recomposition.verification,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
        commandRecords.append(contentsOf: baseline.records)
        checks.append(contentsOf: baseline.checks)
        if baseline.failed {
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }

        let baselineAPIDigest: String?
        if configuration.recomposition.verification.requireAPIStability {
            let api = runAPISurfaceExtraction(
                phase: "baseline",
                workspace: shadow.root,
                scratch: scratch,
                allowNetworkPackageResolution: allowNetworkPackageResolution,
                customOutputs: baseline.outputs
            )
            commandRecords.append(contentsOf: api.records)
            checks.append(contentsOf: api.checks)
            if api.failed {
                return failedProof(
                    planHash: planHash,
                    selectedFamilies: selectedFamilies,
                    approvals: approvedReviewFamilyIDs,
                    approvalProvenance: approvalProvenance,
                    checks: checks,
                    commands: commandRecords,
                    beforeDigest: beforeDigest
                )
            }
            baselineAPIDigest = api.digest
        } else {
            baselineAPIDigest = nil
            checks.append(
                .init(
                    name: "public-api-surface",
                    status: .skipped,
                    detail: "Disabled by recomposition.verification.requireAPIStability."
                )
            )
        }

        let declarationDigestBefore = try declarationSurfaceDigest(
            paths: plan.sources.map(\.path),
            projectRoot: shadow.root
        )
        do {
            try applyToShadow(operations, projectRoot: shadow.root)
        } catch {
            checks.append(
                .init(
                    name: "shadow-render",
                    status: .failed,
                    detail: error.localizedDescription
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }
        checks.append(
            .init(
                name: "shadow-render",
                status: .passed,
                detail: "Every changed Swift file parses and matches its planned output hash."
            )
        )

        let pathsAfter = pathsAfterApplying(plan: plan, operations: operations)
        let declarationDigestAfter = try declarationSurfaceDigest(
            paths: pathsAfter,
            projectRoot: shadow.root
        )
        if declarationDigestAfter != declarationDigestBefore {
            checks.append(
                .init(
                    name: "declaration-preservation",
                    status: .failed,
                    detail: "The multiset of source-location-independent declaration bodies changed."
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }
        checks.append(
            .init(
                name: "declaration-preservation",
                status: .passed,
                detail: "All declaration bodies, attributes, and internal order are byte-identical."
            )
        )

        let requiresExternalSemanticFingerprint = selectedFamilies.contains {
            $0.cautions.contains(where: { $0.hasPrefix("Import sets differ") })
        }
        let semanticCommands = configuration.recomposition.verification.commands.filter {
            $0.name.lowercased().contains("semantic-reference")
        }
        if requiresExternalSemanticFingerprint && semanticCommands.isEmpty {
            checks.append(
                .init(
                    name: "semantic-reference-fingerprint",
                    status: .failed,
                    detail: "Import sets differ, but no structured 'semantic-reference' verification command is configured; StrictSwift abstained."
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }

        let post = runVerificationCommands(
            phase: "post-recomposition",
            workspace: shadow.root,
            scratch: scratch,
            configuration: configuration.recomposition.verification,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
        commandRecords.append(contentsOf: post.records)
        checks.append(contentsOf: post.checks)
        if post.failed {
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }

        if normalizedDiagnostics(baseline.outputs, workspace: shadow.root, scratch: scratch) !=
            normalizedDiagnostics(post.outputs, workspace: shadow.root, scratch: scratch) {
            checks.append(
                .init(
                    name: "compiler-diagnostics",
                    status: .failed,
                    detail: "Normalized warning/error diagnostics changed after recomposition."
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }
        checks.append(
            .init(
                name: "compiler-diagnostics",
                status: .passed,
                detail: "Normalized build diagnostics are unchanged."
            )
        )

        if requiresExternalSemanticFingerprint {
            let names = semanticCommands.map(\.name)
            let baselineFingerprint = outputDigest(
                baseline.outputs,
                names: names,
                workspace: shadow.root,
                scratch: scratch
            )
            let postFingerprint = outputDigest(
                post.outputs,
                names: names,
                workspace: shadow.root,
                scratch: scratch
            )
            guard baselineFingerprint == postFingerprint else {
                checks.append(
                    .init(
                        name: "semantic-reference-fingerprint",
                        status: .failed,
                        detail: "The configured semantic reference fingerprint changed."
                    )
                )
                return failedProof(
                    planHash: planHash,
                    selectedFamilies: selectedFamilies,
                    approvals: approvedReviewFamilyIDs,
                    approvalProvenance: approvalProvenance,
                    checks: checks,
                    commands: commandRecords,
                    beforeDigest: beforeDigest
                )
            }
        }
        checks.append(
            .init(
                name: "semantic-reference-fingerprint",
                status: .passed,
                detail: requiresExternalSemanticFingerprint
                    ? "Configured before/after semantic reference fingerprints match."
                    : "Declarations moved under an identical exact import set; reference source and visible imports are unchanged."
            )
        )

        if configuration.recomposition.verification.requireAPIStability {
            let api = runAPISurfaceExtraction(
                phase: "post-recomposition",
                workspace: shadow.root,
                scratch: scratch,
                allowNetworkPackageResolution: allowNetworkPackageResolution,
                customOutputs: post.outputs
            )
            commandRecords.append(contentsOf: api.records)
            checks.append(contentsOf: api.checks)
            guard !api.failed, api.digest == baselineAPIDigest else {
                checks.append(
                    .init(
                        name: "public-api-comparison",
                        status: .failed,
                        detail: "Normalized public symbol graphs/API command output changed."
                    )
                )
                return failedProof(
                    planHash: planHash,
                    selectedFamilies: selectedFamilies,
                    approvals: approvedReviewFamilyIDs,
                    approvalProvenance: approvalProvenance,
                    checks: checks,
                    commands: commandRecords,
                    beforeDigest: beforeDigest
                )
            }
            checks.append(
                .init(
                    name: "public-api-comparison",
                    status: .passed,
                    detail: "Normalized public API surfaces are identical, ignoring source locations."
                )
            )
        }

        if !shadowDiffMatches(
            originalFileHashes: shadowFilesBefore,
            operations: operations,
            shadow: shadow
        ) {
            checks.append(
                .init(
                    name: "declared-diff",
                    status: .failed,
                    detail: "The shadow workspace diff contains a change outside the declared operation set."
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }
        checks.append(
            .init(
                name: "declared-diff",
                status: .passed,
                detail: "The shadow workspace diff contains only declared operations."
            )
        )

        let replanned = try await self.plan(
            paths: [shadow.root],
            projectRoot: shadow.root,
            configuration: configuration
        )
        let nonIdempotent = replanned.families.filter {
            selectedIDs.contains($0.id) && !$0.operationIDs.isEmpty
        }
        if !nonIdempotent.isEmpty {
            checks.append(
                .init(
                    name: "idempotence",
                    status: .failed,
                    detail: "Replanning still proposes operations for: \(nonIdempotent.map(\.id).sorted().joined(separator: ", "))."
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }
        checks.append(
            .init(
                name: "idempotence",
                status: .passed,
                detail: "A second planning pass proposes no operation for the selected families."
            )
        )

        try validateCurrentSourceHashes(plan.sources, projectRoot: root)
        checks.append(
            .init(
                name: "pre-commit-revalidation",
                status: .passed,
                detail: "The real workspace still matches every planned source hash."
            )
        )

        let applied: [String]
        do {
            applied = try RecompositionTransaction.commit(
                operations: operations,
                projectRoot: root
            )
        } catch {
            checks.append(
                .init(
                    name: "atomic-publication",
                    status: .failed,
                    detail: error.localizedDescription
                )
            )
            return failedProof(
                planHash: planHash,
                selectedFamilies: selectedFamilies,
                approvals: approvedReviewFamilyIDs,
                approvalProvenance: approvalProvenance,
                checks: checks,
                commands: commandRecords,
                beforeDigest: beforeDigest
            )
        }
        checks.append(
            .init(
                name: "atomic-publication",
                status: .passed,
                detail: "Published exact operations with a persistent rollback journal."
            )
        )
        let afterDigest = try sourceDigest(paths: pathsAfter, projectRoot: root)
        return RecompositionProofBundle(
            planSHA256: planHash,
            selectedFamilyIDs: Array(selectedIDs),
            approvedReviewFamilyIDs: Array(approvedReviewFamilyIDs),
            approvalProvenance: approvalProvenance,
            checks: checks,
            commands: commandRecords,
            beforeSourceSnapshotSHA256: beforeDigest,
            afterSourceSnapshotSHA256: afterDigest,
            appliedOperations: applied,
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

    func runVerificationCommands(
        phase: String,
        workspace: URL,
        scratch: URL,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) -> CommandPhaseResult {
        var commands = configuration.commands
        var initialChecks: [RecompositionVerificationResult] = []
        if !configuration.requireBuild {
            initialChecks.append(
                .init(
                    name: "\(phase):build",
                    status: .skipped,
                    detail: "Disabled by recomposition.verification.requireBuild."
                )
            )
        }
        if !configuration.requireTests {
            initialChecks.append(
                .init(
                    name: "\(phase):tests",
                    status: .skipped,
                    detail: "Disabled by recomposition.verification.requireTests."
                )
            )
        }
        if !configuration.requireStrictSwift {
            initialChecks.append(
                .init(
                    name: "\(phase):strictswift",
                    status: .skipped,
                    detail: "Disabled by recomposition.verification.requireStrictSwift."
                )
            )
        }
        let customNames = configuration.commands.map { $0.name.lowercased() }
        let hasPackage = FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent("Package.swift").path
        )
        let resolutionArguments = allowNetworkPackageResolution
            ? []
            : ["--disable-sandbox", "--disable-automatic-resolution"]

        if configuration.requireBuild &&
            !customNames.contains(where: { $0.contains("build") }) {
            if hasPackage {
                commands.append(
                    .init(
                        name: "swiftpm-build",
                        executable: "swift",
                        arguments: ["build", "--scratch-path", scratch.path] +
                            resolutionArguments
                    )
                )
            } else {
                return CommandPhaseResult(
                    records: [],
                    checks: initialChecks + [
                        .init(
                            name: "\(phase):build",
                            status: .failed,
                            detail: "No SwiftPM manifest or configured build command is available."
                        ),
                    ],
                    outputs: [:],
                    failed: true
                )
            }
        }
        if configuration.requireTests &&
            !customNames.contains(where: { $0.contains("test") }) {
            if hasPackage {
                let manifest = (try? String(
                    contentsOf: workspace.appendingPathComponent("Package.swift"),
                    encoding: .utf8
                )) ?? ""
                let hasDeclaredTests = FileManager.default.fileExists(
                    atPath: workspace.appendingPathComponent("Tests").path
                ) || manifest.contains(".testTarget")
                if !hasDeclaredTests {
                    if configuration.allowMissingTests {
                        initialChecks.append(
                            .init(
                                name: "\(phase):tests",
                                status: .skipped,
                                detail: "No SwiftPM test target was found; allowed by configuration."
                            )
                        )
                    } else {
                        return CommandPhaseResult(
                            records: [],
                            checks: initialChecks + [
                                .init(
                                    name: "\(phase):tests",
                                    status: .failed,
                                    detail: "No SwiftPM test target or configured test command is available."
                                ),
                            ],
                            outputs: [:],
                            failed: true
                        )
                    }
                } else {
                    commands.append(
                        .init(
                            name: "swiftpm-test",
                            executable: "swift",
                            arguments: ["test", "--scratch-path", scratch.path] +
                                resolutionArguments
                        )
                    )
                }
            } else if !configuration.allowMissingTests {
                return CommandPhaseResult(
                    records: [],
                    checks: initialChecks + [
                        .init(
                            name: "\(phase):tests",
                            status: .failed,
                            detail: "No SwiftPM manifest or configured test command is available."
                        ),
                    ],
                    outputs: [:],
                    failed: true
                )
            }
        }
        if configuration.requireStrictSwift &&
            !customNames.contains(where: { $0.contains("strictswift") }) {
            let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            if FileManager.default.fileExists(atPath: executable.path),
               executable.lastPathComponent.hasPrefix("strictswift") {
                commands.append(
                    .init(
                        name: "strictswift-check",
                        executable: executable.path,
                        arguments: [
                            "check", "--format", "json", "--no-cache",
                            "--no-violation-cache",
                        ]
                    )
                )
            } else {
                return CommandPhaseResult(
                    records: [],
                    checks: initialChecks + [
                        .init(
                            name: "\(phase):strictswift",
                            status: .failed,
                            detail: "The StrictSwift executable is unavailable and no custom StrictSwift command is configured."
                        ),
                    ],
                    outputs: [:],
                    failed: true
                )
            }
        }

        var records: [RecompositionCommandRecord] = []
        var checks = initialChecks
        var outputs: [String: String] = [:]
        let resolvedWorkspace = workspace.resolvingSymlinksInPath().standardizedFileURL
        for command in commands {
            let workingDirectory: URL
            if let configured = command.workingDirectory {
                guard !configured.hasPrefix("/") else {
                    checks.append(
                        .init(
                            name: "\(phase):\(command.name)",
                            status: .failed,
                            detail: "Custom command working directories must be project-relative."
                        )
                    )
                    return CommandPhaseResult(
                        records: records,
                        checks: checks,
                        outputs: outputs,
                        failed: true
                    )
                }
                let candidate = workspace.appendingPathComponent(configured).standardizedFileURL
                let resolvedCandidate = candidate.resolvingSymlinksInPath()
                    .standardizedFileURL
                guard resolvedCandidate.path == resolvedWorkspace.path ||
                        resolvedCandidate.path.hasPrefix(resolvedWorkspace.path + "/") else {
                    checks.append(
                        .init(
                            name: "\(phase):\(command.name)",
                            status: .failed,
                            detail: "Custom command working directory escapes the shadow workspace."
                        )
                    )
                    return CommandPhaseResult(
                        records: records,
                        checks: checks,
                        outputs: outputs,
                        failed: true
                    )
                }
                workingDirectory = resolvedCandidate
            } else {
                workingDirectory = resolvedWorkspace
            }
            let executable: String
            if command.executable.contains("/") && !command.executable.hasPrefix("/") {
                let candidate = workingDirectory.appendingPathComponent(
                    command.executable
                ).standardizedFileURL.resolvingSymlinksInPath()
                guard candidate.path.hasPrefix(resolvedWorkspace.path + "/") else {
                    checks.append(
                        .init(
                            name: "\(phase):\(command.name)",
                            status: .failed,
                            detail: "A project-relative custom executable escapes the shadow workspace."
                        )
                    )
                    return CommandPhaseResult(
                        records: records,
                        checks: checks,
                        outputs: outputs,
                        failed: true
                    )
                }
                executable = candidate.path
            } else {
                executable = command.executable
            }
            var environment = command.environment
            environment["STRICTSWIFT_RECOMPOSITION_WORKSPACE"] = workspace.path
            environment["STRICTSWIFT_RECOMPOSITION_PHASE"] = phase
            let result = RecompositionProcessRunner.run(
                executable: executable,
                arguments: command.arguments,
                workingDirectory: workingDirectory,
                environment: environment,
                denyNetwork: !allowNetworkPackageResolution,
                timeoutSeconds: command.timeoutSeconds
            )
            outputs[command.name] = result.output
            records.append(
                .init(
                    name: command.name,
                    phase: phase,
                    executable: command.executable,
                    arguments: command.arguments,
                    exitCode: result.exitCode,
                    outputSHA256: SHA256Digest.hexDigest(result.output),
                    durationSeconds: result.durationSeconds
                )
            )
            var commandPassed = result.exitCode == 0
            var status: RecompositionCheckStatus = commandPassed ? .passed : .failed
            var detail = commandPassed
                ? "Command completed successfully."
                : commandFailureDetail(result)
            if command.name == "swiftpm-test",
               !outputReportsExecutedTests(result.output) {
                if configuration.allowMissingTests {
                    commandPassed = true
                    status = .skipped
                    detail = "SwiftPM reported no executed tests; allowed by configuration."
                } else {
                    commandPassed = false
                    status = .failed
                    detail = "SwiftPM reported no executed tests; missing tests cause abstention by default."
                }
            }
            checks.append(
                .init(
                    name: "\(phase):\(command.name)",
                    status: status,
                    detail: detail,
                    durationSeconds: result.durationSeconds
                )
            )
            if !commandPassed {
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
        guard FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent("Package.swift").path
        ) else {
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
        let result = RecompositionProcessRunner.run(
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
        shadow: RecompositionShadowWorkspace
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

    func commandFailureDetail(_ result: RecompositionProcessResult) -> String {
        if result.timedOut {
            return "Command timed out."
        }
        let suffix = String(result.output.suffix(4_000))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return suffix.isEmpty
            ? "Command exited with status \(result.exitCode)."
            : "Command exited with status \(result.exitCode): \(suffix)"
    }

    func failedProof(
        planHash: String,
        selectedFamilies: [RecompositionFamily],
        approvals: Set<String>,
        approvalProvenance: [String: String],
        checks: [RecompositionVerificationResult],
        commands: [RecompositionCommandRecord],
        beforeDigest: String
    ) -> RecompositionProofBundle {
        RecompositionProofBundle(
            planSHA256: planHash,
            selectedFamilyIDs: selectedFamilies.map(\.id),
            approvedReviewFamilyIDs: Array(approvals),
            approvalProvenance: approvalProvenance,
            checks: checks,
            commands: commands,
            beforeSourceSnapshotSHA256: beforeDigest,
            afterSourceSnapshotSHA256: beforeDigest,
            appliedOperations: [],
            status: .failed
        )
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
