import Foundation

/// Shared, path-confined discovery and parse pipeline for repository queries
/// and transformation planning.
public struct WorkspaceLoadRequest: Sendable {
    public let paths: [URL]
    public let projectRoot: URL
    public let configuration: Configuration
    public let authoritativeTarget: String?
    public let authoritativeRole: SourceRole?

    public init(
        paths: [URL] = [],
        projectRoot: URL,
        configuration: Configuration = .default,
        authoritativeTarget: String? = nil,
        authoritativeRole: SourceRole? = nil
    ) {
        self.paths = paths
        self.projectRoot = projectRoot
        self.configuration = configuration
        self.authoritativeTarget = authoritativeTarget
        self.authoritativeRole = authoritativeRole
    }
}

public struct WorkspaceLoader: Sendable {
    public init() {}

    public func load(_ request: WorkspaceLoadRequest) async throws -> WorkspaceSnapshot {
        try await load(
            paths: request.paths,
            projectRoot: request.projectRoot,
            configuration: request.configuration,
            authoritativeTarget: request.authoritativeTarget,
            authoritativeRole: request.authoritativeRole
        )
    }

    public func load(
        paths: [URL] = [],
        projectRoot: URL,
        configuration: Configuration = .default,
        authoritativeTarget: String? = nil,
        authoritativeRole: SourceRole? = nil
    ) async throws -> WorkspaceSnapshot {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let discovered = try discoverSwiftFiles(paths: paths, projectRoot: root)
        let pathContext = AnalysisContext(configuration: configuration, projectRoot: root)
        let urls = discovered.filter { pathContext.isIncluded($0.path) }
        let packageTargets = SwiftPackageTopologyLoader.load(projectRoot: root)
        let parsed = try await parseSources(
            urls,
            projectRoot: root,
            configuration: configuration,
            packageTargets: packageTargets,
            authoritativeTarget: authoritativeTarget,
            authoritativeRole: authoritativeRole
        )

        let identities = sourceIdentities(parsed, projectRoot: root)
        let snapshotLines = identities.map { "\($0.path)|\($0.sha256)" }
        let topologyLines = topologyIdentityLines(identities, projectRoot: root)
        let capabilities = capabilityStatuses(for: identities)
        let index = SourceDocumentIndex(sourceFiles: parsed, projectRoot: root)
        return WorkspaceSnapshot(
            projectRoot: root,
            sourceFiles: parsed,
            sources: identities,
            capabilities: capabilities,
            sourceSnapshotSHA256: SHA256Digest.hexDigest(snapshotLines.joined(separator: "\n")),
            topologySHA256: SHA256Digest.hexDigest(topologyLines.joined(separator: "\n")),
            index: index
        )
    }

    private func parseSources(
        _ urls: [URL],
        projectRoot root: URL,
        configuration: Configuration,
        packageTargets: [SwiftPackageTargetMembership],
        authoritativeTarget: String?,
        authoritativeRole: SourceRole?
    ) async throws -> [SourceFile] {
        try await withThrowingTaskGroup(
            of: SourceFile.self,
            returning: [SourceFile].self
        ) { group in
            let maximumConcurrency = max(1, configuration.maxJobs)
            var nextIndex = 0
            func addTask(for url: URL) {
                group.addTask {
                    let relativePath = Self.relativePath(url, from: root)
                    let packageMatches = packageTargets.filter { $0.contains(relativePath) }
                    let packageMembership = packageMatches.count == 1 ? packageMatches[0] : nil
                    let inferredTarget = authoritativeTarget ?? packageMembership?.target ??
                        Self.inferredTarget(for: url, projectRoot: root)
                    let classification: SourceClassification
                    if authoritativeRole == nil, let packageMembership {
                        classification = SourceClassification(
                            role: packageMembership.role,
                            targetName: packageMembership.target,
                            source: .swiftPackage
                        )
                    } else {
                        let classifier = SourceRoleClassifier(
                            projectRoot: root,
                            mappings: configuration.advanced.scopeSettings.roleMappings,
                            authoritativeRole: authoritativeRole,
                            targetName: inferredTarget
                        )
                        classification = try classifier.classify(url)
                    }
                    return try SourceFile(
                        url: url,
                        moduleName: inferredTarget ?? "Unknown",
                        classification: classification
                    )
                }
            }
            while nextIndex < urls.count && nextIndex < maximumConcurrency {
                addTask(for: urls[nextIndex])
                nextIndex += 1
            }
            var result: [SourceFile] = []
            result.reserveCapacity(urls.count)
            for try await file in group {
                result.append(file)
                if nextIndex < urls.count {
                    addTask(for: urls[nextIndex])
                    nextIndex += 1
                }
            }
            return result.sorted { $0.path < $1.path }
        }
    }

    private func sourceIdentities(
        _ sourceFiles: [SourceFile],
        projectRoot: URL
    ) -> [WorkspaceSourceIdentity] {
        sourceFiles.map { file in
            WorkspaceSourceIdentity(
                path: Self.relativePath(file.url, from: projectRoot),
                sha256: file.contentSHA256,
                module: file.moduleName,
                target: file.targetName,
                sourceRole: file.sourceRole,
                classificationSource: file.classification.source
            )
        }
    }

