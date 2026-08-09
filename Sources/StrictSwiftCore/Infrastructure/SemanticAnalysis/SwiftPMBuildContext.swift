import Foundation

/// Immutable, per-run SourceKit inputs recovered from an existing SwiftPM
/// build description. Loading this type never invokes the compiler or a build.
struct SwiftPMBuildContext: Sendable {
    struct FileArguments: Sendable {
        let moduleName: String
        let compilerArguments: [String]
        let moduleSources: [String]
    }

    private let argumentsByFile: [String: FileArguments]
    let metadataFingerprint: String?

    var isEmpty: Bool { argumentsByFile.isEmpty }

    var moduleNames: Set<String> {
        Set(argumentsByFile.values.map(\.moduleName))
    }

    func arguments(for file: URL) -> FileArguments? {
        argumentsByFile[file.standardizedFileURL.path]
    }

    static func load(
        projectRoot: URL,
        buildPath: URL? = nil
    ) -> SwiftPMBuildContext {
        let buildDirectory = (buildPath ?? projectRoot.appendingPathComponent(
            ".build",
            isDirectory: true
        )).standardizedFileURL
        var result: [String: FileArguments] = [:]
        var metadataComponents: [String] = []
        for description in SwiftPMBuildDescription.loadAvailable(from: buildDirectory) {
            metadataComponents.append(
                description.url.path + ":" + SHA256Digest.hexDigest(description.data)
            )
            for command in description.commands {
                let arguments = compilerArguments(for: command)
                let sources = command.sources.map {
                    URL(fileURLWithPath: $0).standardizedFileURL.path
                }
                for path in sources {
                    if result[path] == nil {
                        result[path] = FileArguments(
                            moduleName: command.moduleName,
                            compilerArguments: arguments,
                            moduleSources: sources
                        )
                    }
                }
            }
        }
        let metadataFingerprint = metadataComponents.isEmpty
            ? nil
            : SHA256Digest.hexDigest(Data(metadataComponents.joined(separator: "|").utf8))
        return SwiftPMBuildContext(
            argumentsByFile: result,
            metadataFingerprint: metadataFingerprint
        )
    }

    static func compilerArguments(for command: SwiftPMBuildDescription.Command) -> [String] {
        var arguments = ["-module-name", command.moduleName]
        if let importPath = command.importPath, !importPath.isEmpty {
            arguments.append(contentsOf: ["-I", importPath])
        }

        let flagsWithDiscardedValue: Set<String> = [
            "-index-store-path",
            "-emit-objc-header-path",
            "-output-file-map",
            "-serialize-diagnostics-path",
            "-num-threads"
        ]
        let discardedFlags: Set<String> = [
            "-incremental",
            "-enable-batch-mode",
            "-serialize-diagnostics",
            "-parseable-output",
            "-emit-objc-header",
            // SwiftPM records this when the build was run with `-v`. Passing it
            // through to SourceKit makes every semantic request print the
            // compiler version and target to the caller's standard error.
            "-v"
        ]

        var index = 0
        while index < command.otherArguments.count {
            let argument = command.otherArguments[index]
            if flagsWithDiscardedValue.contains(argument) {
                index += 2
                continue
            }
            if discardedFlags.contains(argument) || argument.hasPrefix("-j") {
                index += 1
                continue
            }
            arguments.append(argument)
            index += 1
        }
        return arguments
    }
}

/// Decoded Swift compiler commands from one SwiftPM build description.
/// Discovery excludes dependency and plugin build trees so consumer metadata
/// cannot be confused with commands from vendored packages.
struct SwiftPMBuildDescription: Sendable {
    struct Command: Sendable {
        let id: String
        let executable: String
        let moduleName: String
        let importPath: String?
        let otherArguments: [String]
        let sources: [String]
    }

    let url: URL
    let data: Data
    let commands: [Command]

    static func loadAvailable(from buildDirectory: URL) -> [SwiftPMBuildDescription] {
        descriptionURLs(in: buildDirectory).compactMap { url in
            guard let data = try? BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            ), let decoded = try? JSONDecoder().decode(DecodedDescription.self, from: data) else {
                return nil
            }
            let commands = decoded.swiftCommands.map { id, command in
                Command(
                    id: id,
                    executable: command.executable ?? "",
                    moduleName: command.moduleName,
                    importPath: command.importPath,
                    otherArguments: command.otherArguments,
                    sources: command.sources
                )
            }.sorted { $0.id < $1.id }
            return SwiftPMBuildDescription(url: url, data: data, commands: commands)
        }
    }

    private struct DecodedDescription: Decodable {
        let swiftCommands: [String: DecodedCommand]
    }

    private struct DecodedCommand: Decodable {
        let executable: String?
        let moduleName: String
        let importPath: String?
        let otherArguments: [String]
        let sources: [String]
    }

    private static func descriptionURLs(in buildDirectory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: buildDirectory,
            includingPropertiesForKeys: [
                .contentModificationDateKey,
                .isDirectoryKey,
                .isRegularFileKey
            ],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let excludedSubtrees: Set<String> = [
            "artifacts", "checkouts", "repositories", "plugins"
        ]
        var descriptions: [(url: URL, date: Date)] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [
                .contentModificationDateKey,
                .isDirectoryKey,
                .isRegularFileKey
            ])
            if values?.isDirectory == true {
                if excludedSubtrees.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard url.lastPathComponent == "description.json",
                  values?.isRegularFile == true else {
                continue
            }
            descriptions.append((url, values?.contentModificationDate ?? .distantPast))
        }
        return descriptions.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.url.path < $1.url.path
        }.map(\.url)
    }
}
