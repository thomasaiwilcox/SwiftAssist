import Foundation

/// Builds ownership intelligence from the exact files already parsed by the
/// shared workspace. It performs no discovery, compilation, or profiling.
public struct OwnershipMemorySnapshotBuilder: Sendable {
    public init() {}

    public func build(
        from workspace: WorkspaceSnapshot,
        overlay: WorkspaceEvidenceOverlay = .empty,
        lifecycleRoots: [LifecycleRoot] = []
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

        return OwnershipMemorySnapshot(
            sourceSnapshotSHA256: workspace.sourceSnapshotSHA256,
            topologySHA256: workspace.topologySHA256,
            nodes: Array(nodesByID.values),
            edges: Array(edgesByID.values),
            lifecycleRoots: lifecycleRoots,
            capabilities: capabilities,
            limitations: limitations
        )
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
