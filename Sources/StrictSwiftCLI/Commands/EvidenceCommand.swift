import ArgumentParser
import Foundation
import SwiftAssistCore

struct EvidenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "evidence",
        abstract: "Generate, merge, and validate hash-bound evidence",
        subcommands: [
            ValidateEvidenceCommand.self,
            GenerateProjectEvidenceCommand.self,
            GenerateCompilerEvidenceCommand.self,
            CaptureSwiftPMCompilerDiagnosticsCommand.self,
            ExportResolvedCallsCommand.self,
            GenerateCompilerOwnershipEvidenceCommand.self,
            MergeEvidenceCommand.self,
        ]
    )
}

private struct CaptureSwiftPMCompilerDiagnosticsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "capture-swiftpm-diagnostics",
        abstract: "Replay existing SwiftPM module metadata as read-only compiler diagnostics"
    )

    @Argument(help: "Swift files or directories to cover (defaults to the project root)")
    var paths: [String] = []

    @Option(name: .long, help: "Project root containing the selected sources")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "Existing SwiftPM scratch/build directory containing description.json")
    var semanticBuildPath: String

    @Option(
        name: .long,
        help: "Comma-separated supported rule IDs (defaults to every built-in diagnostic mapping)"
    )
    var rules: String?

    @Option(name: .long, help: "Output strictswift-compiler-evidence JSON path")
    var output: String

    func run() async throws {
        let root = URL(fileURLWithPath: projectRoot)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let inputs = paths.map { URL(fileURLWithPath: $0, relativeTo: root) }
        let workspace = try await WorkspaceLoader().load(paths: inputs, projectRoot: root)
        let coveredRules = try parsedRuleIDs()
        let manifest = try SwiftPMCompilerDiagnosticExporter.export(
            projectRoot: root,
            sourceFiles: workspace.sourceFiles,
            buildPath: URL(fileURLWithPath: semanticBuildPath, relativeTo: root).standardizedFileURL,
            coveredRuleIds: coveredRules
        )
        try writeValidatedEvidence(
            try encodedJSON(manifest),
            to: URL(fileURLWithPath: output),
            kind: "compiler",
            projectRoot: root
        )
    }

    private func parsedRuleIDs() throws -> Set<String> {
        guard let rules else {
            return SwiftPMCompilerDiagnosticExporter.supportedRuleIds
        }
        let values = rules.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !values.isEmpty, values.allSatisfy({ !$0.isEmpty }),
              Set(values).count == values.count else {
            throw ValidationError("--rules must contain unique, non-empty comma-separated rule IDs.")
        }
        let result = Set(values)
        let unsupported = result.subtracting(SwiftPMCompilerDiagnosticExporter.supportedRuleIds)
        guard unsupported.isEmpty else {
            throw ValidationError(
                "Unsupported SwiftPM diagnostic rules: \(unsupported.sorted().joined(separator: ", "))."
            )
        }
        return result
    }
}

private struct ExportResolvedCallsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "export-resolved-calls",
        abstract: "Export complete SourceKit-resolved blocking and critical-section evidence"
    )

    @Argument(help: "Swift files or directories to cover (defaults to the project root)")
    var paths: [String] = []

    @Option(name: .long, help: "Project root containing the selected sources")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "Existing SwiftPM build directory used for semantic queries")
    var semanticBuildPath: String?

    @Option(name: .long, help: "Output strictswift-resolved-call-export JSON path")
    var output: String

    func run() async throws {
        let root = URL(fileURLWithPath: projectRoot)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let inputs = paths.map { URL(fileURLWithPath: $0, relativeTo: root) }
        let workspace = try await WorkspaceLoader().load(
            paths: inputs,
            projectRoot: root
        )
        let artifact = try await CompilerResolvedCallExporter.export(
            projectRoot: root,
            sourceFiles: workspace.sourceFiles,
            buildPath: semanticBuildPath.map {
                URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
            }
        )
        try write(try encodedJSON(artifact), to: URL(fileURLWithPath: output))
    }
}

