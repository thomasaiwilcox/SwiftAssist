import Foundation

/// Read-only planner for deterministic physical source recomposition.
public struct RecompositionEngine: Sendable {
    public static let toolVersion = SwiftAssistVersion.current

    public init() {}

    /// Discovers and parses Swift sources beneath the supplied paths, then
    /// returns a content-addressed plan. No source files are written.
    public func plan(
        paths: [URL],
        projectRoot: URL,
        configuration: Configuration,
        targetName: String? = nil,
        sourceRole: SourceRole? = nil
    ) async throws -> RecompositionPlan {
        let snapshot = try await WorkspaceLoader().load(
            paths: paths,
            projectRoot: projectRoot,
            configuration: configuration,
            authoritativeTarget: targetName,
            authoritativeRole: sourceRole
        )
        return try plan(
            sourceFiles: snapshot.sourceFiles,
            projectRoot: projectRoot,
            configuration: configuration
        )
    }

    /// Uses caller-supplied, already parsed sources. This is the entry point
    /// used by project-scoped rules so normal `check` remains parse-once.
    public func plan(
        sourceFiles: [SourceFile],
        projectRoot: URL,
        configuration: Configuration
    ) throws -> RecompositionPlan {
        try RecompositionPlanner(
            projectRoot: projectRoot,
            configuration: configuration
        ).makePlan(sourceFiles: sourceFiles)
    }

}

struct RecompositionCandidate {
    let configuredFamily: RecompositionFamilyConfiguration?
    let owner: String
    let destination: String
    let inventories: [SourceDocumentInventory]
    let exactOwnerFamily: Bool
    let directoryMoveApproved: Bool
    let suggestionOnly: Bool
    let discoveryEvidence: [String]
}

private struct RecompositionAssessmentContext {
    let candidate: RecompositionCandidate
    let members: [SourceDocumentInventory]
    let movingMembers: [SourceDocumentInventory]
    let destinationInventory: SourceDocumentInventory?
    let topologies: [RecompositionResolvedTopology]
    let target: String
    let modules: [String]
    let module: String
    let role: SourceRole
    let provenance: RecompositionTopologyProvenance
    let importSets: Set<Set<String>>
    let destinationDeclaresOwner: Bool
}

struct RecompositionPlanner {
    private let projectRoot: URL
    private let configuration: Configuration
    private let topologyResolver: RecompositionTopologyResolver

