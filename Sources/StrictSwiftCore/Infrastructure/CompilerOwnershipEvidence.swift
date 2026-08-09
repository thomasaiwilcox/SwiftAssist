import Foundation

public enum CompilerOwnershipFactKind: String, Codable, CaseIterable, Sendable {
    case functionOwnershipConvention = "function-ownership-convention"
    case copyOperation = "copy-operation"
    case destroyOperation = "destroy-operation"
    case retainOperation = "retain-operation"
    case releaseOperation = "release-operation"
    case borrowScope = "borrow-scope"
    case consumeTransfer = "consume-transfer"
    case heapObjectAllocationSite = "heap-object-allocation-site"
    case stackAllocationSite = "stack-allocation-site"
    case boxAllocationSite = "box-allocation-site"
    case closureContextAllocationSite = "closure-context-allocation-site"
    case existentialBoxSite = "existential-box-site"
    case uniquenessCheckSite = "uniqueness-check-site"
    case bufferMaterialisationSite = "buffer-materialisation-site"
    case unsafeMemoryOperation = "unsafe-memory-operation"
}

public struct CompilerOwnershipInvocation: Codable, Sendable {
    public let id: String
    public let moduleName: String
    public let compilerVersion: String
    public let toolchainIdentity: String
    public let targetTriple: String
    public let optimisationMode: String
    public let wholeModule: Bool
    public let argumentsSHA256: String
    public let artifactSHA256: String
    public let producerVersion: String
    public let normalisationVersion: String
    public let completed: Bool
    public let factsComplete: Bool
    public let sources: [CompilerEvidenceSource]
    public let importedModuleIdentities: [String: String]

    public init(
        id: String,
        moduleName: String,
        compilerVersion: String,
        toolchainIdentity: String,
        targetTriple: String,
        optimisationMode: String,
        wholeModule: Bool,
        argumentsSHA256: String,
        artifactSHA256: String,
        producerVersion: String,
        normalisationVersion: String,
        completed: Bool,
        factsComplete: Bool,
        sources: [CompilerEvidenceSource],
        importedModuleIdentities: [String: String] = [:]
    ) {
        self.id = id
        self.moduleName = moduleName
        self.compilerVersion = compilerVersion
        self.toolchainIdentity = toolchainIdentity
        self.targetTriple = targetTriple
        self.optimisationMode = optimisationMode
        self.wholeModule = wholeModule
        self.argumentsSHA256 = argumentsSHA256
        self.artifactSHA256 = artifactSHA256
        self.producerVersion = producerVersion
        self.normalisationVersion = normalisationVersion
        self.completed = completed
        self.factsComplete = factsComplete
        self.sources = sources
        self.importedModuleIdentities = importedModuleIdentities
    }

    private enum CodingKeys: String, CodingKey {
        case id, moduleName, compilerVersion, toolchainIdentity, targetTriple
        case optimisationMode, wholeModule, argumentsSHA256, artifactSHA256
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
        argumentsSHA256 = try container.decode(String.self, forKey: .argumentsSHA256)
        artifactSHA256 = try container.decode(String.self, forKey: .artifactSHA256)
        producerVersion = try container.decode(String.self, forKey: .producerVersion)
        normalisationVersion = try container.decode(String.self, forKey: .normalisationVersion)
        completed = try container.decode(Bool.self, forKey: .completed)
        factsComplete = try container.decode(Bool.self, forKey: .factsComplete)
        sources = try container.decode([CompilerEvidenceSource].self, forKey: .sources)
        importedModuleIdentities = try container.decodeIfPresent(
            [String: String].self,
            forKey: .importedModuleIdentities
        ) ?? [:]
    }
}

public struct CompilerOwnershipFunctionCoverage: Codable, Hashable, Sendable {
    public let identity: String
    public let declarationUSR: String?
    public let factKinds: [CompilerOwnershipFactKind]

    public init(
        identity: String,
        declarationUSR: String? = nil,
        factKinds: [CompilerOwnershipFactKind]
    ) {
        self.identity = identity
        self.declarationUSR = declarationUSR
        self.factKinds = factKinds
    }
}

