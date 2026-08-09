import Foundation

/// A shared semantic relation supplied by an already validated compiler or
/// index adapter. This is intentionally workspace-wide rather than owned by
/// the ownership subsystem.
public enum WorkspaceSemanticRelationKind: String, Codable, CaseIterable, Sendable {
    case calls
    case protocolRequirement = "protocol-requirement"
    case conformsTo = "conforms-to"
    case aliasesStrongly = "aliases-strongly"
    case stores
    case capturesStrongly = "captures-strongly"
    case transfersToTask = "transfers-to-task"
    case transfersToActor = "transfers-to-actor"
}

public enum WorkspaceSemanticIdentityKind: String, Codable, CaseIterable, Sendable {
    case structuralNodeID = "structural-node-id"
    case declarationUSR = "declaration-usr"
}

public struct WorkspaceSemanticIdentity: Codable, Hashable, Sendable {
    public let kind: WorkspaceSemanticIdentityKind
    public let value: String

    public init(kind: WorkspaceSemanticIdentityKind, value: String) {
        self.kind = kind
        self.value = value
    }
}

public struct WorkspaceSemanticRelation: Codable, Hashable, Sendable {
    public let id: String
    public let kind: WorkspaceSemanticRelationKind
    public let source: WorkspaceSemanticIdentity
    public let destination: WorkspaceSemanticIdentity
    public let location: Location?
    public let coverage: OwnershipEvidenceCompleteness
    public let supportingArtifactSHA256: String

    public init(
        id: String,
        kind: WorkspaceSemanticRelationKind,
        source: WorkspaceSemanticIdentity,
        destination: WorkspaceSemanticIdentity,
        location: Location? = nil,
        coverage: OwnershipEvidenceCompleteness,
        supportingArtifactSHA256: String
    ) {
        self.id = id
        self.kind = kind
        self.source = source
        self.destination = destination
        self.location = location
        self.coverage = coverage
        self.supportingArtifactSHA256 = supportingArtifactSHA256
    }
}
