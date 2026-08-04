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
            GenerateCompilerOwnershipEvidenceCommand.self,
            MergeEvidenceCommand.self,
        ]
    )
}

private struct ValidateEvidenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "validate",
        abstract: "Validate evidence hashes, shape, coverage, and locations"
    )

    @Argument(help: "Path to the schema-v2 evidence manifest")
    var manifest: String

    @Option(name: .long, help: "Evidence kind (compiler|project|compiler-ownership|runtime-memory)")
    var kind: String

    @Option(name: .long, help: "Project root used to resolve evidence paths")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "Write the JSON validation report to this path")
    var output: String?

    func run() throws {
        let normalizedKind = try evidenceKind(kind)
        let root = URL(fileURLWithPath: projectRoot).standardizedFileURL
        let manifestURL = URL(fileURLWithPath: manifest)
        let report = try validateEvidence(at: manifestURL, kind: normalizedKind, projectRoot: root)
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
        abstract: "Normalize a captured compiler diagnostic stream using stable diagnostic IDs"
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
        abstract: "Merge validated manifests without weakening their evidence bindings"
    )

    @Argument(help: "Two or more schema-v2 evidence manifests")
    var manifests: [String]

    @Option(name: .long, help: "Evidence kind (compiler|project|compiler-ownership)")
    var kind: String

    @Option(name: .long, help: "Project root used to resolve evidence paths")
    var projectRoot: String = FileManager.default.currentDirectoryPath

    @Option(name: .long, help: "Output merged evidence JSON path")
    var output: String

    func run() throws {
        guard manifests.count >= 2 else {
            throw ValidationError("Evidence merge requires at least two manifests.")
        }
        let normalizedKind = try evidenceKind(kind)
        let root = URL(fileURLWithPath: projectRoot).standardizedFileURL
        let urls = manifests.map { URL(fileURLWithPath: $0) }
        for url in urls {
            _ = try validateEvidence(at: url, kind: normalizedKind, projectRoot: root)
        }

        let rendered: Data
        if normalizedKind == "compiler" {
            let decoded = try urls.map { try decode(CompilerEvidenceManifest.self, from: $0) }
            rendered = try encodedJSON(EvidenceManifestMerger.mergeCompiler(decoded))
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
            projectRoot: root
        )
    }
}

private func validateEvidence(
    at manifestURL: URL,
    kind: String,
    projectRoot: URL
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
            kind: kind,
            format: decoded.format,
            producer: decoded.producer,
            manifestSHA256: store.manifestSHA256,
            sourceCount: sourceFiles.count,
            coverageCount: decoded.coverage.count,
            findingCount: decoded.findings.count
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
        kind: kind,
        format: decoded.format,
        producer: decoded.producer,
        manifestSHA256: store.manifestSHA256,
        sourceCount: sourceFiles.count,
        coverageCount: decoded.coverage.count,
        findingCount: decoded.findings.count
    )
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
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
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
    projectRoot: URL
) throws {
    let temporaryURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("strictswift-evidence-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: temporaryURL) }
    try data.write(to: temporaryURL, options: .atomic)
    _ = try validateEvidence(at: temporaryURL, kind: kind, projectRoot: projectRoot)
    try write(data, to: outputURL)
}

private struct EvidenceValidationReport: Encodable {
    let schemaVersion = 2
    let formatIdentifier = "strictswift-evidence-validation"
    let valid = true
    let kind: String
    let format: String
    let producer: String
    let manifestSHA256: String
    let sourceCount: Int
    let coverageCount: Int
    let findingCount: Int
}
