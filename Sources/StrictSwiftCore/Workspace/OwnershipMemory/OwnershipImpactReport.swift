import Foundation

public struct ResolvedOwnershipImpactItem: Codable, Hashable, Sendable {
    public let relationID: String
    public let sourceIdentity: WorkspaceSemanticIdentity
    public let destinationIdentity: WorkspaceSemanticIdentity
    public let location: Location?
    public let coverage: OwnershipEvidenceCompleteness
    public let supportingArtifactSHA256: String
}

public struct OwnershipImpactReport: Codable, Sendable {
    public let resolvedCallSites: [ResolvedOwnershipImpactItem]
    public let resolvedRequirements: [ResolvedOwnershipImpactItem]
    public let conformingImplementations: [ResolvedOwnershipImpactItem]
    public let possibleNameMatches: ImpactPacket
    public let unavailableDimensions: [ImpactSkippedDimension]

    public init(
        resolvedCallSites: [ResolvedOwnershipImpactItem],
        resolvedRequirements: [ResolvedOwnershipImpactItem],
        conformingImplementations: [ResolvedOwnershipImpactItem],
        possibleNameMatches: ImpactPacket,
        unavailableDimensions: [ImpactSkippedDimension]
    ) {
        self.resolvedCallSites = Self.ordered(resolvedCallSites)
        self.resolvedRequirements = Self.ordered(resolvedRequirements)
        self.conformingImplementations = Self.ordered(conformingImplementations)
        self.possibleNameMatches = possibleNameMatches
        self.unavailableDimensions = unavailableDimensions.sorted {
            ($0.dimension, $0.reason) < ($1.dimension, $1.reason)
        }
    }

    private static func ordered(
        _ items: [ResolvedOwnershipImpactItem]
    ) -> [ResolvedOwnershipImpactItem] {
        items.sorted {
            ($0.location?.file.path ?? "", $0.location?.line ?? 0,
             $0.location?.column ?? 0, $0.sourceIdentity.value, $0.relationID) <
                ($1.location?.file.path ?? "", $1.location?.line ?? 0,
                 $1.location?.column ?? 0, $1.sourceIdentity.value, $1.relationID)
        }
    }
}

public struct OwnershipImpactAnalyzer: Sendable {
    public init() {}

    public func inspect(
        subject: String,
        workspace: WorkspaceSnapshot,
        ownership: OwnershipMemorySnapshot,
        maximumItems: Int = 20
    ) -> OwnershipImpactReport {
        let possible = ImpactAnalyzer().inspect(
            subject: subject,
            in: workspace,
            maximumItemsPerGroup: maximumItems
        )
        let targetNodes = ownership.nodes(matching: subject)
        let targetNodeIDs = Set(targetNodes.map(\.id))
        let targetUSRs = Set(targetNodes.compactMap(\.identity.declarationUSR))
        func targets(_ identity: WorkspaceSemanticIdentity) -> Bool {
            switch identity.kind {
            case .structuralNodeID: targetNodeIDs.contains(identity.value)
            case .declarationUSR: targetUSRs.contains(identity.value)
            }
        }
        let relations = ownership.semanticRelations.filter {
            targets($0.source) || targets($0.destination)
        }
        func items(_ kind: WorkspaceSemanticRelationKind) -> [ResolvedOwnershipImpactItem] {
            relations.filter { $0.kind == kind && $0.coverage == .exact }.map {
                ResolvedOwnershipImpactItem(
                    relationID: $0.id,
                    sourceIdentity: $0.source,
                    destinationIdentity: $0.destination,
                    location: $0.location,
                    coverage: $0.coverage,
                    supportingArtifactSHA256: $0.supportingArtifactSHA256
                )
            }
        }
        let semantic = ownership.capabilities.first { $0.capability == .semantic }
        let unavailable: [ImpactSkippedDimension]
        if semantic?.availability == .available {
            unavailable = []
        } else {
            unavailable = [ImpactSkippedDimension(
                dimension: "resolved-semantic-impact",
                reason: semantic?.detail ??
                    "No typed semantic relation overlay was supplied; source-index matches remain conservative."
            )]
        }
        return OwnershipImpactReport(
            resolvedCallSites: items(.calls),
            resolvedRequirements: items(.protocolRequirement),
            conformingImplementations: items(.conformsTo),
            possibleNameMatches: possible,
            unavailableDimensions: unavailable
        )
    }
}
