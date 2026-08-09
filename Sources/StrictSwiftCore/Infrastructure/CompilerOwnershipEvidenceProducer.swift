import Foundation

public struct CompilerOwnershipGenerationInvocation: Codable, Sendable {
    public let id: String
    public let moduleName: String
    public let compilerVersion: String
    public let toolchainIdentity: String
    public let targetTriple: String
    public let optimisationMode: String
    public let wholeModule: Bool
    public let argumentsArtifact: String
    public let ownershipArtifact: String
    public let producerVersion: String
    public let normalisationVersion: String
    public let completed: Bool
    public let factsComplete: Bool
    public let sources: [String]
    public let importedModuleIdentities: [String: String]

    public init(
        id: String,
        moduleName: String,
        compilerVersion: String,
        toolchainIdentity: String,
        targetTriple: String,
        optimisationMode: String,
        wholeModule: Bool,
        argumentsArtifact: String,
        ownershipArtifact: String,
        producerVersion: String,
        normalisationVersion: String,
        completed: Bool,
        factsComplete: Bool,
        sources: [String],
        importedModuleIdentities: [String: String] = [:]
    ) {
        self.id = id
        self.moduleName = moduleName
        self.compilerVersion = compilerVersion
        self.toolchainIdentity = toolchainIdentity
        self.targetTriple = targetTriple
        self.optimisationMode = optimisationMode
        self.wholeModule = wholeModule
        self.argumentsArtifact = argumentsArtifact
        self.ownershipArtifact = ownershipArtifact
        self.producerVersion = producerVersion
        self.normalisationVersion = normalisationVersion
        self.completed = completed
        self.factsComplete = factsComplete
        self.sources = sources
        self.importedModuleIdentities = importedModuleIdentities
    }

    private enum CodingKeys: String, CodingKey {
        case id, moduleName, compilerVersion, toolchainIdentity, targetTriple
        case optimisationMode, wholeModule, argumentsArtifact, ownershipArtifact
        case producerVersion, normalisationVersion, completed, factsComplete
        case sources, importedModuleIdentities
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        moduleName = try container.decode(String.self, forKey: .moduleName)
        compilerVersion = try container.decode(String.self, forKey: .compilerVersion)
        toolchainIdentity = try container.decode(String.self, forKey: .toolchainIdentity)
        targetTriple = try container.decode(String.self, forKey: .targetTriple)
        optimisationMode = try container.decode(String.self, forKey: .optimisationMode)
        wholeModule = try container.decode(Bool.self, forKey: .wholeModule)
        argumentsArtifact = try container.decode(String.self, forKey: .argumentsArtifact)
        ownershipArtifact = try container.decode(String.self, forKey: .ownershipArtifact)
        producerVersion = try container.decode(String.self, forKey: .producerVersion)
        normalisationVersion = try container.decode(String.self, forKey: .normalisationVersion)
        completed = try container.decode(Bool.self, forKey: .completed)
        factsComplete = try container.decode(Bool.self, forKey: .factsComplete)
        sources = try container.decode([String].self, forKey: .sources)
        importedModuleIdentities = try container.decodeIfPresent(
            [String: String].self,
            forKey: .importedModuleIdentities
        ) ?? [:]
    }
}

public struct CompilerOwnershipEvidenceGenerationSpec: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public static let formatIdentifier = "swiftassist-compiler-ownership-evidence-spec"

    public let schema: Int
    public let format: String
    public let producer: String
    public let invocations: [CompilerOwnershipGenerationInvocation]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        invocations: [CompilerOwnershipGenerationInvocation]
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.invocations = invocations
    }
}

/// Strict normalized output produced by a compiler-family-specific adapter.
/// It contains no raw IR or source text.
public struct CompilerOwnershipNormalizedArtifact: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public static let formatIdentifier = "swiftassist-compiler-ownership-normalized-artifact"

    public let schema: Int
    public let format: String
    public let invocationId: String
    public let functions: [CompilerOwnershipFunctionCoverage]
    public let facts: [CompilerOwnershipFact]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        invocationId: String,
        functions: [CompilerOwnershipFunctionCoverage],
        facts: [CompilerOwnershipFact]
    ) {
        self.schema = schema
        self.format = format
        self.invocationId = invocationId
        self.functions = functions
        self.facts = facts
    }
}