private struct ValidateEvidenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "validate",
        abstract: "Validate evidence hashes, shape, coverage, and locations"
    )

    @Argument(help: "Path to a supported evidence manifest or artifact")
    var manifest: String

    @Option(name: .long, help: "Evidence kind (compiler|project|compiler-ownership|runtime-memory)")
    var kind: String

    @Option(name: .long, help: "Project root used to resolve evidence paths")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "SwiftPM build directory required for resolved-call artifacts")
    var semanticBuildPath: String?

    @Option(name: .long, help: "Write the JSON validation report to this path")
    var output: String?

    func run() throws {
        let normalizedKind = try evidenceKind(kind)
        let root = URL(fileURLWithPath: projectRoot).standardizedFileURL
        let manifestURL = URL(fileURLWithPath: manifest)
        let report = try validateEvidence(
            at: manifestURL,
            kind: normalizedKind,
            projectRoot: root,
            semanticBuildPath: semanticBuildPath.map {
                URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
            }
        )
        let rendered = try encodedJSON(report)
        if let output {
            try write(rendered, to: URL(fileURLWithPath: output))
        } else {
            print(String(decoding: rendered, as: UTF8.self), terminator: "")
        }
    }
}

private struct GenerateProjectEvidenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate-project",
        abstract: "Generate project evidence from exported JSON and plist artifacts"
    )

    @Argument(help: "Path to a strictswift-project-evidence-spec JSON file")
    var spec: String

    @Option(name: .long, help: "Project root used to resolve every declared input")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "Output project-evidence JSON path")
    var output: String

    func run() throws {
        let root = URL(fileURLWithPath: projectRoot).standardizedFileURL
        let generationSpec = try ProjectEvidenceProducer.loadSpec(from: URL(fileURLWithPath: spec))
        let manifest = try ProjectEvidenceProducer.generate(spec: generationSpec, projectRoot: root)
        let outputURL = URL(fileURLWithPath: output)
        try writeValidatedEvidence(
            try encodedJSON(manifest),
            to: outputURL,
            kind: "project",
            projectRoot: root
        )
    }
}

private struct GenerateCompilerEvidenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate-compiler",
        abstract: "Normalize captured compiler diagnostics and resolved-call exports"
    )

    @Argument(help: "Path to a strictswift-compiler-evidence-spec JSON file")
    var spec: String

    @Option(name: .long, help: "Project root used to resolve every declared input")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "Output compiler-evidence JSON path")
    var output: String

    func run() throws {
        let root = URL(fileURLWithPath: projectRoot).standardizedFileURL
        let generationSpec = try CompilerEvidenceProducer.loadSpec(from: URL(fileURLWithPath: spec))
        let manifest = try CompilerEvidenceProducer.generate(
            spec: generationSpec,
            projectRoot: root,
            compilerRuleIds: compilerRuleIds
        )
        let outputURL = URL(fileURLWithPath: output)
        try writeValidatedEvidence(
            try encodedJSON(manifest),
            to: outputURL,
            kind: "compiler",
            projectRoot: root
        )
    }
}

private struct GenerateCompilerOwnershipEvidenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate-compiler-ownership",
        abstract: "Bind normalized compiler-family ownership facts to exact build artifacts and sources"
    )

    @Argument(help: "Path to a swiftassist-compiler-ownership-evidence-spec JSON file")
    var spec: String

    @Option(name: .long, help: "Project root used to resolve every declared input")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "Output compiler-ownership evidence JSON path")
    var output: String

    func run() throws {
        let root = URL(fileURLWithPath: projectRoot).standardizedFileURL
        let generationSpec = try CompilerOwnershipEvidenceProducer.loadSpec(
            from: URL(fileURLWithPath: spec)
        )
        let manifest = try CompilerOwnershipEvidenceProducer.generate(
            spec: generationSpec,
            projectRoot: root
        )
        try writeValidatedEvidence(
            try encodedJSON(manifest),
            to: URL(fileURLWithPath: output),
            kind: "compiler-ownership",
            projectRoot: root
        )
    }
}

