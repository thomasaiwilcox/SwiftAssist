import Foundation

/// How precisely SwiftAssist can identify an ownership-memory entity.
public enum OwnershipIdentityKind: String, Codable, CaseIterable, Sendable {
    /// Exact for one syntax node in one SHA-256-bound source snapshot.
    case syntaxStructural = "syntax-structural"
    /// Compiler/SourceKit declaration identity within declared semantic coverage.
    case semanticDeclaration = "semantic-declaration"
    /// A normalized function or operation site from one compiler invocation.
    case compilerSite = "compiler-site"
    /// An observation made by one exact runtime scenario.
    case runtimeObservation = "runtime-observation"
}

/// Typed, portable identity. Runtime observations and compiler sites are never
/// conflated with source declarations merely because their display names match.
public struct OwnershipIdentity: Codable, Hashable, Sendable {
    public let kind: OwnershipIdentityKind
    public let value: String
    public let module: String?
    public let path: String?
    public let sourceSHA256: String?
    public let declarationUSR: String?

    public init(
        kind: OwnershipIdentityKind,
        value: String,
        module: String? = nil,
        path: String? = nil,
        sourceSHA256: String? = nil,
        declarationUSR: String? = nil
    ) {
        self.kind = kind
        self.value = value
        self.module = module
        self.path = path
        self.sourceSHA256 = sourceSHA256
        self.declarationUSR = declarationUSR
    }
}

public enum OwnershipNodeKind: String, Codable, CaseIterable, Sendable {
    case declaration
    case nominalType = "nominal-type"
    case storedProperty = "stored-property"
    case localBinding = "local-binding"
    case closureContext = "closure-context"
    case allocationSite = "allocation-site"
    case task
    case taskGroup = "task-group"
    case actor
    case subscription
    case observation
    case cache
    case collectionBuffer = "collection-buffer"
    case unsafeAllocation = "unsafe-allocation"
    case pointer
    case rawBuffer = "raw-buffer"
    case lifetimeView = "lifetime-view"
    case uniqueResource = "unique-resource"
    case terminalOperation = "terminal-operation"
    case lifecycleRoot = "lifecycle-root"
    case compilerFunction = "compiler-function"
    case compilerSite = "compiler-site"
    case runtimeObject = "runtime-object"
}

public enum OwnershipEdgeKind: String, Codable, CaseIterable, Sendable {
    case strongReference = "strong-reference"
    case weakReference = "weak-reference"
    case unownedReference = "unowned-reference"
    case unownedUnsafeReference = "unowned-unsafe-reference"
    case stores
    case containedBy = "contained-by"
    case capturesStrongly = "captures-strongly"
    case capturesWeakly = "captures-weakly"
    case capturesUnowned = "captures-unowned"
    case borrows
    case mutablyBorrows = "mutably-borrows"
    case consumes
    case returnsOwned = "returns-owned"
    case returnsBorrowed = "returns-borrowed"
    case aliases
    case mutatesAfterAlias = "mutates-after-alias"
    case vendsLifetimeView = "vends-lifetime-view"
    case backedByStorage = "backed-by-storage"
    case taskOwnedBy = "task-owned-by"
    case taskCreatedBy = "task-created-by"
    case taskCancelledBy = "task-cancelled-by"
    case taskClearedBy = "task-cleared-by"
    case subscriptionStoredBy = "subscription-stored-by"
    case subscriptionCancelledBy = "subscription-cancelled-by"
    case observerRegisteredBy = "observer-registered-by"
    case observerRemovedBy = "observer-removed-by"
    case resourceCreatedBy = "resource-created-by"
    case resourceTerminatedBy = "resource-terminated-by"
    case cacheRetains = "cache-retains"
    case cacheEvictsBy = "cache-evicts-by"
    case unsafeScopeContainedBy = "unsafe-scope-contained-by"
    case transfersToTask = "transfers-to-task"
    case transfersToActor = "transfers-to-actor"
    case placesInGlobalStorage = "places-in-global-storage"
    case crossesObjectiveC = "crosses-objective-c"
    case crossesUnsafeBoundary = "crosses-unsafe-boundary"

