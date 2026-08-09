import Foundation

struct VerificationProcessResult {
    let exitCode: Int32
    let output: String
    let durationSeconds: Double
    let timedOut: Bool
}

private struct PreparedVerificationCommand {
    let executableURL: URL
    let arguments: [String]

    static func resolve(executable: String, arguments: [String]) -> Self {
        if executable.hasPrefix("/") {
            return Self(
                executableURL: URL(fileURLWithPath: executable),
                arguments: arguments
            )
        }
        return Self(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: [executable] + arguments
        )
    }
}

private enum VerificationCommandPreparation {
    case ready(PreparedVerificationCommand)
    case unavailable(String)

    static func prepare(
        _ command: PreparedVerificationCommand,
        workingDirectory: URL,
        denyNetwork: Bool,
        denyWritesTo protectedRoots: [URL]
    ) -> Self {
        guard denyNetwork || !protectedRoots.isEmpty else { return .ready(command) }

        #if os(macOS)
        return macOSCommand(
            command,
            denyNetwork: denyNetwork,
            protectedRoots: protectedRoots
        )
        #elseif os(Linux)
        return linuxCommand(
            command,
            workingDirectory: workingDirectory,
            denyNetwork: denyNetwork,
            protectedRoots: protectedRoots
        )
        #else
        return .unavailable(unavailableMessage(
            denyNetwork: denyNetwork,
            protectsFilesystem: !protectedRoots.isEmpty,
            unsupported: true
        ))
        #endif
    }

    #if os(macOS)
    private static func macOSCommand(
        _ command: PreparedVerificationCommand,
        denyNetwork: Bool,
        protectedRoots: [URL]
    ) -> Self {
        let sandboxExecutable = "/usr/bin/sandbox-exec"
        guard FileManager.default.isExecutableFile(atPath: sandboxExecutable) else {
            return .unavailable(unavailableMessage(
                denyNetwork: denyNetwork,
                protectsFilesystem: !protectedRoots.isEmpty,
                unsupported: false
            ))
        }

        var rules = ["(version 1)", "(allow default)"]
        if denyNetwork { rules.append("(deny network*)") }
        for path in macOSProtectedPaths(protectedRoots) {
            rules.append("(deny file-write* (subpath \"\(sandboxQuoted(path))\"))")
        }
        return .ready(PreparedVerificationCommand(
            executableURL: URL(fileURLWithPath: sandboxExecutable),
            arguments: [
                "-p", rules.joined(separator: " "), command.executableURL.path,
            ] + command.arguments
        ))
    }

    private static func macOSProtectedPaths(_ roots: [URL]) -> [String] {
        var paths = roots.map { $0.standardizedFileURL.path }
        paths += paths.compactMap {
            if $0.hasPrefix("/private/") {
                return String($0.dropFirst("/private".count))
            }
            if $0.hasPrefix("/var/") { return "/private" + $0 }
            return nil
        }
        return Set(paths).sorted()
    }

    private static func sandboxQuoted(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }
    #endif

    #if os(Linux)
    private static func linuxCommand(
        _ command: PreparedVerificationCommand,
        workingDirectory: URL,
        denyNetwork: Bool,
        protectedRoots: [URL]
    ) -> Self {
        if protectedRoots.isEmpty {
            let unshare = "/usr/bin/unshare"
            guard FileManager.default.isExecutableFile(atPath: unshare) else {
                return .unavailable(unavailableMessage(
                    denyNetwork: true,
                    protectsFilesystem: false,
                    unsupported: false
                ))
            }
            return .ready(PreparedVerificationCommand(
                executableURL: URL(fileURLWithPath: unshare),
                arguments: ["--net", "--", command.executableURL.path] + command.arguments
            ))
        }

        let bubblewrap = ["/usr/bin/bwrap", "/bin/bwrap"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
        guard let bubblewrap else {
            return .unavailable(unavailableMessage(
                denyNetwork: denyNetwork,
                protectsFilesystem: true,
                unsupported: false
            ))
        }
        var arguments = ["--bind", "/", "/"]
        for root in Set(protectedRoots.map { $0.standardizedFileURL.path }).sorted() {
            arguments += ["--ro-bind", root, root]
        }
        arguments += [
            "--dev-bind", "/dev", "/dev", "--proc", "/proc",
            "--chdir", workingDirectory.standardizedFileURL.path,
        ]
        if denyNetwork { arguments.append("--unshare-net") }
        arguments += [command.executableURL.path] + command.arguments
        return .ready(PreparedVerificationCommand(
            executableURL: URL(fileURLWithPath: bubblewrap),
            arguments: arguments
        ))
    }
    #endif

    private static func unavailableMessage(
        denyNetwork: Bool,
        protectsFilesystem: Bool,
        unsupported: Bool
    ) -> String {
        let isolation: String
        if denyNetwork && protectsFilesystem {
            isolation = "Network and filesystem-isolated"
        } else if denyNetwork {
            isolation = "Network-isolated"
        } else {
            isolation = "Filesystem-confined"
        }
        let availability = unsupported ? "unsupported" : "unavailable"
        return "\(isolation) verification is \(availability) on this host."
    }
}

private struct VerificationOutputCapture {
    let url: URL
    let handle: FileHandle