public struct CompilerOwnershipInvocationCoverage: Codable, Sendable {
    public let invocationId: String
    public let functions: [CompilerOwnershipFunctionCoverage]

    public init(invocationId: String, functions: [CompilerOwnershipFunctionCoverage]) {
        self.invocationId = invocationId
        self.functions = functions
    }
}

public struct CompilerOwnershipFact: Codable, Hashable, Sendable {
    public let invocationId: String
    public let functionIdentity: String
    public let declarationUSR: String?
    public let factKind: CompilerOwnershipFactKind
    public let siteIdentity: String
    public let file: String?
    public let line: Int?
    public let column: Int?
    public let inliningContext: String?
    public let specialisationContext: String?
    public let supportingContext: [String: String]

    public init(
        invocationId: String,
        functionIdentity: String,
        declarationUSR: String? = nil,
        factKind: CompilerOwnershipFactKind,
        siteIdentity: String,
        file: String? = nil,
        line: Int? = nil,
        column: Int? = nil,
        inliningContext: String? = nil,
        specialisationContext: String? = nil,
        supportingContext: [String: String] = [:]
    ) {
        self.invocationId = invocationId
        self.functionIdentity = functionIdentity
        self.declarationUSR = declarationUSR
        self.factKind = factKind
        self.siteIdentity = siteIdentity
        self.file = file
        self.line = line
        self.column = column
        self.inliningContext = inliningContext
        self.specialisationContext = specialisationContext
        self.supportingContext = supportingContext
    }

    private enum CodingKeys: String, CodingKey {
        case invocationId, functionIdentity, declarationUSR, factKind, siteIdentity
        case file, line, column, inliningContext, specialisationContext, supportingContext
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        invocationId = try container.decode(String.self, forKey: .invocationId)
        functionIdentity = try container.decode(String.self, forKey: .functionIdentity)
        declarationUSR = try container.decodeIfPresent(String.self, forKey: .declarationUSR)
        factKind = try container.decode(CompilerOwnershipFactKind.self, forKey: .factKind)
        siteIdentity = try container.decode(String.self, forKey: .siteIdentity)
        file = try container.decodeIfPresent(String.self, forKey: .file)
        line = try container.decodeIfPresent(Int.self, forKey: .line)
        column = try container.decodeIfPresent(Int.self, forKey: .column)
        inliningContext = try container.decodeIfPresent(String.self, forKey: .inliningContext)
        specialisationContext = try container.decodeIfPresent(
            String.self,
            forKey: .specialisationContext
        )
        supportingContext = try container.decodeIfPresent(
            [String: String].self,
            forKey: .supportingContext
        ) ?? [:]
    }
}

public struct CompilerOwnershipEvidenceManifest: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public static let formatIdentifier = "swiftassist-compiler-ownership-evidence"

    public let schema: Int
    public let format: String
    public let producer: String
    public let invocations: [CompilerOwnershipInvocation]
    public let coverage: [CompilerOwnershipInvocationCoverage]
    public let facts: [CompilerOwnershipFact]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        invocations: [CompilerOwnershipInvocation],
        coverage: [CompilerOwnershipInvocationCoverage],
        facts: [CompilerOwnershipFact]
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.invocations = invocations
        self.coverage = coverage
        self.facts = facts
    }
}

public enum CompilerOwnershipEvidenceError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case invalidJSON(String)
    case unsupportedSchema(Int)
    case invalidFormat(String)
    case invalidManifest(String)
    case sourceMismatch(path: String, expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            "Compiler-ownership evidence could not be read at '\(path)'."
        case .invalidJSON(let detail):
            "Invalid compiler-ownership evidence JSON: \(detail)"
        case .unsupportedSchema(let schema):
            "Unsupported compiler-ownership evidence schema \(schema); expected schema 1."
        case .invalidFormat(let format):
            "Invalid compiler-ownership evidence format '\(format)'; expected '\(CompilerOwnershipEvidenceManifest.formatIdentifier)'."
        case .invalidManifest(let detail):
            "Invalid compiler-ownership evidence manifest: \(detail)"
        case .sourceMismatch(let path, let expected, let actual):
            "Compiler-ownership evidence source hash mismatch for '\(path)': expected \(expected), found \(actual)."
        }
    }
}