    /// Edges that may participate in a static retention path. This says
    /// nothing about a runtime root or whether the path survives execution.
    public var isRetaining: Bool {
        switch self {
        case .strongReference, .stores, .capturesStrongly,
             .subscriptionStoredBy, .cacheRetains:
            true
        default:
            false
        }
    }
}

public enum OwnershipEvidenceCompleteness: String, Codable, CaseIterable, Sendable {
    case exact
    case partial
    case conservative
    case unavailable
}

public struct OwnershipNode: Codable, Hashable, Sendable {
    public let id: String
    public let kind: OwnershipNodeKind
    public let name: String
    public let qualifiedName: String
    public let typeName: String?
    public let identity: OwnershipIdentity
    public let location: Location
    public let provenance: FindingProvenance
    public let sourceRole: SourceRole
    public let targetName: String?

    public init(
        id: String,
        kind: OwnershipNodeKind,
        name: String,
        qualifiedName: String,
        typeName: String? = nil,
        identity: OwnershipIdentity,
        location: Location,
        provenance: FindingProvenance,
        sourceRole: SourceRole,
        targetName: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.qualifiedName = qualifiedName
        self.typeName = typeName
        self.identity = identity
        self.location = location
        self.provenance = provenance
        self.sourceRole = sourceRole
        self.targetName = targetName
    }
}

public struct OwnershipEdge: Codable, Hashable, Sendable {
    public let id: String
    public let source: String
    public let destination: String
    public let kind: OwnershipEdgeKind
    public let location: Location
    public let provenance: FindingProvenance
    public let identityCompleteness: OwnershipEvidenceCompleteness
    public let lifecycleCompleteness: OwnershipEvidenceCompleteness
    public let supportingArtifactSHA256: [String]
    public let detail: String?

    public init(
        id: String,
        source: String,
        destination: String,
        kind: OwnershipEdgeKind,
        location: Location,
        provenance: FindingProvenance,
        identityCompleteness: OwnershipEvidenceCompleteness,
        lifecycleCompleteness: OwnershipEvidenceCompleteness = .unavailable,
        supportingArtifactSHA256: [String] = [],
        detail: String? = nil
    ) {
        self.id = id
        self.source = source
        self.destination = destination
        self.kind = kind
        self.location = location
        self.provenance = provenance
        self.identityCompleteness = identityCompleteness
        self.lifecycleCompleteness = lifecycleCompleteness
        self.supportingArtifactSHA256 = supportingArtifactSHA256.sorted()
        self.detail = detail
    }
}

public struct LifecycleRoot: Codable, Hashable, Sendable {
    public let id: String
    public let kind: String
    public let symbol: String
    public let source: String

    public init(id: String, kind: String, symbol: String, source: String) {
        self.id = id
        self.kind = kind
        self.symbol = symbol
        self.source = source
    }
}

public struct EvidenceLimitation: Codable, Hashable, Sendable {
    public let id: String
    public let capability: AnalysisCapability
    public let detail: String

    public init(id: String, capability: AnalysisCapability, detail: String) {
        self.id = id
        self.capability = capability
        self.detail = detail
    }
}

public struct OwnershipRetentionPath: Codable, Hashable, Sendable {
    public let nodes: [OwnershipNode]
    public let edges: [OwnershipEdge]
    public let closesCycle: Bool
    public let beginsAtDeclaredRoot: Bool
    public let lifecycleCompleteness: OwnershipEvidenceCompleteness

    public init(
        nodes: [OwnershipNode],
        edges: [OwnershipEdge],
        closesCycle: Bool,
        beginsAtDeclaredRoot: Bool,
        lifecycleCompleteness: OwnershipEvidenceCompleteness
    ) {
        self.nodes = nodes
        self.edges = edges
        self.closesCycle = closesCycle
        self.beginsAtDeclaredRoot = beginsAtDeclaredRoot
        self.lifecycleCompleteness = lifecycleCompleteness
    }
}

