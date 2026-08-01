import Foundation

struct VerificationProcessResult {
    let exitCode: Int32
    let output: String
    let durationSeconds: Double
    let timedOut: Bool
}

enum VerificationProcessRunner {
    static func run(
        executable: String,
        arguments: [String],
        workingDirectory: URL,
        environment: [String: String] = [:],
        denyNetwork: Bool = false,
        denyWritesTo: [URL] = [],
        timeoutSeconds: Int
    ) -> VerificationProcessResult {
        let start = Date()
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-command-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: outputURL) else {
            return VerificationProcessResult(
                exitCode: -1,
                output: "Unable to create command output file.",
                durationSeconds: 0,
                timedOut: false
            )
        }
        defer {
            try? handle.close()
            try? FileManager.default.removeItem(at: outputURL)
        }

        let resolvedExecutable: String
        let resolvedArguments: [String]
        if executable.hasPrefix("/") {
            resolvedExecutable = executable
            resolvedArguments = arguments
        } else {
            resolvedExecutable = "/usr/bin/env"
            resolvedArguments = [executable] + arguments
        }

        let process = Process()
        if denyNetwork || !denyWritesTo.isEmpty {
            #if os(macOS)
            let sandboxExecutable = "/usr/bin/sandbox-exec"
            guard FileManager.default.isExecutableFile(atPath: sandboxExecutable) else {
                return VerificationProcessResult(
                    exitCode: -1,
                    output: "Network-isolated verification is unavailable on this host.",
                    durationSeconds: Date().timeIntervalSince(start),
                    timedOut: false
                )
            }
            process.executableURL = URL(fileURLWithPath: sandboxExecutable)
            var rules = ["(version 1)", "(allow default)"]
            if denyNetwork { rules.append("(deny network*)") }
            var protectedRoots = denyWritesTo.map { $0.standardizedFileURL.path }
            protectedRoots += protectedRoots.compactMap {
                if $0.hasPrefix("/private/") { return String($0.dropFirst("/private".count)) }
                if $0.hasPrefix("/var/") { return "/private" + $0 }
                return nil
            }
            for protectedPath in Set(protectedRoots).sorted() {
                rules.append("(deny file-write* (subpath \"\(sandboxQuoted(protectedPath))\"))")
            }
            process.arguments = ["-p", rules.joined(separator: " "), resolvedExecutable] + resolvedArguments
            #elseif os(Linux)
            if !denyWritesTo.isEmpty {
                let bubblewrap = ["/usr/bin/bwrap", "/bin/bwrap"].first {
                    FileManager.default.isExecutableFile(atPath: $0)
                }
                guard let bubblewrap else {
                    return VerificationProcessResult(
                        exitCode: -1,
                        output: "Filesystem-confined verification is unavailable on this host.",
                        durationSeconds: Date().timeIntervalSince(start),
                        timedOut: false
                    )
                }
                process.executableURL = URL(fileURLWithPath: bubblewrap)
                var arguments = ["--bind", "/", "/"]
                for protectedRoot in denyWritesTo.map({ $0.standardizedFileURL }) {
                    arguments += ["--ro-bind", protectedRoot.path, protectedRoot.path]
                }
                arguments += ["--dev-bind", "/dev", "/dev", "--proc", "/proc", "--tmpfs", "/tmp", "--chdir", workingDirectory.path]
                process.arguments = arguments + (denyNetwork ? ["--unshare-net"] : []) + [resolvedExecutable] + resolvedArguments
            } else {
                let unshareExecutable = "/usr/bin/unshare"
                guard FileManager.default.isExecutableFile(atPath: unshareExecutable) else {
                    return VerificationProcessResult(
                        exitCode: -1,
                        output: "Network-isolated verification is unavailable on this host.",
                        durationSeconds: Date().timeIntervalSince(start),
                        timedOut: false
                    )
                }
                process.executableURL = URL(fileURLWithPath: unshareExecutable)
                process.arguments = ["--net", "--", resolvedExecutable] + resolvedArguments
            }
            #else
            return VerificationProcessResult(
                exitCode: -1,
                output: "Network-isolated verification is unsupported on this host.",
                durationSeconds: Date().timeIntervalSince(start),
                timedOut: false
            )
            #endif
        } else {
            process.executableURL = URL(fileURLWithPath: resolvedExecutable)
            process.arguments = resolvedArguments
        }
        process.currentDirectoryURL = workingDirectory
        process.standardOutput = handle
        process.standardError = handle
        process.environment = ProcessInfo.processInfo.environment
            .merging(environment) {
            _, configured in configured
        }

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in semaphore.signal() }
        do {
            try process.run()
        } catch {
            return VerificationProcessResult(
                exitCode: -1,
                output: error.localizedDescription,
                durationSeconds: Date().timeIntervalSince(start),
                timedOut: false
            )
        }

        let wait = semaphore.wait(timeout: .now() + .seconds(timeoutSeconds))
        let timedOut = wait == .timedOut
        if timedOut {
            process.terminate()
            _ = semaphore.wait(timeout: .now() + .seconds(5))
        }
        try? handle.synchronize()
        let output = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""
        return VerificationProcessResult(
            exitCode: timedOut ? -2 : process.terminationStatus,
            output: output,
            durationSeconds: Date().timeIntervalSince(start),
            timedOut: timedOut
        )
    }

    private static func sandboxQuoted(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

final class VerificationWorkspace {
    enum Mode: String {
        case gitWorktree = "git-worktree-with-overlay"
        case contentCopy = "content-copy"
    }

    let root: URL
    let mode: Mode
    let container: URL
    let revisionIdentity: String?
    private let repositoryRoot: URL?
    private let worktreeRoot: URL?

    private init(
        root: URL,
        mode: Mode,
        container: URL,
        revisionIdentity: String? = nil,
        repositoryRoot: URL? = nil,
        worktreeRoot: URL? = nil
    ) {
        self.root = root
        self.mode = mode
        self.container = container
        self.revisionIdentity = revisionIdentity
        self.repositoryRoot = repositoryRoot
        self.worktreeRoot = worktreeRoot
    }

    static func create(projectRoot: URL) throws -> VerificationWorkspace {
        try create(projectRoot: projectRoot, revision: "HEAD", overlayCurrentContent: true)
    }

    /// Materialises an immutable repository revision for read-only comparison.
    /// The existing verification path overlays current content; review baselines
    /// deliberately do not, so the two snapshots cannot contaminate each other.
    static func create(
        projectRoot: URL,
        revision: String,
        overlayCurrentContent: Bool
    ) throws -> VerificationWorkspace {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-recompose-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: container,
            withIntermediateDirectories: true
        )

        if let repositoryRoot = gitRepositoryRoot(containing: projectRoot) {
            let resolution = VerificationProcessRunner.run(
                executable: "git",
                arguments: ["-C", repositoryRoot.path, "rev-parse", "--verify", "\(revision)^{commit}"],
                workingDirectory: repositoryRoot,
                timeoutSeconds: 30
            )
            let resolvedRevision = resolution.exitCode == 0
                ? resolution.output.trimmingCharacters(in: .whitespacesAndNewlines)
                : revision
            let worktree = container.appendingPathComponent("worktree")
            let add = VerificationProcessRunner.run(
                executable: "git",
                arguments: [
                    "-C", repositoryRoot.path, "worktree", "add", "--detach",
                    worktree.path, resolvedRevision,
                ],
                workingDirectory: repositoryRoot,
                environment: ["GIT_LFS_SKIP_SMUDGE": "1"],
                timeoutSeconds: 120
            )
            if add.exitCode == 0 {
                let relativeProjectPath = relativePath(
                    of: projectRoot.standardizedFileURL,
                    from: repositoryRoot.standardizedFileURL
                )
                let shadowRoot = relativeProjectPath.isEmpty
                    ? worktree
                    : worktree.appendingPathComponent(relativeProjectPath)
                do {
                    if overlayCurrentContent {
                        try synchronizeContent(
                            from: projectRoot,
                            to: shadowRoot,
                            removeExtraneous: true
                        )
                    }
                    return VerificationWorkspace(
                        root: shadowRoot,
                        mode: .gitWorktree,
                        container: container,
                        revisionIdentity: resolvedRevision,
                        repositoryRoot: repositoryRoot,
                        worktreeRoot: worktree
                    )
                } catch {
                    _ = VerificationProcessRunner.run(
                        executable: "git",
                        arguments: [
                            "-C", repositoryRoot.path, "worktree", "remove",
                            "--force", worktree.path,
                        ],
                        workingDirectory: repositoryRoot,
                        timeoutSeconds: 120
                    )
                    try? FileManager.default.removeItem(at: container)
                    throw error
                }
            }
        }

        guard overlayCurrentContent else {
            try? FileManager.default.removeItem(at: container)
            throw RecompositionError.transactionFailed(
                "cannot materialise revision '\(revision)' because the project is not in a usable Git worktree"
            )
        }

        let copy = container.appendingPathComponent("workspace")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try synchronizeContent(from: projectRoot, to: copy, removeExtraneous: false)
        return VerificationWorkspace(
            root: copy,
            mode: .contentCopy,
            container: container
        )
    }

    func cleanup() {
        if let repositoryRoot, let worktreeRoot {
            _ = VerificationProcessRunner.run(
                executable: "git",
                arguments: [
                    "-C", repositoryRoot.path, "worktree", "remove",
                    "--force", worktreeRoot.path,
                ],
                workingDirectory: repositoryRoot,
                timeoutSeconds: 120
            )
        }
        try? FileManager.default.removeItem(at: container)
    }

    func fileHashes() throws -> [String: String] {
        let entries = try Self.contentEntries(under: root)
        return try Dictionary(
            uniqueKeysWithValues: entries.compactMap { relativePath, isDirectory in
                guard !isDirectory else { return nil }
                let data = try Data(contentsOf: root.appendingPathComponent(relativePath))
                return (relativePath, SHA256Digest.hexDigest(data))
            }
        )
    }

    private static let excludedNames: Set<String> = [
        ".git", ".build", ".build-fresh", ".audit-build", ".swiftpm",
        "DerivedData", "Carthage", "Pods", "node_modules"
    ]

    private static func synchronizeContent(
        from source: URL,
        to destination: URL,
        removeExtraneous: Bool
    ) throws {
        let source = source.resolvingSymlinksInPath().standardizedFileURL
        let destination = destination.standardizedFileURL
        try FileManager.default.createDirectory(
            at: destination,
            withIntermediateDirectories: true
        )
        let sourceEntries = try contentEntries(under: source)
        if removeExtraneous {
            let destinationEntries = try contentEntries(under: destination)
            for relativePath in destinationEntries.keys
            where sourceEntries[relativePath] == nil {
                let url = destination.appendingPathComponent(relativePath)
                try? FileManager.default.removeItem(at: url)
            }
        }

        for relativePath in sourceEntries.keys.sorted() {
            guard let isDirectory = sourceEntries[relativePath] else { continue }
            let sourceURL = source.appendingPathComponent(relativePath)
            let destinationURL = destination.appendingPathComponent(relativePath)
            if isDirectory {
                try FileManager.default.createDirectory(
                    at: destinationURL,
                    withIntermediateDirectories: true
                )
                continue
            }
            try FileManager.default.createDirectory(
                at: destinationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            do {
                try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            } catch {
                throw RecompositionError.transactionFailed(
                    "shadow copy '\(sourceURL.path)' → '\(destinationURL.path)' failed: \(error.localizedDescription)"
                )
            }
        }
    }

    private static func contentEntries(under root: URL) throws -> [String: Bool] {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        ) else {
            return [:]
        }
        var entries: [String: Bool] = [:]
        for case let url as URL in enumerator {
            let relative = relativePath(of: url, from: root)
            let components = relative.split(separator: "/").map(String.init)
            if components.contains(where: excludedNames.contains) {
                enumerator.skipDescendants()
                continue
            }
            let values = try url.resourceValues(
                forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            )
            if values.isSymbolicLink == true {
                throw RecompositionError.unsafePath(
                    "shadow verification does not follow symbolic link '\(relative)'"
                )
            } else if values.isDirectory == true {
                entries[relative] = true
            } else if values.isRegularFile == true || values.isSymbolicLink == true {
                entries[relative] = false
            }
        }
        return entries
    }

    private static func gitRepositoryRoot(containing projectRoot: URL) -> URL? {
        let result = VerificationProcessRunner.run(
            executable: "git",
            arguments: ["-C", projectRoot.path, "rev-parse", "--show-toplevel"],
            workingDirectory: projectRoot,
            timeoutSeconds: 30
        )
        guard result.exitCode == 0 else { return nil }
        let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    private static func relativePath(of url: URL, from root: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        if path == rootPath { return "" }
        if path.hasPrefix(rootPath + "/") {
            return String(path.dropFirst(rootPath.count + 1))
        }
        return path
    }
}
