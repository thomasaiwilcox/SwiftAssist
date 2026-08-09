import Foundation

enum CompilerEvidenceDocumentCodec {
    private struct EvidenceFormatHeader: Decodable {
        let format: String
    }

    private static let manifestKeys: Set<String> = [
        "schema", "format", "producer", "invocations", "coverage", "findings",
    ]
    private static let schema2InvocationKeys: Set<String> = [
        "id", "moduleName", "compilerVersion", "argumentsSHA256",
        "diagnosticsSHA256", "exitStatus", "diagnosticsComplete", "sources",
    ]
    private static let schema3InvocationKeys = schema2InvocationKeys.union([
        "resolvedCallsSHA256", "resolvedCallsComplete",
    ])
    private static let sourceKeys: Set<String> = ["path", "sha256"]
    private static let coverageKeys: Set<String> = ["ruleId", "invocationIds"]
    private static let findingKeys: Set<String> = [
        "ruleId", "invocationId", "factKind", "diagnosticId",
        "declarationUSR", "message", "file", "line", "column",
        "matchedConstruct", "supportingContext",
    ]
    private static let bundleKeys: Set<String> = [
        "schema", "format", "producer", "manifests", "resolvedCallArtifacts",
    ]

    static func format(in data: Data) throws -> String {
        do {
            return try JSONDecoder().decode(EvidenceFormatHeader.self, from: data).format
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
    }

    static func decodeManifest(_ data: Data) throws -> CompilerEvidenceManifest {
        try validateManifestJSONShape(data)
        do {
            return try JSONDecoder().decode(CompilerEvidenceManifest.self, from: data)
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
    }

    static func decodeBundle(_ data: Data, path: String) throws -> CompilerEvidenceBundle {
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
        guard let object = raw as? [String: Any] else {
            throw CompilerEvidenceError.invalidManifest("bundle top-level value must be an object")
        }
        try rejectUnknownKeys(object, allowed: bundleKeys, path: "bundle")
        guard object["schema"] as? Int == CompilerEvidenceBundle.currentSchemaVersion else {
            throw CompilerEvidenceError.invalidManifest("compiler evidence bundle schema must be 1")
        }
        guard object["format"] as? String == CompilerEvidenceBundle.formatIdentifier else {
            throw CompilerEvidenceError.invalidManifest(
                "compiler evidence bundle format must be '\(CompilerEvidenceBundle.formatIdentifier)'"
            )
        }
        guard let producer = object["producer"] as? String,
              !producer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CompilerEvidenceError.invalidManifest("compiler evidence bundle producer must not be empty")
        }
        guard let rawManifests = object["manifests"] as? [[String: Any]],
              let rawArtifacts = object["resolvedCallArtifacts"] as? [[String: Any]] else {
            throw CompilerEvidenceError.invalidManifest(
                "compiler evidence bundle requires manifest and resolvedCallArtifacts arrays"
            )
        }
        let componentCount = rawManifests.count + rawArtifacts.count
        guard !rawArtifacts.isEmpty,
              (2...CompilerEvidenceBundle.maximumComponentCount).contains(componentCount) else {
            throw CompilerEvidenceError.invalidManifest(
                "compiler evidence bundle requires " +
                    "2...\(CompilerEvidenceBundle.maximumComponentCount) components, " +
                    "including a resolved-call artifact"
            )
        }

        for rawManifest in rawManifests {
            try validateManifestJSONShape(serializedJSONObject(rawManifest))
        }
        for (index, rawArtifact) in rawArtifacts.enumerated() {
            let componentData = try serializedJSONObject(rawArtifact)
            let artifact: CompilerResolvedCallArtifact
            do {
                artifact = try CompilerEvidenceProducer.decodeResolvedCallArtifact(
                    componentData,
                    path: "\(path).resolvedCallArtifacts[\(index)]"
                )
            } catch {
                throw CompilerEvidenceError.invalidManifest(error.localizedDescription)
            }
            guard [2, CompilerResolvedCallArtifact.currentSchemaVersion].contains(artifact.schema) else {
                throw CompilerEvidenceError.invalidManifest(
                    "bundle resolved-call components must use schema 2 or 3"
                )
            }
        }

        let bundle: CompilerEvidenceBundle
        do {
            bundle = try JSONDecoder().decode(CompilerEvidenceBundle.self, from: data)
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
        let manifestHashes = try bundle.manifests.map {
            SHA256Digest.hexDigest(try encodedComponent($0))
        }
        let artifactHashes = try bundle.resolvedCallArtifacts.map {
            SHA256Digest.hexDigest(try encodedComponent($0))
        }
        guard manifestHashes == manifestHashes.sorted(),
              artifactHashes == artifactHashes.sorted(),
              Set(manifestHashes + artifactHashes).count == componentCount else {
            throw CompilerEvidenceError.invalidManifest(
                "compiler evidence bundle components must be unique and sorted by canonical SHA-256"
            )
        }
        return bundle
    }

    static func encodedComponent<T: Encodable>(_ value: T) throws -> Data {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(value)
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
    }

    static func validateManifestJSONShape(_ data: Data) throws {
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
        guard let object = raw as? [String: Any] else {
            throw CompilerEvidenceError.invalidManifest("top-level value must be an object")
        }
        guard let schema = object["schema"] as? Int else {
            throw CompilerEvidenceError.invalidManifest("integer schema is required")
        }
        guard CompilerEvidenceManifest.supportedSchemaVersions.contains(schema) else {
            throw CompilerEvidenceError.unsupportedSchema(schema)
        }
        try rejectUnknownKeys(object, allowed: manifestKeys, path: "manifest")
        if let invocations = object["invocations"] as? [[String: Any]] {
            for (index, invocation) in invocations.enumerated() {
                try rejectUnknownKeys(
                    invocation,
                    allowed: schema == 2 ? schema2InvocationKeys : schema3InvocationKeys,
                    path: "invocations[\(index)]"
                )
                if let sources = invocation["sources"] as? [[String: Any]] {
                    for (sourceIndex, source) in sources.enumerated() {
                        try rejectUnknownKeys(
                            source,
                            allowed: sourceKeys,
                            path: "invocations[\(index)].sources[\(sourceIndex)]"
                        )
                    }
                }
            }
        }
        if let coverage = object["coverage"] as? [[String: Any]] {
            for (index, entry) in coverage.enumerated() {
                try rejectUnknownKeys(entry, allowed: coverageKeys, path: "coverage[\(index)]")
            }
        }
        if let findings = object["findings"] as? [[String: Any]] {
            for (index, finding) in findings.enumerated() {
                try rejectUnknownKeys(finding, allowed: findingKeys, path: "findings[\(index)]")
            }
        }
    }

    private static func serializedJSONObject(_ object: [String: Any]) throws -> Data {
        do {
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
    }

    private static func rejectUnknownKeys(
        _ object: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw CompilerEvidenceError.invalidManifest("unknown key '\(path).\(key)'")
        }
    }
}

enum CompilerEvidencePathValidator {
    static func relativePath(for file: URL, projectRoot: URL) -> String {
        let root = projectRoot.standardizedFileURL.path
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(root + "/") else { return path }
        return String(path.dropFirst(root.count + 1))
    }

    static func validateRelativePath(_ path: String) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw CompilerEvidenceError.invalidManifest(
                "source paths must be normalized paths relative to the project root: '\(path)'"
            )
        }
    }

    static func containedURL(for path: String, projectRoot: URL) throws -> URL {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = projectRoot.appendingPathComponent(path)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard candidate.path.hasPrefix(root.path + "/") else {
            throw CompilerEvidenceError.invalidManifest(
                "source path escapes the project root through a symbolic link: '\(path)'"
            )
        }
        return candidate
    }

    static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