    static func create() -> Self? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-command-\(UUID().uuidString).log")
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else {
            // best-effort: creation already failed and the UUID-scoped file is disposable
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return Self(url: url, handle: handle)
    }

    func read() throws -> String {
        // The child has exited before this is called, so the shared file
        // descriptor's bytes are visible without an fsync durability barrier.
        try String(contentsOf: url, encoding: .utf8)
    }

    func cleanup() {
        // best-effort: capture teardown must not replace the command result
        try? handle.close()
        // best-effort: the UUID-scoped temporary capture is disposable
        try? FileManager.default.removeItem(at: url)
    }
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
        guard let capture = VerificationOutputCapture.create() else {
            return failure("Unable to create command output file.", startedAt: nil)
        }
        defer { capture.cleanup() }

        let command = PreparedVerificationCommand.resolve(
            executable: executable,
            arguments: arguments
        )
        let preparation = VerificationCommandPreparation.prepare(
            command,
            workingDirectory: workingDirectory,
            denyNetwork: denyNetwork,
            denyWritesTo: denyWritesTo
        )
        guard case .ready(let preparedCommand) = preparation else {
            guard case .unavailable(let message) = preparation else {
                return failure("Verification command preparation failed.", startedAt: start)
            }
            return failure(message, startedAt: start)
        }

        let process = configuredProcess(
            preparedCommand,
            workingDirectory: workingDirectory,
            environment: environment,
            output: capture.handle
        )
        let completion = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completion.signal() }
        do {
            try process.run()
        } catch {
            return failure(error.localizedDescription, startedAt: start)
        }

        let timedOut = waitForCompletion(
            of: process,
            semaphore: completion,
            timeoutSeconds: max(0, timeoutSeconds)
        )
        let output: String
        do {
            output = try capture.read()
        } catch {
            return failure(
                "Unable to read verification command output: \(error.localizedDescription)",
                startedAt: start
            )
        }
        return VerificationProcessResult(
            exitCode: timedOut ? -2 : process.terminationStatus,
            output: output,
            durationSeconds: Date().timeIntervalSince(start),
            timedOut: timedOut
        )
    }

    private static func configuredProcess(
        _ command: PreparedVerificationCommand,
        workingDirectory: URL,
        environment: [String: String],
        output: FileHandle
    ) -> Process {
        let process = Process()
        process.executableURL = command.executableURL
        process.arguments = command.arguments
        process.currentDirectoryURL = workingDirectory
        process.standardOutput = output
        process.standardError = output
        process.environment = ProcessInfo.processInfo.environment.merging(environment) {
            _, configured in configured
        }
        return process
    }

    private static func waitForCompletion(
        of process: Process,
        semaphore: DispatchSemaphore,
        timeoutSeconds: Int
    ) -> Bool {
        guard semaphore.wait(timeout: .now() + .seconds(timeoutSeconds)) == .timedOut else {
            return false
        }
        process.terminate()
        _ = semaphore.wait(timeout: .now() + .seconds(5))
        return true
    }

    private static func failure(_ output: String, startedAt start: Date?) -> VerificationProcessResult {
        VerificationProcessResult(
            exitCode: -1,
            output: output,
            durationSeconds: start.map { Date().timeIntervalSince($0) } ?? 0,
            timedOut: false
        )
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
                    // best-effort: preserve the materialization failure over temporary cleanup
                    try? FileManager.default.removeItem(at: container)
                    throw error
                }
            }
        }

        guard overlayCurrentContent else {
            // best-effort: preserve the unsupported-revision failure over temporary cleanup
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
        // best-effort: cleanup must not replace the verification result already produced
        try? FileManager.default.removeItem(at: container)
    }

    func fileHashes() throws -> [String: String] {
        let entries = try Self.contentEntries(under: root)
        return try Dictionary(
            uniqueKeysWithValues: entries.compactMap { relativePath, isDirectory in
                guard !isDirectory else { return nil }
                let digest = try SHA256Digest.hexDigest(
                    contentsOf: root.appendingPathComponent(relativePath)
                )
                return (relativePath, digest)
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
                try FileManager.default.removeItem(at: url)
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
