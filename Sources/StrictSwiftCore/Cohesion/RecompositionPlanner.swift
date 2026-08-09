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

struct RecompositionAssessmentContext {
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
    let projectRoot: URL
    let configuration: Configuration
    let topologyResolver: RecompositionTopologyResolver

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

}