public enum CompilerOwnershipEvidenceProducer {
    private static let generationSpecJSONKeys: Set<String> = [
        "schema", "format", "producer", "invocations",
    ]
    private static let generationInvocationJSONKeys: Set<String> = [
        "id", "moduleName", "compilerVersion", "toolchainIdentity", "targetTriple",
        "optimisationMode", "wholeModule", "argumentsArtifact", "ownershipArtifact",
        "producerVersion", "normalisationVersion", "completed", "factsComplete",
        "sources", "importedModuleIdentities",
    ]
    private static let normalizedArtifactJSONKeys: Set<String> = [
        "schema", "format", "invocationId", "functions", "facts",
    ]
    private static let normalizedFunctionJSONKeys: Set<String> = [
        "identity", "declarationUSR", "factKinds",
    ]
    private static let normalizedFactJSONKeys: Set<String> = [
        "invocationId", "functionIdentity", "declarationUSR", "factKind",
        "siteIdentity", "file", "line", "column", "inliningContext",
        "specialisationContext", "supportingContext",
    ]

    public static func loadSpec(
        from url: URL
    ) throws -> CompilerOwnershipEvidenceGenerationSpec {
        let data = try read(url)
        let object = try object(data, label: "generation spec")
        try rejectUnknown(
            object,
            allowed: generationSpecJSONKeys,
            path: "spec"
        )
        for (index, invocation) in (object["invocations"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(
                invocation,
                allowed: generationInvocationJSONKeys,
                path: "spec.invocations[\(index)]"
            )
        }
        do {
            return try JSONDecoder().decode(CompilerOwnershipEvidenceGenerationSpec.self, from: data)
        } catch {
            throw EvidenceProductionError.invalidSpec(error.localizedDescription)
        }
    }

    public static func generate(
        spec: CompilerOwnershipEvidenceGenerationSpec,
        projectRoot: URL
    ) throws -> CompilerOwnershipEvidenceManifest {
        guard spec.schema == CompilerOwnershipEvidenceGenerationSpec.currentSchemaVersion else {
            throw EvidenceProductionError.unsupportedSchema(spec.schema)
        }
        guard spec.format == CompilerOwnershipEvidenceGenerationSpec.formatIdentifier else {
            throw EvidenceProductionError.invalidFormat(spec.format)
        }
        guard !spec.producer.isEmpty, !spec.invocations.isEmpty,
              Set(spec.invocations.map(\.id)).count == spec.invocations.count else {
            throw EvidenceProductionError.invalidSpec("producer and unique invocations are required")
        }
        var invocations: [CompilerOwnershipInvocation] = []
        var coverage: [CompilerOwnershipInvocationCoverage] = []
        var facts: [CompilerOwnershipFact] = []
        for entry in spec.invocations.sorted(by: { $0.id < $1.id }) {
            let arguments = try readContained(entry.argumentsArtifact, projectRoot: projectRoot)
            let artifactData = try readContained(entry.ownershipArtifact, projectRoot: projectRoot)
            let artifact = try decodeArtifact(artifactData)
            guard artifact.invocationId == entry.id,
                  artifact.facts.allSatisfy({ $0.invocationId == entry.id }) else {
                throw EvidenceProductionError.invalidSpec(
                    "normalized artifact invocation identity does not match '\(entry.id)'"
                )
            }
            let sourcePaths = entry.sources.sorted()
            guard !sourcePaths.isEmpty, Set(sourcePaths).count == sourcePaths.count else {
                throw EvidenceProductionError.invalidSpec("invocation '\(entry.id)' requires unique sources")
            }
            let sources = try sourcePaths.map { path -> CompilerEvidenceSource in
                let data = try readContained(path, projectRoot: projectRoot)
                return CompilerEvidenceSource(path: path, sha256: SHA256Digest.hexDigest(data))
            }
            invocations.append(CompilerOwnershipInvocation(
                id: entry.id,
                moduleName: entry.moduleName,
                compilerVersion: entry.compilerVersion,
                toolchainIdentity: entry.toolchainIdentity,
                targetTriple: entry.targetTriple,
                optimisationMode: entry.optimisationMode,
                wholeModule: entry.wholeModule,
                argumentsSHA256: SHA256Digest.hexDigest(arguments),
                artifactSHA256: SHA256Digest.hexDigest(artifactData),
                producerVersion: entry.producerVersion,
                normalisationVersion: entry.normalisationVersion,
                completed: entry.completed,
                factsComplete: entry.factsComplete,
                sources: sources,
                importedModuleIdentities: entry.importedModuleIdentities
            ))
            coverage.append(CompilerOwnershipInvocationCoverage(
                invocationId: entry.id,
                functions: artifact.functions.sorted { $0.identity < $1.identity }
            ))
            facts.append(contentsOf: artifact.facts)
        }
        facts.sort {
            if $0.invocationId != $1.invocationId { return $0.invocationId < $1.invocationId }
            if $0.functionIdentity != $1.functionIdentity {
                return $0.functionIdentity < $1.functionIdentity
            }
            if $0.factKind != $1.factKind { return $0.factKind.rawValue < $1.factKind.rawValue }
            return $0.siteIdentity < $1.siteIdentity
        }
        let manifest = CompilerOwnershipEvidenceManifest(
            producer: spec.producer,
            invocations: invocations,
            coverage: coverage,
            facts: facts
        )
        _ = try CompilerOwnershipEvidenceStore(
            manifest: manifest,
            manifestSHA256: SHA256Digest.hexDigest("generation-validation"),
            projectRoot: projectRoot
        )
        return manifest
    }

    private static func decodeArtifact(
        _ data: Data
    ) throws -> CompilerOwnershipNormalizedArtifact {
        let object = try object(data, label: "normalized ownership artifact")
        try rejectUnknown(
            object,
            allowed: normalizedArtifactJSONKeys,
            path: "artifact"
        )
        for (index, function) in (object["functions"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(
                function,
                allowed: normalizedFunctionJSONKeys,
                path: "artifact.functions[\(index)]"
            )
        }
        for (index, fact) in (object["facts"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(
                fact,
                allowed: normalizedFactJSONKeys,
                path: "artifact.facts[\(index)]"
            )
        }
        let artifact: CompilerOwnershipNormalizedArtifact
        do { artifact = try JSONDecoder().decode(CompilerOwnershipNormalizedArtifact.self, from: data) }
        catch { throw EvidenceProductionError.invalidSpec(error.localizedDescription) }
        guard artifact.schema == CompilerOwnershipNormalizedArtifact.currentSchemaVersion,
              artifact.format == CompilerOwnershipNormalizedArtifact.formatIdentifier else {
            throw EvidenceProductionError.invalidSpec("normalized ownership artifact schema or format is unsupported")
        }
        return artifact
    }

    private static func readContained(_ path: String, projectRoot: URL) throws -> Data {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw EvidenceProductionError.invalidSpec("input paths must be normalized and project-relative: '\(path)'")
        }
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let url = projectRoot.appendingPathComponent(path)
            .resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else {
            throw EvidenceProductionError.invalidSpec("input path escapes the project root: '\(path)'")
        }
        return try read(url)
    }

    private static func read(_ url: URL) throws -> Data {
        guard let data = try? BoundedFileReader.read(
            from: url,
            maximumBytes: 64 * 1_024 * 1_024
        ) else {
            throw EvidenceProductionError.invalidSpec("input is unreadable or exceeds 64 MiB: '\(url.path)'")
        }
        return data
    }

    private static func object(_ data: Data, label: String) throws -> [String: Any] {
        let raw: Any
        do { raw = try JSONSerialization.jsonObject(with: data) }
        catch { throw EvidenceProductionError.invalidSpec("invalid \(label): \(error.localizedDescription)") }
        guard let object = raw as? [String: Any] else {
            throw EvidenceProductionError.invalidSpec("\(label) root must be an object")
        }
        return object
    }

    private static func rejectUnknown(
        _ object: [String: Any], allowed: Set<String>, path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw EvidenceProductionError.invalidSpec("unknown key '\(path).\(key)'")
        }
    }
}