public struct CompilerOwnershipEvidenceStore: Sendable {
    private static let manifestJSONKeys: Set<String> = [
        "schema", "format", "producer", "invocations", "coverage", "facts",
    ]
    private static let invocationJSONKeys: Set<String> = [
        "id", "moduleName", "compilerVersion", "toolchainIdentity", "targetTriple",
        "optimisationMode", "wholeModule", "argumentsSHA256", "artifactSHA256",
        "producerVersion", "normalisationVersion", "completed", "factsComplete",
        "sources", "importedModuleIdentities",
    ]
    private static let sourceJSONKeys: Set<String> = ["path", "sha256"]
    private static let coverageJSONKeys: Set<String> = ["invocationId", "functions"]
    private static let functionCoverageJSONKeys: Set<String> = [
        "identity", "declarationUSR", "factKinds",
    ]
    private static let factJSONKeys: Set<String> = [
        "invocationId", "functionIdentity", "declarationUSR", "factKind",
        "siteIdentity", "file", "line", "column", "inliningContext",
        "specialisationContext", "supportingContext",
    ]

    public let manifest: CompilerOwnershipEvidenceManifest
    public let manifestSHA256: String
    public let availability: WorkspaceCapabilityAvailability

    private let factsByFunction: [String: [CompilerOwnershipFact]]

    public static func load(
        from url: URL,
        projectRoot: URL,
        sourceFiles: [SourceFile] = []
    ) throws -> CompilerOwnershipEvidenceStore {
        let data: Data
        do {
            data = try BoundedFileReader.read(from: url, maximumBytes: 64 * 1_024 * 1_024)
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw CompilerOwnershipEvidenceError.invalidManifest("manifest exceeds 64 MiB")
        } catch {
            throw CompilerOwnershipEvidenceError.unreadable(url.path)
        }
        try validateJSONShape(data)
        let manifest: CompilerOwnershipEvidenceManifest
        do {
            manifest = try JSONDecoder().decode(CompilerOwnershipEvidenceManifest.self, from: data)
        } catch {
            throw CompilerOwnershipEvidenceError.invalidJSON(error.localizedDescription)
        }
        return try Self(
            manifest: manifest,
            manifestSHA256: SHA256Digest.hexDigest(data),
            projectRoot: projectRoot,
            sourceFiles: sourceFiles
        )
    }

    public init(
        manifest: CompilerOwnershipEvidenceManifest,
        manifestSHA256: String,
        projectRoot: URL,
        sourceFiles: [SourceFile] = []
    ) throws {
        try Self.validate(manifest, projectRoot: projectRoot, sourceFiles: sourceFiles)
        self.manifest = manifest
        self.manifestSHA256 = manifestSHA256
        availability = manifest.invocations.allSatisfy { $0.completed && $0.factsComplete }
            ? .available
            : .degraded
        factsByFunction = Dictionary(grouping: manifest.facts, by: \CompilerOwnershipFact.functionIdentity)
    }

    public func facts(functionIdentity: String) -> [CompilerOwnershipFact] {
        factsByFunction[functionIdentity, default: []].sorted(by: Self.factPrecedes)
    }

    public var workspaceOverlay: WorkspaceEvidenceOverlay {
        WorkspaceEvidenceOverlay(
            capabilityStatuses: [
                WorkspaceCapabilityStatus(
                    capability: .compilerOwnership,
                    availability: availability,
                    provenance: .compilerOwnership,
                    authoritative: availability == .available,
                    detail: availability == .available
                        ? "Hash-bound normalized compiler-ownership facts cover every declared invocation."
                        : "Compiler-ownership evidence is valid but declares partial invocation coverage."
                ),
            ],
            supportingArtifactSHA256: [manifestSHA256]
        )
    }

