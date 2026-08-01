import Foundation

struct RecompositionProcessResult {
    let exitCode: Int32
    let output: String
    let durationSeconds: Double
    let timedOut: Bool
}

enum RecompositionProcessRunner {
    static func run(
        executable: String,
        arguments: [String],
        workingDirectory: URL,
        environment: [String: String] = [:],
        denyNetwork: Bool = false,
        timeoutSeconds: Int
    ) -> RecompositionProcessResult {
        let start = Date()
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-command-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: outputURL) else {
            return RecompositionProcessResult(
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
        if denyNetwork {
            #if os(macOS)
            let sandboxExecutable = "/usr/bin/sandbox-exec"
            guard FileManager.default.isExecutableFile(atPath: sandboxExecutable) else {
                return RecompositionProcessResult(
                    exitCode: -1,
                    output: "Network-isolated verification is unavailable on this host.",
                    durationSeconds: Date().timeIntervalSince(start),
                    timedOut: false
                )
            }
            process.executableURL = URL(fileURLWithPath: sandboxExecutable)
            process.arguments = [
                "-p", "(version 1) (allow default) (deny network*)",
                resolvedExecutable,
            ] + resolvedArguments
            #elseif os(Linux)
            let unshareExecutable = "/usr/bin/unshare"
            guard FileManager.default.isExecutableFile(atPath: unshareExecutable) else {
                return RecompositionProcessResult(
                    exitCode: -1,
                    output: "Network-isolated verification is unavailable on this host.",
                    durationSeconds: Date().timeIntervalSince(start),
                    timedOut: false
                )
            }
            process.executableURL = URL(fileURLWithPath: unshareExecutable)
            process.arguments = ["--net", "--", resolvedExecutable] + resolvedArguments
            #else
            return RecompositionProcessResult(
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
        process.environment = ProcessInfo.processInfo.environment.merging(environment) {
            _, configured in configured
        }

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in semaphore.signal() }
        do {
            try process.run()
        } catch {
            return RecompositionProcessResult(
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
        return RecompositionProcessResult(
            exitCode: timedOut ? -2 : process.terminationStatus,
            output: output,
            durationSeconds: Date().timeIntervalSince(start),
            timedOut: timedOut
        )
    }
}

final class RecompositionShadowWorkspace {
    enum Mode: String {
        case gitWorktree = "git-worktree-with-overlay"
        case contentCopy = "content-copy"
    }

    let root: URL
    let mode: Mode
    let container: URL
    private let repositoryRoot: URL?
    private let worktreeRoot: URL?

    private init(
        root: URL,
        mode: Mode,
        container: URL,
        repositoryRoot: URL? = nil,
        worktreeRoot: URL? = nil
    ) {
        self.root = root
        self.mode = mode
        self.container = container
        self.repositoryRoot = repositoryRoot
        self.worktreeRoot = worktreeRoot
    }

    static func create(projectRoot: URL) throws -> RecompositionShadowWorkspace {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-recompose-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: container,
            withIntermediateDirectories: true
        )

        if let repositoryRoot = gitRepositoryRoot(containing: projectRoot) {
            let worktree = container.appendingPathComponent("worktree")
            let add = RecompositionProcessRunner.run(
                executable: "git",
                arguments: [
                    "-C", repositoryRoot.path, "worktree", "add", "--detach",
                    worktree.path, "HEAD",
                ],
                workingDirectory: repositoryRoot,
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
                    try synchronizeContent(
                        from: projectRoot,
                        to: shadowRoot,
                        removeExtraneous: true
                    )
                    return RecompositionShadowWorkspace(
                        root: shadowRoot,
                        mode: .gitWorktree,
                        container: container,
                        repositoryRoot: repositoryRoot,
                        worktreeRoot: worktree
                    )
                } catch {
                    _ = RecompositionProcessRunner.run(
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

        let copy = container.appendingPathComponent("workspace")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try synchronizeContent(from: projectRoot, to: copy, removeExtraneous: false)
        return RecompositionShadowWorkspace(
            root: copy,
            mode: .contentCopy,
            container: container
        )
    }

    func cleanup() {
        if let repositoryRoot, let worktreeRoot {
            _ = RecompositionProcessRunner.run(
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
        let result = RecompositionProcessRunner.run(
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