private struct MergeEvidenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "merge",
        abstract: "Merge or bundle validated evidence without weakening its bindings"
    )

    @Argument(help: "Two or more compatible evidence manifests or artifacts")
    var manifests: [String]

    @Option(name: .long, help: "Evidence kind (compiler|project|compiler-ownership)")
    var kind: String

    @Option(name: .long, help: "Project root used to resolve evidence paths")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "SwiftPM build directory required for resolved-call compiler inputs")
    var semanticBuildPath: String?

    @Option(name: .long, help: "Output merged evidence JSON path")
    var output: String

    func run() throws {
        guard manifests.count >= 2 else {
            throw ValidationError("Evidence merge requires at least two manifests.")
        }
        let normalizedKind = try evidenceKind(kind)
        let root = URL(fileURLWithPath: projectRoot).standardizedFileURL
        let resolvedBuildPath = semanticBuildPath.map {
            URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
        }
        let urls = manifests.map { URL(fileURLWithPath: $0) }
        for url in urls {
            _ = try validateEvidence(
                at: url,
                kind: normalizedKind,
                projectRoot: root,
                semanticBuildPath: resolvedBuildPath
            )
        }

        let rendered: Data
        if normalizedKind == "compiler" {
            rendered = try mergedCompilerEvidence(from: urls)
        } else if normalizedKind == "project" {
            let decoded = try urls.map { try decode(ProjectEvidenceManifest.self, from: $0) }
            rendered = try encodedJSON(EvidenceManifestMerger.mergeProject(decoded))
        } else if normalizedKind == "compiler-ownership" {
            let decoded = try urls.map {
                try decode(CompilerOwnershipEvidenceManifest.self, from: $0)
            }
            rendered = try encodedJSON(
                EvidenceManifestMerger.mergeCompilerOwnership(decoded)
            )
        } else {
            throw ValidationError("Runtime-memory manifests are scenario-specific and cannot be merged.")
        }
        let outputURL = URL(fileURLWithPath: output)
        try writeValidatedEvidence(
            rendered,
            to: outputURL,
            kind: normalizedKind,
            projectRoot: root,
            semanticBuildPath: resolvedBuildPath
        )
    }

    private func mergedCompilerEvidence(from urls: [URL]) throws -> Data {
        var decodedManifests: [CompilerEvidenceManifest] = []
        var decodedArtifacts: [CompilerResolvedCallArtifact] = []
        for url in urls {
            let header = try decode(EvidenceFormatHeader.self, from: url)
            switch header.format {
            case CompilerEvidenceManifest.formatIdentifier:
                decodedManifests.append(try decode(CompilerEvidenceManifest.self, from: url))
            case CompilerResolvedCallArtifact.formatIdentifier:
                decodedArtifacts.append(try decode(CompilerResolvedCallArtifact.self, from: url))
            case CompilerEvidenceBundle.formatIdentifier:
                let bundle = try decode(CompilerEvidenceBundle.self, from: url)
                decodedManifests.append(contentsOf: bundle.manifests)
                decodedArtifacts.append(contentsOf: bundle.resolvedCallArtifacts)
            default:
                throw ValidationError(
                    "Unsupported compiler evidence format '\(header.format)' in '\(url.path)'."
                )
            }
        }
        if decodedArtifacts.isEmpty {
            return try encodedJSON(EvidenceManifestMerger.mergeCompiler(decodedManifests))
        }
        return try encodedJSON(EvidenceManifestMerger.bundleCompiler(
            manifests: decodedManifests,
            resolvedCallArtifacts: decodedArtifacts
        ))
    }
}