    private static func validate(
        _ manifest: CompilerOwnershipEvidenceManifest,
        projectRoot: URL,
        sourceFiles: [SourceFile]
    ) throws {
        guard manifest.schema == CompilerOwnershipEvidenceManifest.currentSchemaVersion else {
            throw CompilerOwnershipEvidenceError.unsupportedSchema(manifest.schema)
        }
        guard manifest.format == CompilerOwnershipEvidenceManifest.formatIdentifier else {
            throw CompilerOwnershipEvidenceError.invalidFormat(manifest.format)
        }
        try bounded(manifest.producer, name: "producer", maximum: 512)
        guard !manifest.invocations.isEmpty, manifest.invocations.count <= 4_096,
              manifest.coverage.count <= 4_096, manifest.facts.count <= 200_000 else {
            throw CompilerOwnershipEvidenceError.invalidManifest("manifest collection bounds were exceeded")
        }
        let sourcePathsByInvocation = try validateInvocations(
            manifest.invocations,
            projectRoot: projectRoot,
            sourceFiles: sourceFiles
        )
        let coverageByInvocation = try validateCoverage(
            manifest.coverage,
            sourcePathsByInvocation: sourcePathsByInvocation
        )
        try validateFacts(
            manifest.facts,
            sourcePathsByInvocation: sourcePathsByInvocation,
            coverageByInvocation: coverageByInvocation
        )
    }

    private static func validateInvocations(
        _ invocations: [CompilerOwnershipInvocation],
        projectRoot: URL,
        sourceFiles: [SourceFile]
    ) throws -> [String: Set<String>] {
        let analyzed = Dictionary(uniqueKeysWithValues: sourceFiles.map {
            (WorkspaceLoader.relativePath($0.url, from: projectRoot), $0)
        })
        var sourcePathsByInvocation: [String: Set<String>] = [:]
        for invocation in invocations {
            guard sourcePathsByInvocation[invocation.id] == nil else {
                throw CompilerOwnershipEvidenceError.invalidManifest("duplicate invocation ID '\(invocation.id)'")
            }
            try validate(invocation, projectRoot: projectRoot, analyzed: analyzed)
            sourcePathsByInvocation[invocation.id] = Set(invocation.sources.map(\.path))
        }
        return sourcePathsByInvocation
    }

    private static func validateCoverage(
        _ coverage: [CompilerOwnershipInvocationCoverage],
        sourcePathsByInvocation: [String: Set<String>]
    ) throws -> [String: [String: CompilerOwnershipFunctionCoverage]] {
        var coverageByInvocation: [String: [String: CompilerOwnershipFunctionCoverage]] = [:]
        for entry in coverage {
            guard sourcePathsByInvocation[entry.invocationId] != nil else {
                throw CompilerOwnershipEvidenceError.invalidManifest("coverage references unknown invocation '\(entry.invocationId)'")
            }
            guard coverageByInvocation[entry.invocationId] == nil else {
                throw CompilerOwnershipEvidenceError.invalidManifest("duplicate coverage for invocation '\(entry.invocationId)'")
            }
            guard !entry.functions.isEmpty, entry.functions.count <= 100_000 else {
                throw CompilerOwnershipEvidenceError.invalidManifest("coverage for '\(entry.invocationId)' requires bounded functions")
            }
            var functions: [String: CompilerOwnershipFunctionCoverage] = [:]
            for function in entry.functions {
                try bounded(function.identity, name: "function identity", maximum: 4_096)
                if let usr = function.declarationUSR {
                    try bounded(usr, name: "declaration USR", maximum: 4_096)
                }
                guard functions[function.identity] == nil,
                      !function.factKinds.isEmpty,
                      Set(function.factKinds.map(\.rawValue)).count == function.factKinds.count else {
                    throw CompilerOwnershipEvidenceError.invalidManifest("function coverage must have unique identities and fact kinds")
                }
                functions[function.identity] = function
            }
            coverageByInvocation[entry.invocationId] = functions
        }
        return coverageByInvocation
    }

