import Foundation

/// Read-only planner for deterministic physical source recomposition.
public struct RecompositionEngine: Sendable {
    public static let toolVersion = CacheMetadata.currentAnalyzerVersion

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
        let files = try Self.discoverSwiftFiles(paths: paths, projectRoot: projectRoot)
        let classifier = SourceRoleClassifier(
            projectRoot: projectRoot,
            mappings: configuration.advanced.scopeSettings.roleMappings,
            authoritativeRole: sourceRole,
            targetName: targetName
        )
        let sourceFiles = try await withThrowingTaskGroup(
            of: SourceFile.self,
            returning: [SourceFile].self
        ) { group in
            for file in files {
                group.addTask {
                    let classification = try classifier.classify(file)
                    return try SourceFile(
                        url: file,
                        moduleName: targetName ?? classification.targetName ?? "Unknown",
                        classification: classification
                    )
                }
            }
            var parsed: [SourceFile] = []
            parsed.reserveCapacity(files.count)
            for try await sourceFile in group {
                parsed.append(sourceFile)
            }
            return parsed.sorted { $0.path < $1.path }
        }
        return try plan(
            sourceFiles: sourceFiles,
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

    private static func discoverSwiftFiles(paths: [URL], projectRoot: URL) throws -> [URL] {
        let roots = paths.isEmpty ? [projectRoot] : paths
        let resolvedRoot = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        var discovered = Set<URL>()
        let excludedDirectoryNames: Set<String> = [
            ".git", ".build", ".swiftpm", "DerivedData", "Carthage", "Pods"
        ]

        for input in roots {
            let url = input.isFileURL
                ? input.standardizedFileURL
                : projectRoot.appendingPathComponent(input.path).standardizedFileURL
            let resolved = url.resolvingSymlinksInPath()
            guard resolved.path == resolvedRoot.path ||
                    resolved.path.hasPrefix(resolvedRoot.path + "/") else {
                throw RecompositionError.unsafePath(input.path)
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(
                atPath: url.path,
                isDirectory: &isDirectory
            ) else {
                throw CocoaError(.fileNoSuchFile)
            }
            if !isDirectory.boolValue {
                if url.pathExtension == "swift" {
                    discovered.insert(url)
                }
                continue
            }

            guard let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }
            for case let candidate as URL in enumerator {
                let values = try candidate.resourceValues(
                    forKeys: [.isDirectoryKey, .isRegularFileKey]
                )
                if values.isDirectory == true,
                   excludedDirectoryNames.contains(candidate.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                if values.isRegularFile == true, candidate.pathExtension == "swift" {
                    let resolvedCandidate = candidate.resolvingSymlinksInPath()
                    guard resolvedCandidate.path.hasPrefix(resolvedRoot.path + "/") else {
                        throw RecompositionError.unsafePath(candidate.path)
                    }
                    discovered.insert(candidate.standardizedFileURL)
                }
            }
        }
        return discovered.sorted { $0.path < $1.path }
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
        let module = Set(modules).count == 1 ? modules[0] : "Unknown"
        let role = topologies.first?.role ?? .production
        let provenance = topologies.map(\.provenance).min {
            Self.provenanceRank($0) < Self.provenanceRank($1)
        } ?? .conventional

        var evidence = candidate.discoveryEvidence
        var cautions: [String] = []
        var blockers: [String] = []
        var protections: [String] = []
        let movingMembers = members.filter {
            $0.relativePath != candidate.destination
        }

        do {
            _ = try topologyResolver.containedURL(
                for: candidate.destination,
                allowMissingLeaf: destinationInventory == nil
            )
            for member in members {
                _ = try topologyResolver.containedURL(for: member.relativePath)
            }
        } catch {
            blockers.append("A member or destination path escapes the project root.")
        }
        if candidate.configuredFamily?.policy == .protected {
            protections.append("The project configuration marks this family as protected.")
        }
        if configuration.recomposition.protectedSymbols.contains(candidate.owner) {
            protections.append("The owner is listed in recomposition.protectedSymbols.")
        }
        if members.contains(where: {
            RecompositionTopologyResolver.matchesAny(
                $0.relativePath,
                patterns: configuration.recomposition.protectedPaths
            )
        }) {
            protections.append("At least one member matches recomposition.protectedPaths.")
        }
        if topologies.count != members.count || Set(topologies.map(\.target)).count != 1 {
            blockers.append("Members do not have one resolved target.")
        }
        if let configuredTarget = candidate.configuredFamily?.target,
           Set(topologies.map(\.target)) != Set([configuredTarget]) {
            blockers.append(
                "Configured target '\(configuredTarget)' does not match authoritative member target membership."
            )
        }
        if Set(modules).count != 1 {
            blockers.append("Members do not have one resolved Swift module.")
        }
        if Set(topologies.map(\.role)).count != 1 {
            blockers.append("Members cross production and test roles.")
        }
        if topologies.contains(where: { !$0.isAuthoritative }) {
            blockers.append("Authoritative target membership is unavailable.")
        }
        if !candidate.directoryMoveApproved,
           Set(members.map {
               $0.sourceFile.url.deletingLastPathComponent().standardizedFileURL.path
           }).count != 1 {
            blockers.append("Inferred families may not cross directories.")
        }
        if members.contains(where: \.hasGeneratedBoundary) {
            protections.append("Generated source boundaries are preserved.")
        }
        if members.contains(where: \.hasPlatformCompilation) {
            protections.append("Platform or conditional-compilation boundaries are preserved.")
        }
        if members.contains(where: \.hasMacroBoundary) {
            protections.append("Macro expansion boundaries are preserved.")
        }
        if movingMembers.contains(where: \.hasSourceLocationLiteral) {
            blockers.append("A source-location literal would change value after moving.")
        }
        if movingMembers.contains(where: {
            RecompositionRenderer.hasUnsupportedImportComments(
                in: $0,
                owner: candidate.owner,
                layoutPolicy: configuration.recomposition.rewriteLayoutComments
            )
        }) {
            blockers.append(
                "A moved file has an import-attached comment that cannot be preserved mechanically."
            )
        }
        if movingMembers.flatMap(\.items).contains(where: {
            switch $0.kind {
            case .operatorDeclaration, .precedenceGroupDeclaration:
                return true
            default:
                return false
            }
        }) {
            blockers.append("Operator or precedence-group declarations cannot be recomposed.")
        }
        if movingMembers.flatMap(\.items).contains(where: {
            if case .other = $0.kind { return true }
            return false
        }) {
            blockers.append("Top-level executable statements cannot be recomposed.")
        }
        if !candidate.suggestionOnly,
           movingMembers.contains(where: { $0.movableItems.isEmpty }) {
            blockers.append(
                "A standalone import/comment anchor contains no declaration to move and cannot be deleted."
            )
        }
        if movingMembers.flatMap(\.extensionFacts).contains(where: {
            $0.hasConformance || $0.hasGenericWhereClause || $0.hasConditionalCompilation
        }) {
            protections.append("Conformance, conditional, and constrained extensions are intentional seams.")
        }

        let legalHeaders = Set(members.compactMap(\.legalHeader))
        if legalHeaders.count > 1 {
            blockers.append("Legal headers differ across family members.")
        }
        if Self.hasPrivateCollision(members) {
            blockers.append("Moving declarations would combine duplicate private/fileprivate symbol names.")
        }
        if Self.hasTopLevelCollision(members, destination: candidate.destination) {
            blockers.append("Moving declarations would introduce a top-level name collision.")
        }

        let importSets = Set(members.map { Set($0.imports.map(\.source)) })
        if importSets.count > 1 {
            cautions.append(
                "Import sets differ; semantic reference and overload-resolution verification is required."
            )
        }
        if !candidate.exactOwnerFamily {
            cautions.append(
                "This prefix cluster contains mixed owners or sibling declarations; review its responsibility boundary."
            )
        }
        let destinationDeclaresOwner =
            destinationInventory?.topLevelNominalNames.contains(candidate.owner) == true
        if !destinationDeclaresOwner {
            cautions.append(
                "The destination does not declare the exact owner; the family cannot be automatically eligible."
            )
        }
        if destinationInventory == nil,
           candidate.configuredFamily == nil,
           !candidate.suggestionOnly {
            blockers.append("A destination may be created only by explicit family configuration.")
        }
        if destinationInventory == nil, !candidate.suggestionOnly {
            if let destinationTopology = topologyResolver.authoritativeTopology(
                forNewPath: candidate.destination
            ) {
                if destinationTopology.target != target ||
                    destinationTopology.role != role {
                    blockers.append(
                        "The new destination does not belong to the family target and source role."
                    )
                }
            } else {
                blockers.append(
                    "Authoritative project-system membership is unavailable for the new destination."
                )
            }
        }

        let render = blockers.isEmpty && protections.isEmpty && !candidate.suggestionOnly
            ? RecompositionRenderer.render(
                candidate: candidate,
                destination: destinationInventory,
                layoutPolicy: configuration.recomposition.rewriteLayoutComments
            )
            : .failure("Rendering was not attempted because the family is not mechanically movable.")
        let renderedContent: String?
        switch render {
        case .success(let content):
            renderedContent = content
        case .failure(let detail):
            renderedContent = nil
            if blockers.isEmpty && protections.isEmpty && !candidate.suggestionOnly {
                blockers.append(detail)
            }
        }

        let totalLines = members.reduce(0) { $0 + $1.lineCount }
        let outputLines = renderedContent?.split(
            separator: "\n",
            omittingEmptySubsequences: false
        ).count ?? totalLines
        if outputLines > configuration.recomposition.maximumLines(in: configuration) {
            blockers.append(
                "The destination would contain \(outputLines) lines, exceeding the configured \(configuration.recomposition.maximumLines(in: configuration))-line limit."
            )
        }
        let metrics = RecompositionMetrics(
            sourceFileCountBefore: members.count,
            sourceFileCountAfter: renderedContent == nil && !candidate.suggestionOnly
                ? members.count
                : 1,
            totalLinesBefore: totalLines,
            destinationLinesAfter: outputLines
        )

        let assessment: RecompositionAssessment
        if !blockers.isEmpty {
            assessment = .blocked
        } else if !protections.isEmpty {
            assessment = .protected
        } else if candidate.exactOwnerFamily,
                  destinationDeclaresOwner,
                  importSets.count == 1,
                  metrics.traversalReduction >= 2 {
            assessment = .automatic
            evidence.append("Every automatic hard predicate is satisfied.")
            evidence.append("Source traversal decreases by \(metrics.traversalReduction) files.")
        } else {
            assessment = .review
        }

        let familyID = candidate.configuredFamily?.id ??
            Self.stableFamilyID(
                target: target,
                owner: candidate.owner,
                destination: candidate.destination
            )
        var operations: [RecompositionOperation] = []
        if (assessment == .automatic || assessment == .review),
           let renderedContent,
           destinationInventory?.source != renderedContent ||
            members.contains(where: { $0.relativePath != candidate.destination }) {
            let destinationKind: RecompositionOperationKind =
                destinationInventory == nil ? .create : .replace
            let replaceID = "\(familyID):\(destinationKind.rawValue):\(candidate.destination)"
            operations.append(
                RecompositionOperation(
                    id: replaceID,
                    familyID: familyID,
                    kind: destinationKind,
                    path: candidate.destination,
                    expectedSHA256: destinationInventory?.sourceFile.contentSHA256,
                    outputSHA256: SHA256Digest.hexDigest(renderedContent),
                    newContent: renderedContent
                )
            )
            for member in members where member.relativePath != candidate.destination {
                operations.append(
                    RecompositionOperation(
                        id: "\(familyID):delete:\(member.relativePath)",
                        familyID: familyID,
                        kind: .delete,
                        path: member.relativePath,
                        expectedSHA256: member.sourceFile.contentSHA256
                    )
                )
            }
        }

        let publicMembers = members.map { inventory in
            RecompositionMember(
                path: inventory.relativePath,
                sha256: inventory.sourceFile.contentSHA256,
                lineCount: inventory.lineCount,
                target: topologyByPath[inventory.relativePath]?.target ?? "Unknown",
                module: Self.moduleName(
                    for: inventory,
                    fallback: topologyByPath[inventory.relativePath]?.target ?? "Unknown"
                ),
                sourceRole: topologyByPath[inventory.relativePath]?.role ?? .production,
                ranges: inventory.items.map(\.range)
            )
        }
        let family = RecompositionFamily(
            id: familyID,
            owner: candidate.owner,
            target: target,
            module: module,
            sourceRole: role,
            topologyProvenance: provenance,
            destination: candidate.destination,
            members: publicMembers,
            assessment: assessment,
            evidence: evidence.sorted(),
            cautions: cautions.sorted(),
            blockers: (blockers + protections).sorted(),
            metrics: metrics,
            operationIDs: operations.map(\.id).sorted()
        )
        return (family, operations)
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
        _ inventories: [SourceDocumentInventory],
        destination: String
    ) -> Bool {
        var observed = Set<String>()
        for inventory in inventories {
            // The destination's owner declaration remains in place. Extensions
            // do not declare a new top-level name.
            for name in inventory.topLevelDeclaredNames
            where inventory.relativePath != destination || !observed.isEmpty {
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