private func validateEvidence(
    at manifestURL: URL,
    kind: String,
    projectRoot: URL,
    semanticBuildPath: URL? = nil
) throws -> EvidenceValidationReport {
    if kind == "compiler-ownership" {
        let decoded = try decode(CompilerOwnershipEvidenceManifest.self, from: manifestURL)
        let sourceFiles = try loadEvidenceSourceFiles(
            paths: decoded.invocations.flatMap { $0.sources.map(\.path) },
            projectRoot: projectRoot
        )
        let store = try CompilerOwnershipEvidenceStore.load(
            from: manifestURL,
            projectRoot: projectRoot,
            sourceFiles: sourceFiles
        )
        return EvidenceValidationReport(
            evidenceSchemaVersion: decoded.schema,
            kind: kind,
            format: decoded.format,
            producer: decoded.producer,
            manifestSHA256: store.manifestSHA256,
            sourceCount: sourceFiles.count,
            coverageCount: decoded.coverage.count,
            findingCount: decoded.facts.count
        )
    }
    if kind == "runtime-memory" {
        let decoded = try decode(RuntimeMemoryEvidenceManifest.self, from: manifestURL)
        let store = try RuntimeMemoryEvidenceStore.load(from: manifestURL)
        return EvidenceValidationReport(
            evidenceSchemaVersion: decoded.schema,
            kind: kind,
            format: decoded.format,
            producer: decoded.producer,
            manifestSHA256: store.manifestSHA256,
            sourceCount: 1,
            coverageCount: decoded.metrics.count,
            findingCount: decoded.retainedRoots.count
        )
    }
    if kind == "compiler" {
        return try validateCompilerEvidence(
            at: manifestURL,
            projectRoot: projectRoot,
            semanticBuildPath: semanticBuildPath
        )
    }

    let decoded = try decode(ProjectEvidenceManifest.self, from: manifestURL)
    let sourceFiles = try loadEvidenceSourceFiles(
        paths: decoded.targets.flatMap { $0.sources.map(\.path) },
        projectRoot: projectRoot
    )
    let store = try ProjectEvidenceStore.load(
        from: manifestURL,
        projectRoot: projectRoot,
        sourceFiles: sourceFiles,
        projectEvidenceRuleIds: projectRuleIds
    )
    return EvidenceValidationReport(
        evidenceSchemaVersion: decoded.schema,
        kind: kind,
        format: decoded.format,
        producer: decoded.producer,
        manifestSHA256: store.manifestSHA256,
        sourceCount: sourceFiles.count,
        coverageCount: decoded.coverage.count,
        findingCount: decoded.findings.count
    )
}

private func validateCompilerEvidence(
    at manifestURL: URL,
    projectRoot: URL,
    semanticBuildPath: URL?
) throws -> EvidenceValidationReport {
    let header = try decode(EvidenceFormatHeader.self, from: manifestURL)
    if header.format == CompilerEvidenceBundle.formatIdentifier {
        let bundle = try decode(CompilerEvidenceBundle.self, from: manifestURL)
        let manifestPaths = bundle.manifests.flatMap {
            $0.invocations.flatMap { $0.sources.map(\.path) }
        }
        let artifactPaths = bundle.resolvedCallArtifacts.flatMap {
            $0.sources?.map(\.path) ?? []
        }
        let sourceFiles = try loadEvidenceSourceFiles(
            paths: manifestPaths + artifactPaths,
            projectRoot: projectRoot
        )
        let store = try CompilerEvidenceStore.load(
            from: manifestURL,
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            compilerRuleIds: compilerRuleIds,
            semanticBuildPath: semanticBuildPath
        )
        let manifestCoverageCount = bundle.manifests.reduce(0) { $0 + $1.coverage.count }
        let artifactCoverageCount = bundle.resolvedCallArtifacts.reduce(0) {
            $0 + ($1.schema == 2 ? 1 : $1.coveredRuleIds?.count ?? 0)
        }
        return EvidenceValidationReport(
            evidenceSchemaVersion: bundle.schema,
            kind: "compiler",
            format: bundle.format,
            producer: bundle.producer,
            manifestSHA256: store.manifestSHA256,
            sourceCount: sourceFiles.count,
            coverageCount: manifestCoverageCount + artifactCoverageCount,
            findingCount: bundle.manifests.reduce(0) { $0 + $1.findings.count } +
                bundle.resolvedCallArtifacts.reduce(0) { $0 + $1.calls.count }
        )
    }
    if header.format == CompilerResolvedCallArtifact.formatIdentifier {
        let artifact = try decode(CompilerResolvedCallArtifact.self, from: manifestURL)
        let sourceFiles = try loadEvidenceSourceFiles(
            paths: artifact.sources?.map(\.path) ?? [],
            projectRoot: projectRoot
        )
        let store = try CompilerEvidenceStore.load(
            from: manifestURL,
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            compilerRuleIds: compilerRuleIds,
            semanticBuildPath: semanticBuildPath
        )
        return EvidenceValidationReport(
            evidenceSchemaVersion: artifact.schema,
            kind: "compiler",
            format: artifact.format,
            producer: artifact.provenance?.engine ?? "unknown",
            manifestSHA256: store.manifestSHA256,
            sourceCount: sourceFiles.count,
            coverageCount: artifact.schema == 2
                ? 1
                : artifact.coveredRuleIds?.count ?? 0,
            findingCount: artifact.calls.count
        )
    }

    let decoded = try decode(CompilerEvidenceManifest.self, from: manifestURL)
    let sourceFiles = try loadEvidenceSourceFiles(
        paths: decoded.invocations.flatMap { $0.sources.map(\.path) },
        projectRoot: projectRoot
    )
    let store = try CompilerEvidenceStore.load(
        from: manifestURL,
        projectRoot: projectRoot,
        sourceFiles: sourceFiles,
        compilerRuleIds: compilerRuleIds
    )
    return EvidenceValidationReport(
        evidenceSchemaVersion: decoded.schema,
        kind: "compiler",
        format: decoded.format,
        producer: decoded.producer,
        manifestSHA256: store.manifestSHA256,
        sourceCount: sourceFiles.count,
        coverageCount: decoded.coverage.count,
        findingCount: decoded.findings.count
    )
}