    private static func validateFacts(
        _ facts: [CompilerOwnershipFact],
        sourcePathsByInvocation: [String: Set<String>],
        coverageByInvocation: [String: [String: CompilerOwnershipFunctionCoverage]]
    ) throws {
        var factKeys: Set<String> = []
        for fact in facts {
            guard sourcePathsByInvocation[fact.invocationId] != nil,
                  let function = coverageByInvocation[fact.invocationId]?[fact.functionIdentity],
                  function.factKinds.contains(fact.factKind) else {
                throw CompilerOwnershipEvidenceError.invalidManifest("fact is not backed by declared invocation/function coverage")
            }
            try bounded(fact.functionIdentity, name: "function identity", maximum: 4_096)
            try bounded(fact.siteIdentity, name: "site identity", maximum: 4_096)
            guard isSHA256Value(fact.siteIdentity) else {
                throw CompilerOwnershipEvidenceError.invalidManifest("siteIdentity must be a lowercase SHA-256, optionally prefixed by 'sha256:'")
            }
            if let file = fact.file {
                try validateRelativePath(file)
                guard sourcePathsByInvocation[fact.invocationId]?.contains(file) == true else {
                    throw CompilerOwnershipEvidenceError.invalidManifest("fact source '\(file)' is outside invocation '\(fact.invocationId)'")
                }
                guard fact.line.map({ $0 > 0 }) == true,
                      fact.column.map({ $0 > 0 }) == true else {
                    throw CompilerOwnershipEvidenceError.invalidManifest("mapped facts require positive line and column")
                }
            } else if fact.line != nil || fact.column != nil {
                throw CompilerOwnershipEvidenceError.invalidManifest("fact line/column require a source path")
            }
            if fact.declarationUSR != nil, fact.declarationUSR != function.declarationUSR {
                throw CompilerOwnershipEvidenceError.invalidManifest("fact declaration USR disagrees with function coverage")
            }
            guard fact.supportingContext.count <= 32 else {
                throw CompilerOwnershipEvidenceError.invalidManifest("supportingContext exceeds 32 entries")
            }
            for (key, value) in fact.supportingContext {
                try bounded(key, name: "supportingContext key", maximum: 128)
                try bounded(value, name: "supportingContext value", maximum: 4_096, allowEmpty: true)
            }
            let key = [fact.invocationId, fact.functionIdentity, fact.factKind.rawValue, fact.siteIdentity]
                .joined(separator: "|")
            guard factKeys.insert(key).inserted else {
                throw CompilerOwnershipEvidenceError.invalidManifest("duplicate normalized fact site '\(fact.siteIdentity)'")
            }
        }
    }

    private static func validate(
        _ invocation: CompilerOwnershipInvocation,
        projectRoot: URL,
        analyzed: [String: SourceFile]
    ) throws {
        for (name, value) in [
            ("invocation ID", invocation.id), ("module name", invocation.moduleName),
            ("compiler version", invocation.compilerVersion), ("target triple", invocation.targetTriple),
            ("optimisation mode", invocation.optimisationMode), ("producer version", invocation.producerVersion),
            ("normalisation version", invocation.normalisationVersion),
        ] {
            try bounded(value, name: name, maximum: 4_096)
        }
        guard isSHA256Value(invocation.toolchainIdentity),
              isSHA256Value(invocation.argumentsSHA256),
              isSHA256Value(invocation.artifactSHA256) else {
            throw CompilerOwnershipEvidenceError.invalidManifest("toolchain, arguments, and artifact identities must be lowercase SHA-256 values")
        }
        guard invocation.completed || !invocation.factsComplete else {
            throw CompilerOwnershipEvidenceError.invalidManifest("an incomplete invocation cannot attest complete facts")
        }
        guard !invocation.sources.isEmpty, invocation.sources.count <= 100_000,
              Set(invocation.sources.map(\.path)).count == invocation.sources.count else {
            throw CompilerOwnershipEvidenceError.invalidManifest("invocations require unique bounded source paths")
        }
        for source in invocation.sources {
            try validateRelativePath(source.path)
            guard isSHA256Value(source.sha256) else {
                throw CompilerOwnershipEvidenceError.invalidManifest("source '\(source.path)' has an invalid SHA-256")
            }
            let url = try containedURL(path: source.path, projectRoot: projectRoot)
            let actual: String
            if let parsed = analyzed[source.path] {
                actual = parsed.contentSHA256
            } else {
                guard let digest = try? SHA256Digest.hexDigest(contentsOf: url) else {
                    throw CompilerOwnershipEvidenceError.invalidManifest("source '\(source.path)' is unreadable")
                }
                actual = digest
            }
            guard actual == normalizedSHA256(source.sha256) else {
                throw CompilerOwnershipEvidenceError.sourceMismatch(
                    path: source.path,
                    expected: normalizedSHA256(source.sha256),
                    actual: actual
                )
            }
        }
        guard invocation.importedModuleIdentities.count <= 2_048 else {
            throw CompilerOwnershipEvidenceError.invalidManifest("imported module identity bound exceeded")
        }
        for (module, identity) in invocation.importedModuleIdentities {
            try bounded(module, name: "imported module", maximum: 512)
            guard isSHA256Value(identity) else {
                throw CompilerOwnershipEvidenceError.invalidManifest("imported module identities must be SHA-256 values")
            }
        }
    }