/// Additional, already validated evidence that can enrich a build-free
/// workspace. Supplying an overlay never grants source mutation authority.
public struct WorkspaceEvidenceOverlay: Codable, Sendable {
    /// Structural node identity -> declaration USR.
    public let semanticDeclarationUSRs: [String: String]
    public let semanticRelations: [WorkspaceSemanticRelation]
    public let capabilityStatuses: [WorkspaceCapabilityStatus]
    public let supportingArtifactSHA256: [String]

    public init(
        semanticDeclarationUSRs: [String: String] = [:],
        semanticRelations: [WorkspaceSemanticRelation] = [],
        capabilityStatuses: [WorkspaceCapabilityStatus] = [],
        supportingArtifactSHA256: [String] = []
    ) {
        self.semanticDeclarationUSRs = semanticDeclarationUSRs
        self.semanticRelations = semanticRelations.sorted {
            ($0.kind.rawValue, $0.source.value, $0.destination.value, $0.id) <
                ($1.kind.rawValue, $1.source.value, $1.destination.value, $1.id)
        }
        self.capabilityStatuses = capabilityStatuses.sorted {
            $0.capability.rawValue < $1.capability.rawValue
        }
        self.supportingArtifactSHA256 = supportingArtifactSHA256.sorted()
    }

    public static let empty = WorkspaceEvidenceOverlay()

    public func merging(_ other: WorkspaceEvidenceOverlay) -> WorkspaceEvidenceOverlay {
        var statuses = Dictionary(uniqueKeysWithValues: capabilityStatuses.map {
            ($0.capability, $0)
        })
        for status in other.capabilityStatuses {
            statuses[status.capability] = status
        }
        return WorkspaceEvidenceOverlay(
            semanticDeclarationUSRs: semanticDeclarationUSRs.merging(
                other.semanticDeclarationUSRs,
                uniquingKeysWith: { _, new in new }
            ),
            semanticRelations: Array(
                Dictionary(
                    (semanticRelations + other.semanticRelations).map { ($0.id, $0) },
                    uniquingKeysWith: { _, new in new }
                ).values
            ),
            capabilityStatuses: Array(statuses.values),
            supportingArtifactSHA256: Array(
                Set(supportingArtifactSHA256 + other.supportingArtifactSHA256)
            )
        )
    }
}

/// Immutable, indexed ownership and lifetime projection of one exact
/// `WorkspaceSnapshot`.
public struct OwnershipMemorySnapshot: Codable, Sendable {
    public let sourceSnapshotSHA256: String
    public let topologySHA256: String
    public let nodes: [OwnershipNode]
    public let edges: [OwnershipEdge]
    public let lifecycleRoots: [LifecycleRoot]
    public let semanticRelations: [WorkspaceSemanticRelation]
    public let contractRegistry: OwnershipContractRegistry
    public let signatures: [OwnershipSignature]
    public let contractEvaluations: [OwnershipContractEvaluation]
    public let capabilities: [WorkspaceCapabilityStatus]
    public let limitations: [EvidenceLimitation]

    private let nodeIndex: [String: Int]
    private let edgesBySource: [String: [Int]]
    private let edgesByDestination: [String: [Int]]
    private let edgesByKind: [String: [Int]]

