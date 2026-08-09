import Foundation

extension SwiftPMCompilerDiagnosticExporter {
    static func descriptionCovers(
        _ description: SwiftPMBuildDescription,
        selectedPaths: Set<String>
    ) -> Bool {
        let available = Set(description.commands.flatMap(\.sources).map {
            URL(fileURLWithPath: $0).standardizedFileURL.path
        })
        return !selectedPaths.isEmpty && selectedPaths.isSubset(of: available)
    }

    static func selectedCommands(
        from description: SwiftPMBuildDescription,
        selectedPaths: Set<String>,
        projectRoot: URL
    ) throws -> [SwiftPMBuildDescription.Command] {
        var selectedByID: [String: SwiftPMBuildDescription.Command] = [:]
        for path in selectedPaths.sorted() {
            let candidates = description.commands.filter { command in
                command.sources.contains {
                    URL(fileURLWithPath: $0).standardizedFileURL.path == path
                }
            }.sorted(by: preferredCommand)
            guard let command = candidates.first else {
                throw SwiftPMCompilerDiagnosticCaptureError.uncoveredSource(path)
            }
            selectedByID[command.id] = command
        }

        for command in selectedByID.values {
            for source in command.sources {
                _ = try relativePath(for: URL(fileURLWithPath: source), projectRoot: projectRoot)
            }
        }
        return selectedByID.values.sorted {
            if $0.moduleName != $1.moduleName { return $0.moduleName < $1.moduleName }
            return $0.id < $1.id
        }
    }

    static func preferredCommand(
        _ lhs: SwiftPMBuildDescription.Command,
        _ rhs: SwiftPMBuildDescription.Command
    ) -> Bool {
        let lhsIsTool = lhs.id.contains("-tool.")
        let rhsIsTool = rhs.id.contains("-tool.")
        if lhsIsTool != rhsIsTool { return !lhsIsTool }
        if lhs.sources.count != rhs.sources.count { return lhs.sources.count > rhs.sources.count }
        return lhs.id < rhs.id
    }

    static func loadSources(
        command: SwiftPMBuildDescription.Command,
        projectRoot: URL
    ) throws -> (evidence: [CompilerEvidenceSource], data: [String: Data]) {
        var sourceData: [String: Data] = [:]
        let evidence = try command.sources.map { path -> CompilerEvidenceSource in
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let relative = try relativePath(for: url, projectRoot: projectRoot)
            let data = try BoundedFileReader.read(from: url, maximumBytes: maximumSourceBytes)
            sourceData[relative] = data
            return CompilerEvidenceSource(path: relative, sha256: SHA256Digest.hexDigest(data))
        }.sorted { $0.path < $1.path }
        return (evidence, sourceData)
    }

    static func relativePath(for url: URL, projectRoot: URL) throws -> String {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path.hasPrefix(root + "/") else {
            throw SwiftPMCompilerDiagnosticCaptureError.uncoveredSource(path)
        }
        return String(path.dropFirst(root.count + 1))
    }
}