    private static func validateJSONShape(_ data: Data) throws {
        let raw: Any
        do { raw = try JSONSerialization.jsonObject(with: data) }
        catch { throw CompilerOwnershipEvidenceError.invalidJSON(error.localizedDescription) }
        guard let root = raw as? [String: Any] else {
            throw CompilerOwnershipEvidenceError.invalidManifest("top-level value must be an object")
        }
        guard let schema = root["schema"] as? Int else {
            throw CompilerOwnershipEvidenceError.invalidManifest("integer schema is required")
        }
        guard schema == CompilerOwnershipEvidenceManifest.currentSchemaVersion else {
            throw CompilerOwnershipEvidenceError.unsupportedSchema(schema)
        }
        try rejectUnknown(root, allowed: manifestJSONKeys, path: "manifest")
        for (index, value) in (root["invocations"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(
                value,
                allowed: invocationJSONKeys,
                path: "invocations[\(index)]"
            )
            for (sourceIndex, source) in (value["sources"] as? [[String: Any]] ?? []).enumerated() {
                try rejectUnknown(
                    source,
                    allowed: sourceJSONKeys,
                    path: "invocations[\(index)].sources[\(sourceIndex)]"
                )
            }
        }
        for (index, value) in (root["coverage"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(value, allowed: coverageJSONKeys, path: "coverage[\(index)]")
            for (functionIndex, function) in (value["functions"] as? [[String: Any]] ?? []).enumerated() {
                try rejectUnknown(
                    function,
                    allowed: functionCoverageJSONKeys,
                    path: "coverage[\(index)].functions[\(functionIndex)]"
                )
            }
        }
        for (index, value) in (root["facts"] as? [[String: Any]] ?? []).enumerated() {
            try rejectUnknown(value, allowed: factJSONKeys, path: "facts[\(index)]")
        }
    }

    private static func rejectUnknown(
        _ object: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw CompilerOwnershipEvidenceError.invalidManifest("unknown key '\(path).\(key)'")
        }
    }

    private static func bounded(
        _ value: String,
        name: String,
        maximum: Int,
        allowEmpty: Bool = false
    ) throws {
        let count = value.utf8.count
        guard count <= maximum, allowEmpty || count > 0 else {
            throw CompilerOwnershipEvidenceError.invalidManifest("\(name) must contain 1...\(maximum) UTF-8 bytes")
        }
    }

    private static func validateRelativePath(_ path: String) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw CompilerOwnershipEvidenceError.invalidManifest("source paths must be normalized and project-relative: '\(path)'")
        }
    }

    private static func containedURL(path: String, projectRoot: URL) throws -> URL {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = projectRoot.appendingPathComponent(path)
            .resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path.hasPrefix(root.path + "/") else {
            throw CompilerOwnershipEvidenceError.invalidManifest("source path escapes the project root: '\(path)'")
        }
        return candidate
    }

    private static func isSHA256Value(_ value: String) -> Bool {
        let normalized = normalizedSHA256(value)
        return normalized.count == 64 && normalized.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    private static func normalizedSHA256(_ value: String) -> String {
        value.hasPrefix("sha256:") ? String(value.dropFirst("sha256:".count)) : value
    }

    private static func factPrecedes(_ lhs: CompilerOwnershipFact, _ rhs: CompilerOwnershipFact) -> Bool {
        (lhs.functionIdentity, lhs.factKind.rawValue, lhs.siteIdentity) <
            (rhs.functionIdentity, rhs.factKind.rawValue, rhs.siteIdentity)
    }
}