    public init(
        sourceSnapshotSHA256: String,
        topologySHA256: String,
        nodes: [OwnershipNode],
        edges: [OwnershipEdge],
        lifecycleRoots: [LifecycleRoot],
        semanticRelations: [WorkspaceSemanticRelation] = [],
        contractRegistry: OwnershipContractRegistry = .empty,
        signatures: [OwnershipSignature] = [],
        contractEvaluations: [OwnershipContractEvaluation] = [],
        capabilities: [WorkspaceCapabilityStatus],
        limitations: [EvidenceLimitation]
    ) {
        self.sourceSnapshotSHA256 = sourceSnapshotSHA256
        self.topologySHA256 = topologySHA256
        self.nodes = nodes.sorted(by: Self.nodePrecedes)
        self.edges = edges.sorted(by: Self.edgePrecedes)
        self.lifecycleRoots = lifecycleRoots.sorted {
            ($0.symbol, $0.kind, $0.id) < ($1.symbol, $1.kind, $1.id)
        }
        self.semanticRelations = semanticRelations.sorted {
            ($0.kind.rawValue, $0.source.value, $0.destination.value, $0.id) <
                ($1.kind.rawValue, $1.source.value, $1.destination.value, $1.id)
        }
        self.contractRegistry = contractRegistry
        self.signatures = signatures.sorted {
            ($0.callableQualifiedName, $0.declarationSignature ?? "", $0.id) <
                ($1.callableQualifiedName, $1.declarationSignature ?? "", $1.id)
        }
        self.contractEvaluations = contractEvaluations.sorted {
            ($0.contractID, $0.requirement.rawValue, $0.requirementDetail) <
                ($1.contractID, $1.requirement.rawValue, $1.requirementDetail)
        }
        self.capabilities = capabilities.sorted {
            $0.capability.rawValue < $1.capability.rawValue
        }
        self.limitations = limitations.sorted {
            ($0.capability.rawValue, $0.id, $0.detail) <
                ($1.capability.rawValue, $1.id, $1.detail)
        }
        self.nodeIndex = Dictionary(uniqueKeysWithValues: self.nodes.enumerated().map {
            ($0.element.id, $0.offset)
        })
        self.edgesBySource = Self.edgeIndex(self.edges, key: \OwnershipEdge.source)
        self.edgesByDestination = Self.edgeIndex(self.edges, key: \OwnershipEdge.destination)
        self.edgesByKind = Self.edgeIndex(self.edges) { $0.kind.rawValue }
    }

    public func node(id: String) -> OwnershipNode? {
        nodeIndex[id].map { nodes[$0] }
    }

    public func nodes(matching subject: String) -> [OwnershipNode] {
        let exact = nodes.filter { $0.qualifiedName == subject || $0.identity.value == subject }
        if !exact.isEmpty { return exact }
        return nodes.filter { $0.name == subject || $0.qualifiedName.hasSuffix("." + subject) }
    }

    public func outgoingEdges(from nodeID: String) -> [OwnershipEdge] {
        edgesBySource[nodeID, default: []].map { edges[$0] }
    }

    public func incomingEdges(to nodeID: String) -> [OwnershipEdge] {
        edgesByDestination[nodeID, default: []].map { edges[$0] }
    }

    public func edges(ofKind kind: OwnershipEdgeKind) -> [OwnershipEdge] {
        edgesByKind[kind.rawValue, default: []].map { edges[$0] }
    }

    public func signatures(matching subject: String) -> [OwnershipSignature] {
        let exact = signatures.filter {
            $0.callableQualifiedName == subject || $0.callableIdentity.value == subject
        }
        if !exact.isEmpty { return exact }
        return signatures.filter {
            $0.callableQualifiedName.hasSuffix("." + subject)
        }
    }

    /// Bounded retaining paths beginning at `nodeID`. A path that returns to
    /// its first node is an exact cycle in the covered static graph, not proof
    /// that a runtime root keeps it alive.
    public func retentionPaths(
        from nodeID: String,
        maximumDepth: Int = 12,
        maximumPaths: Int = 64
    ) -> [OwnershipRetentionPath] {
        guard maximumDepth > 0, maximumPaths > 0, let start = node(id: nodeID) else {
            return []
        }
        let declaredRootSymbols = Set(lifecycleRoots.map(\.symbol))
        var results: [OwnershipRetentionPath] = []

        func walk(
            current: OwnershipNode,
            pathNodes: [OwnershipNode],
            pathEdges: [OwnershipEdge],
            visited: Set<String>
        ) {
            guard results.count < maximumPaths, pathEdges.count < maximumDepth else { return }
            let retaining = outgoingEdges(from: current.id).filter(\.kind.isRetaining)
            for edge in retaining {
                guard results.count < maximumPaths, let next = node(id: edge.destination) else { continue }
                let nextNodes = pathNodes + [next]
                let nextEdges = pathEdges + [edge]
                if next.id == start.id {
                    results.append(OwnershipRetentionPath(
                        nodes: nextNodes,
                        edges: nextEdges,
                        closesCycle: true,
                        beginsAtDeclaredRoot: declaredRootSymbols.contains(start.qualifiedName) ||
                            declaredRootSymbols.contains(start.name),
                        lifecycleCompleteness: nextEdges.allSatisfy {
                            $0.lifecycleCompleteness == .exact
                        } ? .exact : .partial
                    ))
                } else if !visited.contains(next.id) {
                    walk(
                        current: next,
                        pathNodes: nextNodes,
                        pathEdges: nextEdges,
                        visited: visited.union([next.id])
                    )
                }
            }
        }

        walk(current: start, pathNodes: [start], pathEdges: [], visited: [start.id])
        return results.sorted { lhs, rhs in
            let left = lhs.edges.map(\.id).joined(separator: "|")
            let right = rhs.edges.map(\.id).joined(separator: "|")
            return left < right
        }
    }

