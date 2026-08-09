import Foundation

public enum OwnershipMemoryInspectionKind: String, Codable, Sendable {
    case ownership
    case retention
}

public struct OwnershipMemoryPolicyReference: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let normalizedSHA256: String?
    public let schemaVersion: Int?

    public init(
        path: String,
        sha256: String,
        normalizedSHA256: String? = nil,
        schemaVersion: Int? = nil
    ) {
        self.path = path
        self.sha256 = sha256
        self.normalizedSHA256 = normalizedSHA256
        self.schemaVersion = schemaVersion
    }
}

public struct OwnershipMemoryInspectionAuthority: Codable, Hashable, Sendable {
    public let sourceRelationships: OwnershipEvidenceCompleteness
    public let declarationIdentity: OwnershipEvidenceCompleteness
    public let lifecycleRootCoverage: OwnershipEvidenceCompleteness
    public let compilerCoverage: OwnershipEvidenceCompleteness
    public let runtimeScenarioCoverage: OwnershipEvidenceCompleteness
    public let gateable: Bool
    public let statement: String

    public init(
        sourceRelationships: OwnershipEvidenceCompleteness,
        declarationIdentity: OwnershipEvidenceCompleteness,
        lifecycleRootCoverage: OwnershipEvidenceCompleteness,
        compilerCoverage: OwnershipEvidenceCompleteness,
        runtimeScenarioCoverage: OwnershipEvidenceCompleteness,
        gateable: Bool,
        statement: String
    ) {
        self.sourceRelationships = sourceRelationships
        self.declarationIdentity = declarationIdentity
        self.lifecycleRootCoverage = lifecycleRootCoverage
        self.compilerCoverage = compilerCoverage
        self.runtimeScenarioCoverage = runtimeScenarioCoverage
        self.gateable = gateable
        self.statement = statement
    }
}

/// Compact read-only ownership intelligence for one exact workspace snapshot.
/// A static cycle is never promoted to a runtime leak by this packet.
public struct OwnershipMemoryInspectionPacket: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let inspection: OwnershipMemoryInspectionKind
    public let subject: String
    public let sourceSnapshotSHA256: String
    public let topologySHA256: String
    public let matchedNode: OwnershipNode
    public let relatedNodes: [OwnershipNode]
    public let edges: [OwnershipEdge]
    public let retentionPaths: [OwnershipRetentionPath]
    public let lifecycleRoots: [LifecycleRoot]
    public let policy: OwnershipMemoryPolicyReference?
    public let applicableContracts: [NormalizedOwnershipContract]
    public let applicableZones: [OwnershipZone]
    public let contractEvaluations: [OwnershipContractEvaluation]
    public let signature: OwnershipSignature?
    public let impact: OwnershipImpactReport?
    public let capabilities: [WorkspaceCapabilityStatus]
    public let authority: OwnershipMemoryInspectionAuthority
    public let limitations: [EvidenceLimitation]

    public init(
        inspection: OwnershipMemoryInspectionKind,
        subject: String,
        snapshot: OwnershipMemorySnapshot,
        matchedNode: OwnershipNode,
        relatedNodes: [OwnershipNode],
        edges: [OwnershipEdge],
        retentionPaths: [OwnershipRetentionPath],
        policy: OwnershipMemoryPolicyReference?,
        signature: OwnershipSignature? = nil,
        impact: OwnershipImpactReport? = nil
    ) {
        schemaVersion = 2
        format = "swiftassist-ownership-memory-inspection"
        self.inspection = inspection
        self.subject = subject
        sourceSnapshotSHA256 = snapshot.sourceSnapshotSHA256
        topologySHA256 = snapshot.topologySHA256
        self.matchedNode = matchedNode
        self.relatedNodes = relatedNodes
        self.edges = edges
        self.retentionPaths = retentionPaths
        lifecycleRoots = snapshot.lifecycleRoots
        self.policy = policy
        let resolvedContractIDs = Set(snapshot.contractEvaluations.compactMap { evaluation in
            evaluation.resolution.resolvedNodeIDs.contains(matchedNode.id)
                ? evaluation.contractID : nil
        })
        applicableContracts = snapshot.contractRegistry.contracts.filter { contract in
            let matched = matchedNode.qualifiedName
            return resolvedContractIDs.contains(contract.id) ||
                contract.subject.qualifiedSymbol == matched ||
                contract.subject.symbol == matched ||
                matched.hasSuffix("." + contract.subject.symbol) ||
                contract.subject.qualifiedSymbol.hasSuffix("." + matched)
        }
        applicableZones = matchedNode.identity.path.map {
            snapshot.contractRegistry.zones(containingRepositoryRelativePath: $0)
        } ?? []
        let contractIDs = Set(applicableContracts.map(\.id))
        contractEvaluations = snapshot.contractEvaluations.filter {
            contractIDs.contains($0.contractID)
        }
        self.signature = signature
        self.impact = impact
        capabilities = snapshot.capabilities
        authority = Self.authority(for: matchedNode, snapshot: snapshot)
        limitations = snapshot.limitations
    }

    private static func authority(
        for node: OwnershipNode,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipMemoryInspectionAuthority {
        let compiler = snapshot.capabilities.first { $0.capability == .compilerOwnership }
        let runtime = snapshot.capabilities.first { $0.capability == .runtimeMemory }
        return OwnershipMemoryInspectionAuthority(
            sourceRelationships: .exact,
            declarationIdentity: node.identity.kind == .semanticDeclaration ? .exact : .conservative,
            lifecycleRootCoverage: snapshot.lifecycleRoots.isEmpty ? .unavailable : .partial,
            compilerCoverage: completeness(of: compiler),
            runtimeScenarioCoverage: completeness(of: runtime),
            gateable: false,
            statement: "Static ownership edges are source-bound leads. A closed retaining path is not proof of a runtime root, retained object, leak, or use-after-free."
        )
    }

    private static func completeness(
        of status: WorkspaceCapabilityStatus?
    ) -> OwnershipEvidenceCompleteness {
        switch status?.availability {
        case .available: .exact
        case .degraded: .partial
        case .unavailable, nil: .unavailable
        }
    }
}

