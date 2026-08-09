import Foundation

public struct WorkspaceEvidenceOverlayDocument: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public static let formatIdentifier = "swiftassist-workspace-evidence-overlay"

    public let schema: Int
    public let format: String
    public let producer: String
    public let sourceSnapshotSHA256: String
    public let semanticDeclarationUSRs: [String: String]
    public let semanticRelations: [WorkspaceSemanticRelation]
    public let capabilityStatuses: [WorkspaceCapabilityStatus]
    public let supportingArtifactSHA256: [String]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        sourceSnapshotSHA256: String,
        semanticDeclarationUSRs: [String: String] = [:],
        semanticRelations: [WorkspaceSemanticRelation] = [],
        capabilityStatuses: [WorkspaceCapabilityStatus] = [],
        supportingArtifactSHA256: [String] = []
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.sourceSnapshotSHA256 = sourceSnapshotSHA256
        self.semanticDeclarationUSRs = semanticDeclarationUSRs
        self.semanticRelations = semanticRelations
        self.capabilityStatuses = capabilityStatuses
        self.supportingArtifactSHA256 = supportingArtifactSHA256
    }

    public var overlay: WorkspaceEvidenceOverlay {
        WorkspaceEvidenceOverlay(
            semanticDeclarationUSRs: semanticDeclarationUSRs,
            semanticRelations: semanticRelations,
            capabilityStatuses: capabilityStatuses,
            supportingArtifactSHA256: supportingArtifactSHA256
        )
    }
}

public enum WorkspaceEvidenceOverlayError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case invalid(String)
    case sourceMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path): "Workspace evidence could not be read at '\(path)'."
        case .invalid(let detail): "Invalid workspace evidence overlay: \(detail)"
        case .sourceMismatch(let expected, let actual):
            "Workspace evidence source snapshot mismatch: expected \(expected), found \(actual)."
        }
    }
}

public enum WorkspaceEvidenceOverlayStore {
    public static func load(
        from url: URL,
        expectedSourceSnapshotSHA256: String
    ) throws -> WorkspaceEvidenceOverlayDocument {
        let data: Data
        do {
            data = try BoundedFileReader.read(from: url, maximumBytes: 16 * 1_024 * 1_024)
        } catch {
            throw WorkspaceEvidenceOverlayError.unreadable(url.path)
        }
        try rejectUnknownKeys(data)
        let document: WorkspaceEvidenceOverlayDocument
        do {
            document = try JSONDecoder().decode(WorkspaceEvidenceOverlayDocument.self, from: data)
        } catch {
            throw WorkspaceEvidenceOverlayError.invalid(error.localizedDescription)
        }
        guard document.schema == WorkspaceEvidenceOverlayDocument.currentSchemaVersion,
              document.format == WorkspaceEvidenceOverlayDocument.formatIdentifier else {
            throw WorkspaceEvidenceOverlayError.invalid(
                "expected \(WorkspaceEvidenceOverlayDocument.formatIdentifier) schema 1"
            )
        }
        guard document.sourceSnapshotSHA256 == expectedSourceSnapshotSHA256 else {
            throw WorkspaceEvidenceOverlayError.sourceMismatch(
                expected: expectedSourceSnapshotSHA256,
                actual: document.sourceSnapshotSHA256
            )
        }
        guard !document.producer.isEmpty,
              Set(document.semanticRelations.map(\.id)).count == document.semanticRelations.count,
              document.semanticRelations.allSatisfy({
                  !$0.id.isEmpty && !$0.source.value.isEmpty && !$0.destination.value.isEmpty &&
                      isSHA256($0.supportingArtifactSHA256)
              }),
              document.supportingArtifactSHA256.allSatisfy(isSHA256) else {
            throw WorkspaceEvidenceOverlayError.invalid(
                "producer, unique relation IDs, identities, and SHA-256 artifact bindings are required"
            )
        }
        let declaredArtifacts = Set(document.supportingArtifactSHA256)
        guard document.semanticRelations.allSatisfy({
            declaredArtifacts.contains($0.supportingArtifactSHA256)
        }) else {
            throw WorkspaceEvidenceOverlayError.invalid(
                "every semantic relation artifact must be declared in supportingArtifactSHA256"
            )
        }
        return document
    }

    private static func rejectUnknownKeys(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WorkspaceEvidenceOverlayError.invalid("document root must be an object")
        }
        try reject(root, allowed: [
            "schema", "format", "producer", "sourceSnapshotSHA256",
            "semanticDeclarationUSRs", "semanticRelations", "capabilityStatuses",
            "supportingArtifactSHA256",
        ], path: "document")
        for (index, relation) in (root["semanticRelations"] as? [[String: Any]] ?? []).enumerated() {
            try reject(relation, allowed: [
                "id", "kind", "source", "destination", "location", "coverage",
                "supportingArtifactSHA256",
            ], path: "semanticRelations[\(index)]")
            for key in ["source", "destination"] {
                if let identity = relation[key] as? [String: Any] {
                    try reject(identity, allowed: ["kind", "value"], path: "semanticRelations[\(index)].\(key)")
                }
            }
            if let location = relation["location"] as? [String: Any] {
                try reject(location, allowed: ["file", "line", "column"], path: "semanticRelations[\(index)].location")
            }
        }
        for (index, status) in (root["capabilityStatuses"] as? [[String: Any]] ?? []).enumerated() {
            try reject(status, allowed: [
                "capability", "availability", "provenance", "authoritative", "detail",
            ], path: "capabilityStatuses[\(index)]")
        }
    }

    private static func reject(
        _ object: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let unknown = Set(object.keys).subtracting(allowed).sorted().first {
            throw WorkspaceEvidenceOverlayError.invalid("unknown key '\(path).\(unknown)'")
        }
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
    }
}