    private enum CodingKeys: String, CodingKey {
        case sourceSnapshotSHA256, topologySHA256, nodes, edges
        case lifecycleRoots, semanticRelations, contractRegistry, signatures, contractEvaluations
        case capabilities, limitations
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            sourceSnapshotSHA256: try container.decode(String.self, forKey: .sourceSnapshotSHA256),
            topologySHA256: try container.decode(String.self, forKey: .topologySHA256),
            nodes: try container.decode([OwnershipNode].self, forKey: .nodes),
            edges: try container.decode([OwnershipEdge].self, forKey: .edges),
            lifecycleRoots: try container.decode([LifecycleRoot].self, forKey: .lifecycleRoots),
            semanticRelations: try container.decodeIfPresent(
                [WorkspaceSemanticRelation].self,
                forKey: .semanticRelations
            ) ?? [],
            contractRegistry: try container.decodeIfPresent(
                OwnershipContractRegistry.self,
                forKey: .contractRegistry
            ) ?? .empty,
            signatures: try container.decodeIfPresent(
                [OwnershipSignature].self,
                forKey: .signatures
            ) ?? [],
            contractEvaluations: try container.decodeIfPresent(
                [OwnershipContractEvaluation].self,
                forKey: .contractEvaluations
            ) ?? [],
            capabilities: try container.decode([WorkspaceCapabilityStatus].self, forKey: .capabilities),
            limitations: try container.decode([EvidenceLimitation].self, forKey: .limitations)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sourceSnapshotSHA256, forKey: .sourceSnapshotSHA256)
        try container.encode(topologySHA256, forKey: .topologySHA256)
        try container.encode(nodes, forKey: .nodes)
        try container.encode(edges, forKey: .edges)
        try container.encode(lifecycleRoots, forKey: .lifecycleRoots)
        try container.encode(semanticRelations, forKey: .semanticRelations)
        try container.encode(contractRegistry, forKey: .contractRegistry)
        try container.encode(signatures, forKey: .signatures)
        try container.encode(contractEvaluations, forKey: .contractEvaluations)
        try container.encode(capabilities, forKey: .capabilities)
        try container.encode(limitations, forKey: .limitations)
    }

    private static func edgeIndex(
        _ edges: [OwnershipEdge],
        key: (OwnershipEdge) -> String
    ) -> [String: [Int]] {
        edges.enumerated().reduce(into: [:]) { result, entry in
            result[key(entry.element), default: []].append(entry.offset)
        }
    }

    private static func nodePrecedes(_ lhs: OwnershipNode, _ rhs: OwnershipNode) -> Bool {
        (lhs.identity.path ?? "", lhs.location.line, lhs.location.column, lhs.kind.rawValue, lhs.id) <
            (rhs.identity.path ?? "", rhs.location.line, rhs.location.column, rhs.kind.rawValue, rhs.id)
    }

    private static func edgePrecedes(_ lhs: OwnershipEdge, _ rhs: OwnershipEdge) -> Bool {
        (lhs.location.file.path, lhs.location.line, lhs.location.column, lhs.kind.rawValue, lhs.id) <
            (rhs.location.file.path, rhs.location.line, rhs.location.column, rhs.kind.rawValue, rhs.id)
    }
}