public struct OwnershipMemoryInspector: Sendable {
    public init() {}

    public func inspect(
        subject: String,
        kind: OwnershipMemoryInspectionKind,
        in snapshot: OwnershipMemorySnapshot,
        maximumItems: Int = 20,
        maximumDepth: Int = 12,
        policy: OwnershipMemoryPolicyReference? = nil,
        includeSignature: Bool = false,
        impact: OwnershipImpactReport? = nil
    ) throws -> OwnershipMemoryInspectionPacket {
        guard maximumItems > 0 else {
            throw WorkspaceError.invalidMaximumItems(maximumItems)
        }
        guard maximumDepth > 0 else {
            throw WorkspaceError.invalidMaximumDepth(maximumDepth)
        }
        let matched = try resolve(subject: subject, in: snapshot)
        let incident = (
            snapshot.outgoingEdges(from: matched.id) +
                snapshot.incomingEdges(to: matched.id)
        ).uniqued(by: \OwnershipEdge.id)
            .sorted(by: edgePrecedes)
        let paths = kind == .retention
            ? Array(snapshot.retentionPaths(
                from: matched.id,
                maximumDepth: maximumDepth,
                maximumPaths: maximumItems
            ).prefix(maximumItems))
            : []
        let reportEdges: [OwnershipEdge]
        if kind == .retention {
            let product = maximumItems.multipliedReportingOverflow(by: maximumDepth)
            let maximumEdges = product.overflow ? Int.max : product.partialValue
            reportEdges = Array(
                paths.flatMap(\.edges)
                    .uniqued(by: \OwnershipEdge.id)
                    .prefix(maximumEdges)
            )
        } else {
            reportEdges = Array(incident.prefix(maximumItems))
        }
        let related = reportEdges.compactMap { edge -> OwnershipNode? in
            let other = edge.source == matched.id ? edge.destination : edge.source
            return snapshot.node(id: other)
        }.uniqued(by: \OwnershipNode.id)
            .sorted(by: nodePrecedes)

        let signature: OwnershipSignature?
        if includeSignature {
            if matched.kind == .declaration {
                signature = snapshot.signatures(matching: matched.qualifiedName).first ??
                    OwnershipSignatureDeriver().derive(callable: matched, in: snapshot)
            } else if let callableEdge = snapshot.outgoingEdges(from: matched.id).first(where: {
                $0.kind == .containedBy && snapshot.node(id: $0.destination)?.kind == .declaration
            }), let callable = snapshot.node(id: callableEdge.destination) {
                signature = snapshot.signatures(matching: callable.qualifiedName).first ??
                    OwnershipSignatureDeriver().derive(callable: callable, in: snapshot)
            } else {
                signature = nil
            }
        } else {
            signature = nil
        }
        return OwnershipMemoryInspectionPacket(
            inspection: kind,
            subject: subject,
            snapshot: snapshot,
            matchedNode: matched,
            relatedNodes: Array(related.prefix(maximumItems)),
            edges: reportEdges,
            retentionPaths: paths,
            policy: policy,
            signature: signature,
            impact: impact
        )
    }

    private func resolve(
        subject: String,
        in snapshot: OwnershipMemorySnapshot
    ) throws -> OwnershipNode {
        let candidates = snapshot.nodes(matching: subject)
        guard !candidates.isEmpty else { throw WorkspaceError.symbolNotFound(subject) }
        if candidates.count == 1 { return candidates[0] }

        let nominal = candidates.filter { $0.kind == .nominalType || $0.kind == .actor }
        if nominal.count == 1 { return nominal[0] }
        throw WorkspaceError.ambiguousSymbol(
            subject,
            candidates: candidates.map {
                [
                    $0.identity.module,
                    $0.qualifiedName,
                    $0.identity.path,
                    "\($0.location.line)",
                ].compactMap { $0 }.joined(separator: ":")
            }
        )
    }

    private func nodePrecedes(_ lhs: OwnershipNode, _ rhs: OwnershipNode) -> Bool {
        (lhs.identity.path ?? "", lhs.location.line, lhs.location.column, lhs.id) <
            (rhs.identity.path ?? "", rhs.location.line, rhs.location.column, rhs.id)
    }

    private func edgePrecedes(_ lhs: OwnershipEdge, _ rhs: OwnershipEdge) -> Bool {
        (lhs.location.file.path, lhs.location.line, lhs.location.column, lhs.kind.rawValue, lhs.id) <
            (rhs.location.file.path, rhs.location.line, rhs.location.column, rhs.kind.rawValue, rhs.id)
    }
}

private extension Sequence {
    func uniqued<Key: Hashable>(by keyPath: KeyPath<Element, Key>) -> [Element] {
        var seen: Set<Key> = []
        return filter { seen.insert($0[keyPath: keyPath]).inserted }
    }
}