    private func topologyIdentityLines(
        _ identities: [WorkspaceSourceIdentity],
        projectRoot root: URL
    ) -> [String] {
        var topologyLines = identities.map {
            "\($0.path)|\($0.target ?? "")|\($0.module)|\($0.sourceRole.rawValue)|\($0.classificationSource.rawValue)"
        }
        let packageManifest = root.appendingPathComponent("Package.swift")
        if let packageData = try? Data(contentsOf: packageManifest) {
            topologyLines.append("Package.swift|\(SHA256Digest.hexDigest(packageData))")
        }
        for path in [
            ".swiftassist/representations.yml", ".swiftassist/representations.yaml",
            ".strictswift/representations.yml", ".strictswift/representations.yaml",
        ] {
            let registryURL = root.appendingPathComponent(path)
            if let registryData = try? Data(contentsOf: registryURL) {
                topologyLines.append("\(path)|\(SHA256Digest.hexDigest(registryData))")
                break
            }
        }
        return topologyLines
    }

    private func capabilityStatuses(
        for identities: [WorkspaceSourceIdentity]
    ) -> [WorkspaceCapabilityStatus] {
        let authoritativeTopology = identities.allSatisfy {
            $0.classificationSource == .authoritativeTarget ||
                $0.classificationSource == .swiftPackage
        }
        return [
            WorkspaceCapabilityStatus(
                capability: .syntax,
                availability: .available,
                provenance: .syntax,
                authoritative: true,
                detail: "Every selected Swift source was parsed from exact SHA-256-bound bytes."
            ),
            WorkspaceCapabilityStatus(
                capability: .projectGraph,
                availability: authoritativeTopology ? .available : .degraded,
                provenance: .projectGraph,
                authoritative: authoritativeTopology,
                detail: authoritativeTopology
                    ? "Target and source-role topology was derived from exact SwiftPM membership or an explicit target-and-role override."
                    : "Some target or source-role topology was inferred; transformations that require authoritative membership must abstain."
            ),
            WorkspaceCapabilityStatus(
                capability: .semantic,
                availability: .unavailable,
                provenance: .semantic,
                authoritative: false,
                detail: "No SourceKit semantic identity was requested for this build-free snapshot."
            ),
            WorkspaceCapabilityStatus(
                capability: .index,
                availability: .unavailable,
                provenance: .index,
                authoritative: false,
                detail: "No compiler index was supplied; name references are conservative leads."
            ),
            WorkspaceCapabilityStatus(
                capability: .compiler,
                availability: .unavailable,
                provenance: .compiler,
                authoritative: false,
                detail: "No hash-bound compiler evidence manifest was supplied to the workspace query."
            ),
            WorkspaceCapabilityStatus(
                capability: .compilerOwnership,
                availability: .unavailable,
                provenance: .compilerOwnership,
                authoritative: false,
                detail: "No hash-bound compiler-ownership evidence manifest was supplied to the workspace query."
            ),
            WorkspaceCapabilityStatus(
                capability: .runtimeMemory,
                availability: .unavailable,
                provenance: .runtimeMemory,
                authoritative: false,
                detail: "No hash-bound runtime-memory evidence manifest was supplied to the workspace query."
            )
        ]
    }

    public func discoverSwiftFiles(paths: [URL], projectRoot: URL) throws -> [URL] {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let inputs = paths.isEmpty ? [root] : paths
        let excluded: Set<String> = [
            ".git", ".build", ".swiftpm", ".swiftassist", ".strictswift",
            "DerivedData", "Carthage", "Pods"
        ]
        var discovered = Set<URL>()

        for input in inputs {
            let candidate = input.isFileURL
                ? input.standardizedFileURL
                : root.appendingPathComponent(input.path).standardizedFileURL
            let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
            guard Self.isContained(resolved, by: root) else {
                throw WorkspaceError.unsafePath(input.path)
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory) else {
                throw WorkspaceError.missingPath(candidate.path)
            }
            if !isDirectory.boolValue {
                if candidate.pathExtension == "swift", candidate.lastPathComponent != "Package.swift" {
                    discovered.insert(candidate)
                }
                continue
            }
            guard let enumerator = FileManager.default.enumerator(
                at: candidate,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator {
                let values = try url.resourceValues(
                    forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
                )
                if values.isDirectory == true, excluded.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                    continue
                }
                guard values.isRegularFile == true,
                      url.pathExtension == "swift",
                      url.lastPathComponent != "Package.swift" else { continue }
                let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
                guard Self.isContained(resolvedURL, by: root) else {
                    throw WorkspaceError.unsafePath(url.path)
                }
                discovered.insert(url.standardizedFileURL)
            }
        }
        return discovered.sorted { $0.path < $1.path }
    }

    public static func relativePath(_ url: URL, from root: URL) -> String {
        let path = url.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return path }
        return String(path.dropFirst(rootPath.count + 1))
    }

    private static func isContained(_ url: URL, by root: URL) -> Bool {
        url.path == root.path || url.path.hasPrefix(root.path + "/")
    }

    private static func inferredTarget(for url: URL, projectRoot: URL) -> String? {
        let components = relativePath(url, from: projectRoot).split(separator: "/")
        guard let rootIndex = components.firstIndex(where: { $0 == "Sources" || $0 == "Tests" }),
              components.indices.contains(rootIndex + 1) else { return nil }
        return String(components[rootIndex + 1])
    }
}

@available(*, deprecated, renamed: "WorkspaceLoader")
public typealias WorkspaceBuilder = WorkspaceLoader
