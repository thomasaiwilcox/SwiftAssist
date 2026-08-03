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

    var isEmpty: Bool { argumentsByFile.isEmpty }

    func arguments(for file: URL) -> FileArguments? {
        argumentsByFile[file.standardizedFileURL.path]
    }

    static func load(projectRoot: URL) -> SwiftPMBuildContext {
        let buildDirectory = projectRoot.appendingPathComponent(".build", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: buildDirectory,
            includingPropertiesForKeys: [
                .contentModificationDateKey,
                .isDirectoryKey,
                .isRegularFileKey
            ],
            options: [.skipsHiddenFiles]
        ) else {
            return SwiftPMBuildContext(argumentsByFile: [:])
        }

        var descriptions: [(url: URL, date: Date)] = []
        let excludedBuildSubtrees: Set<String> = [
            "artifacts", "checkouts", "repositories", "plugins"
        ]
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [
                .contentModificationDateKey,
                .isDirectoryKey,
                .isRegularFileKey
            ])
            if values?.isDirectory == true {
                if excludedBuildSubtrees.contains(url.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard url.lastPathComponent == "description.json" else { continue }
            guard values?.isRegularFile == true else { continue }
            descriptions.append((url, values?.contentModificationDate ?? .distantPast))
        }
        descriptions.sort {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.url.path < $1.url.path
        }

        var result: [String: FileArguments] = [:]
        let decoder = JSONDecoder()
        for description in descriptions {
            guard let data = try? Data(contentsOf: description.url),
                  let decoded = try? decoder.decode(BuildDescription.self, from: data) else {
                continue
            }
            for (_, command) in decoded.swiftCommands.sorted(by: { $0.key < $1.key }) {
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
        return SwiftPMBuildContext(argumentsByFile: result)
    }

    private struct BuildDescription: Decodable {
        let swiftCommands: [String: SwiftCommand]
    }

    private struct SwiftCommand: Decodable {
        let moduleName: String
        let importPath: String?
        let otherArguments: [String]
        let sources: [String]
    }

    private static func compilerArguments(for command: SwiftCommand) -> [String] {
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
            "-emit-objc-header"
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