private struct EvidenceFormatHeader: Decodable {
    let format: String
}

private var compilerRuleIds: Set<String> {
    Set(
        RuleEngine.defaultRegistry.descriptors
            .filter { $0.provenance == .compiler }
            .map(\.id)
    )
}

private var projectRuleIds: Set<String> {
    Set(
        RuleEngine.defaultRegistry.descriptors
            .filter { $0.requiredCapabilities.contains(.projectEvidence) }
            .map(\.id)
    )
}

private func evidenceKind(_ value: String) throws -> String {
    let kind = value.lowercased()
    guard ["compiler", "project", "compiler-ownership", "runtime-memory"].contains(kind) else {
        throw ValidationError(
            "Unknown evidence kind '\(kind)'. Expected compiler, project, compiler-ownership, or runtime-memory."
        )
    }
    return kind
}

private func loadEvidenceSourceFiles(paths: [String], projectRoot: URL) throws -> [SourceFile] {
    let uniquePaths = Set(paths).sorted()
    guard !uniquePaths.isEmpty else {
        throw ValidationError("Evidence manifest does not declare any sources.")
    }
    return try uniquePaths.map { path in
        try EvidenceCLIPath.validateRelative(path)
        return try SourceFile(url: projectRoot.appendingPathComponent(path))
    }
}

private enum EvidenceCLIPath {
    static func validateRelative(_ path: String) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ValidationError(
                "Evidence source paths must be normalized relative paths: '\(path)'."
            )
        }
    }
}

private func decode<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
    do {
        let data = try BoundedFileReader.read(
            from: url,
            maximumBytes: StructuredDocumentLimits.evidenceOrState
        )
        return try JSONDecoder().decode(T.self, from: data)
    } catch {
        throw ValidationError("Evidence manifest at '\(url.path)' is invalid: \(error.localizedDescription)")
    }
}

private func encodedJSON<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    var data = try encoder.encode(value)
    data.append(0x0A)
    return data
}

private func write(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try data.write(to: url, options: .atomic)
}

private func writeValidatedEvidence(
    _ data: Data,
    to outputURL: URL,
    kind: String,
    projectRoot: URL,
    semanticBuildPath: URL? = nil
) throws {
    let temporaryURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("strictswift-evidence-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: temporaryURL) }
    try data.write(to: temporaryURL, options: .atomic)
    _ = try validateEvidence(
        at: temporaryURL,
        kind: kind,
        projectRoot: projectRoot,
        semanticBuildPath: semanticBuildPath
    )
    try write(data, to: outputURL)
}

private struct EvidenceValidationReport: Encodable {
    let schemaVersion = 3
    let formatIdentifier = "strictswift-evidence-validation"
    let valid = true
    let evidenceSchemaVersion: Int
    let kind: String
    let format: String
    let producer: String
    let manifestSHA256: String
    let sourceCount: Int
    let coverageCount: Int
    let findingCount: Int
}
