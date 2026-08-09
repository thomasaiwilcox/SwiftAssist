import Foundation

/// Builds ownership intelligence from the exact files already parsed by the
/// shared workspace. It performs no discovery, compilation, or profiling.
public struct OwnershipMemorySnapshotBuilder: Sendable {
    public init() {}

    public func build(
        from workspace: WorkspaceSnapshot,
        overlay: WorkspaceEvidenceOverlay = .empty,
        lifecycleRoots: [LifecycleRoot] = [],
        contracts: OwnershipContractRegistry = .empty
    ) -> OwnershipMemorySnapshot {
        var nodesByID: [String: OwnershipNode] = [:]
        var edgesByID: [String: OwnershipEdge] = [:]

        for sourceFile in workspace.sourceFiles.sorted(by: { $0.path < $1.path }) {
            let collector = OwnershipMemorySyntaxCollector(
                sourceFile: sourceFile,
                projectRoot: workspace.projectRoot,
                semanticDeclarationUSRs: overlay.semanticDeclarationUSRs
            )
            collector.walk(sourceFile.tree)
            for node in collector.nodes {
                nodesByID[node.id] = node
            }
            for edge in collector.edges {
                edgesByID[edge.id] = edge
            }
        }
        appendSemanticOwnershipEdges(
            overlay.semanticRelations,
            nodes: Array(nodesByID.values),
            into: &edgesByID
        )

        let capabilities = mergedCapabilities(
            workspace.capabilities,
            overlay.capabilityStatuses
        )
        let limitations = capabilities.compactMap { status -> EvidenceLimitation? in
            guard status.availability != .available else { return nil }
            return EvidenceLimitation(
                id: "ownership-memory-\(status.capability.rawValue)-\(status.availability.rawValue)",
                capability: status.capability,
                detail: status.detail
            )
        }

        let provisional = OwnershipMemorySnapshot(
            sourceSnapshotSHA256: workspace.sourceSnapshotSHA256,
            topologySHA256: workspace.topologySHA256,
            nodes: Array(nodesByID.values),
            edges: Array(edgesByID.values),
            lifecycleRoots: lifecycleRoots,
            semanticRelations: overlay.semanticRelations,
            contractRegistry: contracts,
            capabilities: capabilities,
            limitations: limitations
        )
        let deriver = OwnershipSignatureDeriver()
        let signatures = selectedCallables(in: provisional, contracts: contracts)
            .compactMap { deriver.derive(callable: $0, in: provisional) }
        let evaluations = OwnershipContractEvaluator().evaluate(
            registry: contracts,
            in: provisional
        )
        return OwnershipMemorySnapshot(
            sourceSnapshotSHA256: workspace.sourceSnapshotSHA256,
            topologySHA256: workspace.topologySHA256,
            nodes: Array(nodesByID.values),
            edges: Array(edgesByID.values),
            lifecycleRoots: lifecycleRoots,
            semanticRelations: overlay.semanticRelations,
            contractRegistry: contracts,
            signatures: signatures,
            contractEvaluations: evaluations,
            capabilities: capabilities,
            limitations: limitations
        )
    }

    private func appendSemanticOwnershipEdges(
        _ relations: [WorkspaceSemanticRelation],
        nodes: [OwnershipNode],
        into edges: inout [String: OwnershipEdge]
    ) {
        for relation in relations {
            guard let kind = ownershipEdgeKind(for: relation.kind),
                  let source = resolve(relation.source, in: nodes),
                  let destination = resolve(relation.destination, in: nodes) else { continue }
            let edge = OwnershipEdge(
                id: "semantic:" + relation.id,
                source: source.id,
                destination: destination.id,
                kind: kind,
                location: relation.location ?? source.location,
                provenance: .semantic,
                identityCompleteness: relation.coverage,
                supportingArtifactSHA256: [relation.supportingArtifactSHA256],
                detail: "Typed workspace semantic relation."
            )
            edges[edge.id] = edge
        }
    }

    private func resolve(
        _ identity: WorkspaceSemanticIdentity,
        in nodes: [OwnershipNode]
    ) -> OwnershipNode? {
        let matches: [OwnershipNode]
        switch identity.kind {
        case .structuralNodeID:
            matches = nodes.filter { $0.id == identity.value }
        case .declarationUSR:
            matches = nodes.filter { $0.identity.declarationUSR == identity.value }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private func ownershipEdgeKind(
        for kind: WorkspaceSemanticRelationKind
    ) -> OwnershipEdgeKind? {
        switch kind {
        case .calls, .protocolRequirement, .conformsTo:
            nil
        case .aliasesStrongly:
            .strongReference
        case .stores:
            .stores
        case .capturesStrongly:
            .capturesStrongly
        case .transfersToTask:
            .transfersToTask
        case .transfersToActor:
            .transfersToActor
        }
    }

    private func selectedCallables(
        in snapshot: OwnershipMemorySnapshot,
        contracts: OwnershipContractRegistry
    ) -> [OwnershipNode] {
        snapshot.nodes.filter { node in
            guard node.kind == .declaration else { return false }
            let contracted = contracts.contracts.contains { contract in
                [.callable, .parameter, .result].contains(contract.subject.kind) &&
                    (node.qualifiedName == contract.subject.symbol ||
                        node.qualifiedName.hasSuffix("." + contract.subject.symbol) ||
                        contract.subject.symbol.hasSuffix("." + node.qualifiedName))
            }
            let zoned = node.identity.path.map {
                !contracts.zones(containingRepositoryRelativePath: $0).isEmpty
            } ?? false
            return contracted || zoned
        }.sorted {
            ($0.qualifiedName, $0.typeName ?? "", $0.id) <
                ($1.qualifiedName, $1.typeName ?? "", $1.id)
        }
    }

    private func mergedCapabilities(
        _ workspace: [WorkspaceCapabilityStatus],
        _ overlay: [WorkspaceCapabilityStatus]
    ) -> [WorkspaceCapabilityStatus] {
        var byCapability = Dictionary(uniqueKeysWithValues: workspace.map {
            ($0.capability, $0)
        })
        for status in overlay {
            byCapability[status.capability] = status
        }
        return byCapability.values.sorted {
            $0.capability.rawValue < $1.capability.rawValue
        }
    }
}