    init(
        projectRoot: URL,
        configuration: Configuration,
        projectEvidenceTargets: [String: String] = [:]
    ) {
        self.projectRoot = projectRoot.standardizedFileURL
        self.configuration = configuration
        self.topologyResolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: configuration.recomposition,
            projectEvidenceTargets: projectEvidenceTargets
        )
    }

    func makePlan(sourceFiles: [SourceFile]) throws -> RecompositionPlan {
        let inventories = sourceFiles
            .map { SourceDocumentInventory(sourceFile: $0, projectRoot: projectRoot) }
            .sorted { $0.relativePath < $1.relativePath }
        let topologyByPath = Dictionary(uniqueKeysWithValues: inventories.map {
            ($0.relativePath, topologyResolver.resolve($0))
        })

        let configured = configuredCandidates(
            inventories: inventories,
            topologyByPath: topologyByPath
        )
        let configuredPaths = Set(configured.flatMap { $0.inventories.map(\.relativePath) })

        var candidates = configured
        if configuration.recomposition.inference == .ownerAndName {
            let exact = inferredExactCandidates(
                inventories: inventories.filter {
                    !configuredPaths.contains($0.relativePath)
                },
                topologyByPath: topologyByPath
            )
            candidates.append(contentsOf: exact)
            let exactPaths = configuredPaths.union(
                exact.flatMap { $0.inventories.map(\.relativePath) }
            )
            candidates.append(
                contentsOf: inferredReviewCandidates(
                    inventories: inventories.filter {
                        !exactPaths.contains($0.relativePath)
                    },
                    topologyByPath: topologyByPath
                )
            )
        }

        var families: [RecompositionFamily] = []
        var operations: [RecompositionOperation] = []
        for candidate in candidates.sorted(by: Self.candidateOrder) {
            let result = assessAndRender(
                candidate,
                topologyByPath: topologyByPath
            )
            families.append(result.family)
            operations.append(contentsOf: result.operations)
        }
        families.sort { $0.id < $1.id }
        operations.sort { $0.id < $1.id }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let configurationHash = SHA256Digest.hexDigest(try encoder.encode(configuration))
        let moduleByPath = Dictionary(uniqueKeysWithValues: inventories.map {
            (
                $0.relativePath,
                Self.moduleName(
                    for: $0,
                    fallback: topologyByPath[$0.relativePath]?.target ?? "Unknown"
                )
            )
        })
        let topologyLines = topologyByPath.sorted { $0.key < $1.key }.map {
            path, topology in
            let module = moduleByPath[path] ?? topology.target
            return "\(path)|\(topology.target)|\(module)|\(topology.role.rawValue)|\(topology.provenance.rawValue)"
        }
        let snapshotLines = inventories.map {
            "\($0.relativePath)|\($0.sourceFile.contentSHA256)"
        }
        let sourceSnapshots = try inventories.map { inventory in
            guard let topology = topologyByPath[inventory.relativePath] else {
                throw RecompositionError.unavailableTopology(inventory.relativePath)
            }
            return RecompositionSourceSnapshot(
                path: inventory.relativePath,
                sha256: inventory.sourceFile.contentSHA256,
                target: topology.target,
                module: Self.moduleName(for: inventory, fallback: topology.target),
                sourceRole: topology.role,
                topologyProvenance: topology.provenance
            )
        }
        return RecompositionPlan(
            toolVersion: RecompositionEngine.toolVersion,
            projectRootSHA256: SHA256Digest.hexDigest(projectRoot.path),
            configurationSHA256: configurationHash,
            topologySHA256: SHA256Digest.hexDigest(topologyLines.joined(separator: "\n")),
            sourceSnapshotSHA256: SHA256Digest.hexDigest(snapshotLines.joined(separator: "\n")),
            sources: sourceSnapshots,
            families: families,
            operations: operations,
            warnings: topologyByPath.values.contains(where: { !$0.isAuthoritative })
                ? ["Some source topology was inferred conventionally; those families cannot be automatic."]
                : []
        )
    }

    private func configuredCandidates(
        inventories: [SourceDocumentInventory],
        topologyByPath: [String: RecompositionResolvedTopology]
    ) -> [RecompositionCandidate] {
        configuration.recomposition.families.compactMap { family in
            var members = inventories.filter {
                RecompositionTopologyResolver.matchesAny(
                    $0.relativePath,
                    patterns: family.include
                ) && !RecompositionTopologyResolver.matchesAny(
                    $0.relativePath,
                    patterns: family.exclude
                )
            }
            if let destination = inventories.first(where: {
                $0.relativePath == family.destination
            }), !members.contains(where: { $0.relativePath == destination.relativePath }) {
                members.append(destination)
            }
            members.sort { $0.relativePath < $1.relativePath }
            guard !members.isEmpty else { return nil }
            let owner = family.owner ??
                members.first(where: { $0.relativePath == family.destination })?
                    .topLevelNominalNames.sorted().first ??
                family.id
            let exact = members.allSatisfy { inventory in
                inventory.relativePath == family.destination ||
                    Self.isExactExtensionFragment(inventory, owner: owner)
            }
            return RecompositionCandidate(
                configuredFamily: family,
                owner: owner,
                destination: family.destination,
                inventories: members,
                exactOwnerFamily: exact,
                directoryMoveApproved: true,
                suggestionOnly: false,
                discoveryEvidence: [
                    "Explicit family '\(family.id)' overrides filename inference.",
                    "Configured policy is '\(family.policy.rawValue)'."
                ]
            )
        }
    }

    private func inferredExactCandidates(
        inventories: [SourceDocumentInventory],
        topologyByPath: [String: RecompositionResolvedTopology]
    ) -> [RecompositionCandidate] {
        let rootsByOwner = Dictionary(grouping: inventories.flatMap { inventory in
            inventory.topLevelNominalNames.compactMap { owner -> (String, SourceDocumentInventory)? in
                guard inventory.sourceFile.url.deletingPathExtension().lastPathComponent == owner,
                      Self.isUpperCamelIdentifier(owner) else {
                    return nil
                }
                return (owner, inventory)
            }
        }, by: \.0)

        let rootOwners = Set(rootsByOwner.keys)
        let ownerTrie = FilenamePrefixTrie(values: Array(rootOwners))
        var fragmentsByOwner: [String: [SourceDocumentInventory]] = [:]
        for inventory in inventories {
            let stem = inventory.sourceFile.url.deletingPathExtension().lastPathComponent
            guard let owner = ownerTrie.longestPrefix(of: stem),
                  stem != owner,
                  Self.isOwnerExtensionFragment(inventory, owner: owner) else {
                continue
            }
            fragmentsByOwner[owner, default: []].append(inventory)
        }

        return rootsByOwner.keys.sorted().compactMap { owner in
            guard let rootPairs = rootsByOwner[owner], rootPairs.count == 1,
                  let root = rootPairs.first?.1 else {
                return nil
            }
            let rootTopology = topologyByPath[root.relativePath]
            let fragments = fragmentsByOwner[owner, default: []].filter {
                topologyByPath[$0.relativePath]?.target == rootTopology?.target &&
                    topologyByPath[$0.relativePath]?.role == rootTopology?.role &&
                    $0.sourceFile.url.deletingLastPathComponent().standardizedFileURL ==
                    root.sourceFile.url.deletingLastPathComponent().standardizedFileURL
            }
            var members = [root] + fragments
            members = Dictionary(uniqueKeysWithValues: members.map {
                ($0.relativePath, $0)
            }).values.sorted { $0.relativePath < $1.relativePath }
            guard members.count >= configuration.recomposition.minimumFragments else {
                return nil
            }
            guard members.reduce(0, { $0 + $1.lineCount }) <=
                    configuration.recomposition.maximumLines(in: configuration) else {
                // Large owners are routed into bounded, review-only prefix
                // subfamilies instead of producing one blocked monolith.
                return nil
            }
            return RecompositionCandidate(
                configuredFamily: nil,
                owner: owner,
                destination: root.relativePath,
                inventories: members,
                exactOwnerFamily: true,
                directoryMoveApproved: false,
                suggestionOnly: false,
                discoveryEvidence: [
                    "Canonical root '\(root.relativePath)' declares '\(owner)'.",
                    "\(fragments.count) filename-prefixed files contain only '\(owner)' extension blocks."
                ]
            )
        }
    }

    private func inferredReviewCandidates(
        inventories: [SourceDocumentInventory],
        topologyByPath: [String: RecompositionResolvedTopology]
    ) -> [RecompositionCandidate] {
        let rootPairs = inventories.flatMap { inventory in
            inventory.topLevelNominalNames.compactMap { name in
                inventory.sourceFile.url.deletingPathExtension().lastPathComponent == name
                    ? (name, inventory)
                    : nil
            }
        }
        let rootGroups = Dictionary(grouping: rootPairs, by: \.0)
        let localRoots = Dictionary(uniqueKeysWithValues: rootGroups.compactMap { owner, pairs in
            pairs.count == 1 ? (owner, pairs[0].1) : nil
        })
        var anchors = Dictionary(uniqueKeysWithValues: localRoots.map {
            owner, root in (owner, (owner: owner, root: root))
        })
        let derivedAnchorPairs = localRoots.compactMap {
            owner, root -> (String, String, SourceDocumentInventory)? in
            let tokens = Self.upperCamelTokens(owner)
            guard tokens.count >= 3 else { return nil }
            return (tokens.dropLast().joined(), owner, root)
        }
        let derivedAnchorGroups = Dictionary(grouping: derivedAnchorPairs, by: \.0)
        for (key, values) in derivedAnchorGroups where
            anchors[key] == nil && values.count == 1 {
            anchors[key] = (owner: values[0].1, root: values[0].2)
        }
        let trie = FilenamePrefixTrie(values: Array(anchors.keys))
        var byAnchor: [String: [SourceDocumentInventory]] = [:]
        for inventory in inventories {
            let stem = inventory.sourceFile.url.deletingPathExtension().lastPathComponent
            guard let anchor = trie.longestProperPrefix(of: stem),
                  inventory.relativePath != anchors[anchor]?.root.relativePath else {
                continue
            }
            byAnchor[anchor, default: []].append(inventory)
        }

        var results: [RecompositionCandidate] = []
        let maximumLines = configuration.recomposition.maximumLines(in: configuration)
        for anchor in byAnchor.keys.sorted() {
            guard let owner = anchors[anchor]?.owner,
                  let root = anchors[anchor]?.root,
                  let rootTopology = topologyByPath[root.relativePath] else {
                continue
            }
            // A protocol plus similarly named helper types is an architectural
            // seam, not evidence of physical fragmentation.
            guard !root.topLevelProtocolNames.contains(owner) else { continue }
            let siblings = byAnchor[anchor, default: []].filter {
                topologyByPath[$0.relativePath]?.target == rootTopology.target &&
                    topologyByPath[$0.relativePath]?.role == rootTopology.role &&
                    $0.sourceFile.url.deletingLastPathComponent() ==
                    root.sourceFile.url.deletingLastPathComponent()
            }
            let all = [root] + siblings
            guard all.count >= configuration.recomposition.minimumFragments else { continue }

            if all.reduce(0, { $0 + $1.lineCount }) <= maximumLines {
                results.append(
                    reviewCandidate(owner: owner, root: root, members: all)
                )
            } else {
                results.append(
                    contentsOf: boundedSubfamilies(
                        owner: owner,
                        root: root,
                        siblings: siblings,
                        filenameAnchor: anchor,
                        maximumLines: maximumLines
                    )
                )
            }
        }
        return results
    }

    private func reviewCandidate(
        owner: String,
        root: SourceDocumentInventory,
        members: [SourceDocumentInventory]
    ) -> RecompositionCandidate {
        let hasCommentOnlyAnchor = members.contains {
            $0.relativePath != root.relativePath && $0.movableItems.isEmpty
        }
        return RecompositionCandidate(
            configuredFamily: nil,
            owner: owner,
            destination: root.relativePath,
            inventories: members.sorted { $0.relativePath < $1.relativePath },
            exactOwnerFamily: false,
            directoryMoveApproved: false,
            suggestionOnly: hasCommentOnlyAnchor,
            discoveryEvidence: [
                "Filename prefix cluster is anchored by local owner '\(owner)'.",
                hasCommentOnlyAnchor
                    ? "A comment-only anchor informs grouping but does not authorize file deletion."
                    : "The files mix owners or sibling declarations, so the cohesion decision requires review."
            ]
        )
    }

    private func boundedSubfamilies(
        owner: String,
        root: SourceDocumentInventory,
        siblings: [SourceDocumentInventory],
        filenameAnchor: String,
        maximumLines: Int
    ) -> [RecompositionCandidate] {
        var groups: [String: [SourceDocumentInventory]] = [:]
        for sibling in siblings {
            let stem = sibling.sourceFile.url.deletingPathExtension().lastPathComponent
            let suffix = String(stem.dropFirst(filenameAnchor.count))
            let tokens = Self.upperCamelTokens(suffix)
            guard let first = tokens.first else { continue }
            groups[first, default: []].append(sibling)
        }
        return groups.keys.sorted().compactMap { key in
            let members = groups[key, default: []]
            guard members.count >= configuration.recomposition.minimumFragments,
                  members.reduce(0, { $0 + $1.lineCount }) <= maximumLines else {
                return nil
            }
            // A bounded partition is a suggestion only. It intentionally does
            // not absorb the canonical root or produce write operations.
            return RecompositionCandidate(
                configuredFamily: nil,
                owner: "\(owner).\(key)",
                destination: root.relativePath,
                inventories: members.sorted { $0.relativePath < $1.relativePath },
                exactOwnerFamily: false,
                directoryMoveApproved: false,
                suggestionOnly: true,
                discoveryEvidence: [
                    "The '\(owner)' cluster exceeds \(maximumLines) lines.",
                    "This bounded '\(key)' subfamily is review-only and does not propose a monolithic owner file."
                ]
            )
        }
    }

    private func assessAndRender(
        _ candidate: RecompositionCandidate,
        topologyByPath: [String: RecompositionResolvedTopology]
    ) -> (family: RecompositionFamily, operations: [RecompositionOperation]) {
        let context = makeAssessmentContext(
            candidate,
            topologyByPath: topologyByPath
        )

        var evidence = candidate.discoveryEvidence
        var cautions: [String] = []
        var blockers: [String] = []
        var protections: [String] = []

        validateContainedPaths(context, blockers: &blockers)
        collectProtections(context, protections: &protections)
        validateTopology(context, blockers: &blockers)
        validateMechanicalBoundaries(
            context,
            blockers: &blockers,
            protections: &protections
        )
        validateCollisionSafety(context, blockers: &blockers)

        validateDestination(
            context,
            cautions: &cautions,
            blockers: &blockers
        )

        let renderedContent = render(
            context,
            blockers: &blockers,
            protections: protections
        )

        let metrics = makeMetrics(
            context,
            renderedContent: renderedContent,
            blockers: &blockers
        )
        let assessment = makeAssessment(
            context,
            metrics: metrics,
            blockers: blockers,
            protections: protections,
            evidence: &evidence
        )

        let familyID = context.candidate.configuredFamily?.id ??
            Self.stableFamilyID(
                target: context.target,
                owner: context.candidate.owner,
                destination: context.candidate.destination
            )
        let operations = makeOperations(
            context,
            assessment: assessment,
            renderedContent: renderedContent,
            familyID: familyID
        )

        let family = makeFamily(
            context,
            topologyByPath: topologyByPath,
            familyID: familyID,
            assessment: assessment,
            evidence: evidence,
            cautions: cautions,
            blockers: blockers + protections,
            metrics: metrics,
            operations: operations
        )
        return (family, operations)
    }

    private func makeAssessmentContext(
        _ candidate: RecompositionCandidate,
        topologyByPath: [String: RecompositionResolvedTopology]
    ) -> RecompositionAssessmentContext {
        let members = candidate.inventories.sorted { $0.relativePath < $1.relativePath }
        let destinationInventory = members.first {
            $0.relativePath == candidate.destination
        }
        let topologies = members.compactMap { topologyByPath[$0.relativePath] }
        let target = candidate.configuredFamily?.target ??
            topologies.first?.target ?? "Unknown"
        let modules = members.map {
            Self.moduleName(
                for: $0,
                fallback: topologyByPath[$0.relativePath]?.target ?? target
            )
        }
        let module = Set(modules).count == 1 ? modules.first ?? "Unknown" : "Unknown"
        let provenance = topologies.map(\.provenance).min {
            Self.provenanceRank($0) < Self.provenanceRank($1)
        } ?? .conventional
        return RecompositionAssessmentContext(
            candidate: candidate,
            members: members,
            movingMembers: members.filter { $0.relativePath != candidate.destination },
            destinationInventory: destinationInventory,
            topologies: topologies,
            target: target,
            modules: modules,
            module: module,
            role: topologies.first?.role ?? .production,
            provenance: provenance,
            importSets: Set(members.map { Set($0.imports.map(\.source)) }),
            destinationDeclaresOwner: destinationInventory?.topLevelNominalNames
                .contains(candidate.owner) == true
        )
    }

    private func validateContainedPaths(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String]
    ) {
        do {
            _ = try topologyResolver.containedURL(
                for: context.candidate.destination,
                allowMissingLeaf: context.destinationInventory == nil
            )
            for member in context.members {
                _ = try topologyResolver.containedURL(for: member.relativePath)
            }
        } catch {
            blockers.append("A member or destination path escapes the project root.")
        }
    }

    private func collectProtections(
        _ context: RecompositionAssessmentContext,
        protections: inout [String]
    ) {
        if context.candidate.configuredFamily?.policy == .protected {
            protections.append("The project configuration marks this family as protected.")
        }
        if configuration.recomposition.protectedSymbols.contains(context.candidate.owner) {
            protections.append("The owner is listed in recomposition.protectedSymbols.")
        }
        if context.members.contains(where: {
            RecompositionTopologyResolver.matchesAny(
                $0.relativePath,
                patterns: configuration.recomposition.protectedPaths
            )
        }) {
            protections.append("At least one member matches recomposition.protectedPaths.")
        }
    }

    private func validateTopology(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String]
    ) {
        let targets = Set(context.topologies.map(\.target))
        if context.topologies.count != context.members.count || targets.count != 1 {
            blockers.append("Members do not have one resolved target.")
        }
        if let configuredTarget = context.candidate.configuredFamily?.target,
           targets != Set([configuredTarget]) {
            blockers.append(
                "Configured target '\(configuredTarget)' does not match authoritative member target membership."
            )
        }
        if Set(context.modules).count != 1 {
            blockers.append("Members do not have one resolved Swift module.")
        }
        if Set(context.topologies.map(\.role)).count != 1 {
            blockers.append("Members cross production and test roles.")
        }
        if context.topologies.contains(where: { !$0.isAuthoritative }) {
            blockers.append("Authoritative target membership is unavailable.")
        }
        let directories = Set(context.members.map {
            $0.sourceFile.url.deletingLastPathComponent().standardizedFileURL.path
        })
        if !context.candidate.directoryMoveApproved, directories.count != 1 {
            blockers.append("Inferred families may not cross directories.")
        }
    }

    private func validateMechanicalBoundaries(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String],
        protections: inout [String]
    ) {
        if context.members.contains(where: \.hasGeneratedBoundary) {
            protections.append("Generated source boundaries are preserved.")
        }
        if context.members.contains(where: \.hasPlatformCompilation) {
            protections.append("Platform or conditional-compilation boundaries are preserved.")
        }
        if context.members.contains(where: \.hasMacroBoundary) {
            protections.append("Macro expansion boundaries are preserved.")
        }
        if context.movingMembers.contains(where: \.hasSourceLocationLiteral) {
            blockers.append("A source-location literal would change value after moving.")
        }
        if context.movingMembers.contains(where: {
            RecompositionRenderer.hasUnsupportedImportComments(
                in: $0,
                owner: context.candidate.owner,
                layoutPolicy: configuration.recomposition.rewriteLayoutComments
            )
        }) {
            blockers.append(
                "A moved file has an import-attached comment that cannot be preserved mechanically."
            )
        }
        let movingItems = context.movingMembers.flatMap(\.items)
        if movingItems.contains(where: Self.isOperatorOrPrecedenceGroup) {
            blockers.append("Operator or precedence-group declarations cannot be recomposed.")
        }
        if movingItems.contains(where: Self.isTopLevelExecutableStatement) {
            blockers.append("Top-level executable statements cannot be recomposed.")
        }
        if !context.candidate.suggestionOnly,
           context.movingMembers.contains(where: { $0.movableItems.isEmpty }) {
            blockers.append(
                "A standalone import/comment anchor contains no declaration to move and cannot be deleted."
            )
        }
        if context.movingMembers.flatMap(\.extensionFacts).contains(where: {
            $0.hasConformance || $0.hasGenericWhereClause || $0.hasConditionalCompilation
        }) {
            protections.append("Conformance, conditional, and constrained extensions are intentional seams.")
        }
    }

    private func validateCollisionSafety(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String]
    ) {
        if Set(context.members.compactMap(\.legalHeader)).count > 1 {
            blockers.append("Legal headers differ across family members.")
        }
        if Self.hasPrivateCollision(context.members) {
            blockers.append("Moving declarations would combine duplicate private/fileprivate symbol names.")
        }
        if Self.hasTopLevelCollision(context.members) {
            blockers.append("Moving declarations would introduce a top-level name collision.")
        }
    }

    private func validateDestination(
        _ context: RecompositionAssessmentContext,
        cautions: inout [String],
        blockers: inout [String]
    ) {
        if context.importSets.count > 1 {
            cautions.append(
                "Import sets differ; semantic reference and overload-resolution verification is required."
            )
        }
        if !context.candidate.exactOwnerFamily {
            cautions.append(
                "This prefix cluster contains mixed owners or sibling declarations; review its responsibility boundary."
            )
        }
        if !context.destinationDeclaresOwner {
            cautions.append(
                "The destination does not declare the exact owner; the family cannot be automatically eligible."
            )
        }
        if context.destinationInventory == nil,
           context.candidate.configuredFamily == nil,
           !context.candidate.suggestionOnly {
            blockers.append("A destination may be created only by explicit family configuration.")
        }
        guard context.destinationInventory == nil,
              !context.candidate.suggestionOnly else {
            return
        }
        guard let topology = topologyResolver.authoritativeTopology(
            forNewPath: context.candidate.destination
        ) else {
            blockers.append(
                "Authoritative project-system membership is unavailable for the new destination."
            )
            return
        }
        if topology.target != context.target || topology.role != context.role {
            blockers.append(
                "The new destination does not belong to the family target and source role."
            )
        }
    }

    private func render(
        _ context: RecompositionAssessmentContext,
        blockers: inout [String],
        protections: [String]
    ) -> String? {
        guard blockers.isEmpty,
              protections.isEmpty,
              !context.candidate.suggestionOnly else {
            return nil
        }
        switch RecompositionRenderer.render(
            candidate: context.candidate,
            destination: context.destinationInventory,
            layoutPolicy: configuration.recomposition.rewriteLayoutComments
        ) {
        case .success(let content):
            return content
        case .failure(let detail):
            blockers.append(detail)
            return nil
        }
    }

    private func makeMetrics(
        _ context: RecompositionAssessmentContext,
        renderedContent: String?,
        blockers: inout [String]
    ) -> RecompositionMetrics {
        let totalLines = context.members.reduce(0) { $0 + $1.lineCount }
        let outputLines = renderedContent?.split(
            separator: "\n",
            omittingEmptySubsequences: false
        ).count ?? totalLines
        let maximumLines = configuration.recomposition.maximumLines(in: configuration)
        if outputLines > maximumLines {
            blockers.append(
                "The destination would contain \(outputLines) lines, exceeding the configured \(maximumLines)-line limit."
            )
        }
        return RecompositionMetrics(
            sourceFileCountBefore: context.members.count,
            sourceFileCountAfter: renderedContent == nil && !context.candidate.suggestionOnly
                ? context.members.count
                : 1,
            totalLinesBefore: totalLines,
            destinationLinesAfter: outputLines
        )
    }

    private func makeAssessment(
        _ context: RecompositionAssessmentContext,
        metrics: RecompositionMetrics,
        blockers: [String],
        protections: [String],
        evidence: inout [String]
    ) -> RecompositionAssessment {
        if !blockers.isEmpty {
            return .blocked
        }
        if !protections.isEmpty {
            return .protected
        }
        guard context.candidate.exactOwnerFamily,
              context.destinationDeclaresOwner,
              context.importSets.count == 1,
              metrics.traversalReduction >= 2 else {
            return .review
        }
        evidence.append("Every automatic hard predicate is satisfied.")
        evidence.append("Source traversal decreases by \(metrics.traversalReduction) files.")
        return .automatic
    }

    private func makeFamily(
        _ context: RecompositionAssessmentContext,
        topologyByPath: [String: RecompositionResolvedTopology],
        familyID: String,
        assessment: RecompositionAssessment,
        evidence: [String],
        cautions: [String],
        blockers: [String],
        metrics: RecompositionMetrics,
        operations: [RecompositionOperation]
    ) -> RecompositionFamily {
        let members = context.members.map { inventory in
            let topology = topologyByPath[inventory.relativePath]
            return RecompositionMember(
                path: inventory.relativePath,
                sha256: inventory.sourceFile.contentSHA256,
                lineCount: inventory.lineCount,
                target: topology?.target ?? "Unknown",
                module: Self.moduleName(
                    for: inventory,
                    fallback: topology?.target ?? "Unknown"
                ),
                sourceRole: topology?.role ?? .production,
                ranges: inventory.items.map(\.range)
            )
        }
        return RecompositionFamily(
            id: familyID,
            owner: context.candidate.owner,
            target: context.target,
            module: context.module,
            sourceRole: context.role,
            topologyProvenance: context.provenance,
            destination: context.candidate.destination,
            members: members,
            assessment: assessment,
            evidence: evidence.sorted(),
            cautions: cautions.sorted(),
            blockers: blockers.sorted(),
            metrics: metrics,
            operationIDs: operations.map(\.id).sorted()
        )
    }

    private func makeOperations(
        _ context: RecompositionAssessmentContext,
        assessment: RecompositionAssessment,
        renderedContent: String?,
        familyID: String
    ) -> [RecompositionOperation] {
        guard assessment == .automatic || assessment == .review,
              let renderedContent,
              context.destinationInventory?.source != renderedContent ||
                !context.movingMembers.isEmpty else {
            return []
        }
        let kind: RecompositionOperationKind =
            context.destinationInventory == nil ? .create : .replace
        var operations = [
            RecompositionOperation(
                id: "\(familyID):\(kind.rawValue):\(context.candidate.destination)",
                familyID: familyID,
                kind: kind,
                path: context.candidate.destination,
                expectedSHA256: context.destinationInventory?.sourceFile.contentSHA256,
                outputSHA256: SHA256Digest.hexDigest(renderedContent),
                newContent: renderedContent
            )
        ]
        operations.append(contentsOf: context.movingMembers.map { member in
            RecompositionOperation(
                id: "\(familyID):delete:\(member.relativePath)",
                familyID: familyID,
                kind: .delete,
                path: member.relativePath,
                expectedSHA256: member.sourceFile.contentSHA256
            )
        })
        return operations
    }

    private static func isOperatorOrPrecedenceGroup(
        _ item: SourceDocumentInventory.Item
    ) -> Bool {
        switch item.kind {
        case .operatorDeclaration, .precedenceGroupDeclaration:
            return true
        default:
            return false
        }
    }

    private static func isTopLevelExecutableStatement(
        _ item: SourceDocumentInventory.Item
    ) -> Bool {
        if case .other = item.kind { return true }
        return false
    }

    private static func isExactExtensionFragment(
        _ inventory: SourceDocumentInventory,
        owner: String
    ) -> Bool {
        let movable = inventory.movableItems
        guard !movable.isEmpty else { return false }
        return movable.allSatisfy {
            guard case .extensionDeclaration(let facts) = $0.kind else { return false }
            return facts.owner == owner &&
                !facts.hasConformance &&
                !facts.hasGenericWhereClause &&
                !facts.hasConditionalCompilation
        }
    }

    private static func isOwnerExtensionFragment(
        _ inventory: SourceDocumentInventory,
        owner: String
    ) -> Bool {
        let movable = inventory.movableItems
        guard !movable.isEmpty else { return false }
        return movable.allSatisfy {
            guard case .extensionDeclaration(let facts) = $0.kind else { return false }
            return facts.owner == owner
        }
    }

    private static func isUpperCamelIdentifier(_ value: String) -> Bool {
        guard value.first?.isUppercase == true else { return false }
        return value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private static func hasPrivateCollision(_ inventories: [SourceDocumentInventory]) -> Bool {
        var observed = Set<String>()
        for inventory in inventories {
            for key in inventory.privateSymbolKeys where !observed.insert(key).inserted {
                return true
            }
        }
        return false
    }

    private static func hasTopLevelCollision(
        _ inventories: [SourceDocumentInventory]
    ) -> Bool {
        var observed = Set<String>()
        for inventory in inventories {
            for name in inventory.topLevelDeclaredNames {
                if !observed.insert(name).inserted {
                    return true
                }
            }
        }
        return false
    }

    private static func stableFamilyID(
        target: String,
        owner: String,
        destination: String
    ) -> String {
        let identity = "\(target)|\(owner)|\(destination)"
        let hash = String(SHA256Digest.hexDigest(identity).prefix(16))
        let ownerSlug = owner.lowercased().map {
            $0.isLetter || $0.isNumber ? String($0) : "-"
        }.joined().split(separator: "-").joined(separator: "-")
        return "\(ownerSlug)-\(hash)"
    }

    private static func candidateOrder(
        _ lhs: RecompositionCandidate,
        _ rhs: RecompositionCandidate
    ) -> Bool {
        if lhs.destination != rhs.destination { return lhs.destination < rhs.destination }
        return lhs.owner < rhs.owner
    }

    private static func provenanceRank(_ provenance: RecompositionTopologyProvenance) -> Int {
        switch provenance {
        case .explicitTarget: return 5
        case .projectEvidence: return 4
        case .swiftPM: return 3
        case .configured: return 2
        case .conventional: return 1
        }
    }

    private static func moduleName(
        for inventory: SourceDocumentInventory,
        fallback: String
    ) -> String {
        let module = inventory.sourceFile.moduleName
        return module == "Unknown" || module.isEmpty ? fallback : module
    }

    private static func upperCamelTokens(_ value: String) -> [String] {
        guard !value.isEmpty else { return [] }
        var tokens: [String] = []
        var current = ""
        for character in value {
            if character.isUppercase, !current.isEmpty {
                tokens.append(current)
                current = String(character)
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }
}

private struct FilenamePrefixTrie {
    private final class Node {
        var children: [Character: Node] = [:]
        var terminal: String?
    }

    private let root = Node()

    init(values: [String]) {
        for value in values {
            var node = root
            for character in value {
                if let existing = node.children[character] {
                    node = existing
                } else {
                    let created = Node()
                    node.children[character] = created
                    node = created
                }
            }
            node.terminal = value
        }
    }

    func longestPrefix(of value: String) -> String? {
        var node = root
        var result: String?
        for character in value {
            guard let next = node.children[character] else { break }
            node = next
            if let terminal = node.terminal {
                result = terminal
            }
        }
        guard let result,
              value == result || value.dropFirst(result.count).first?.isUppercase == true else {
            return nil
        }
        return result
    }

    func longestProperPrefix(of value: String) -> String? {
        var node = root
        var result: String?
        for character in value {
            guard let next = node.children[character] else { break }
            node = next
            if let terminal = node.terminal, terminal != value {
                result = terminal
            }
        }
        guard let result,
              value.dropFirst(result.count).first?.isUppercase == true else {
            return nil
        }
        return result
    }
}