public enum CompilerOwnershipComparisonOutcome: String, Codable, Sendable {
    case comparable
    case unassessable
}

public struct CompilerOwnershipFactDelta: Codable, Hashable, Sendable {
    public let factKind: CompilerOwnershipFactKind
    public let baselineCount: Int
    public let candidateCount: Int
    public let delta: Int
    public let addedSiteIdentities: [String]
    public let removedSiteIdentities: [String]
}

public struct CompilerOwnershipComparison: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let outcome: CompilerOwnershipComparisonOutcome
    public let reason: String?
    public let deltas: [CompilerOwnershipFactDelta]

    public init(
        outcome: CompilerOwnershipComparisonOutcome,
        reason: String? = nil,
        deltas: [CompilerOwnershipFactDelta] = []
    ) {
        schemaVersion = 1
        format = "swiftassist-compiler-ownership-comparison"
        self.outcome = outcome
        self.reason = reason
        self.deltas = deltas
    }
}

public enum CompilerOwnershipEvidenceComparator {
    public static func compare(
        baseline: CompilerOwnershipEvidenceManifest,
        candidate: CompilerOwnershipEvidenceManifest,
        functionIdentities: Set<String>? = nil
    ) -> CompilerOwnershipComparison {
        let baselineInvocations = Dictionary(uniqueKeysWithValues: baseline.invocations.map { ($0.id, $0) })
        let candidateInvocations = Dictionary(uniqueKeysWithValues: candidate.invocations.map { ($0.id, $0) })
        guard baselineInvocations.keys.sorted() == candidateInvocations.keys.sorted() else {
            return .init(outcome: .unassessable, reason: "compiler-ownership-invocation-scope-mismatch")
        }
        for id in baselineInvocations.keys.sorted() {
            guard let lhs = baselineInvocations[id], let rhs = candidateInvocations[id],
                  comparisonIdentity(lhs) == comparisonIdentity(rhs) else {
                return .init(outcome: .unassessable, reason: "compiler-ownership-toolchain-or-build-mismatch")
            }
        }
        let baselineFacts = baseline.facts.filter {
            functionIdentities?.contains($0.functionIdentity) ?? true
        }
        let candidateFacts = candidate.facts.filter {
            functionIdentities?.contains($0.functionIdentity) ?? true
        }
        let deltas = CompilerOwnershipFactKind.allCases.map { kind -> CompilerOwnershipFactDelta in
            let lhs = Set(baselineFacts.filter { $0.factKind == kind }.map(comparisonSiteIdentity))
            let rhs = Set(candidateFacts.filter { $0.factKind == kind }.map(comparisonSiteIdentity))
            return CompilerOwnershipFactDelta(
                factKind: kind,
                baselineCount: lhs.count,
                candidateCount: rhs.count,
                delta: rhs.count - lhs.count,
                addedSiteIdentities: rhs.subtracting(lhs).sorted(),
                removedSiteIdentities: lhs.subtracting(rhs).sorted()
            )
        }
        return .init(outcome: .comparable, deltas: deltas)
    }

    private static func comparisonIdentity(_ value: CompilerOwnershipInvocation) -> String {
        [
            value.id, value.moduleName, value.compilerVersion, value.toolchainIdentity,
            value.targetTriple, value.optimisationMode, String(value.wholeModule),
            value.argumentsSHA256, value.producerVersion, value.normalisationVersion,
            value.sources.map(\.path).sorted().joined(separator: ","),
            value.importedModuleIdentities.sorted { $0.key < $1.key }.map {
                "\($0.key)=\($0.value)"
            }.joined(separator: ","),
        ].joined(separator: "|")
    }

    private static func comparisonSiteIdentity(_ value: CompilerOwnershipFact) -> String {
        [value.invocationId, value.functionIdentity, value.siteIdentity].joined(separator: "|")
    }
}
