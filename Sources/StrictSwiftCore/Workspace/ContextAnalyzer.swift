import Foundation

public struct ContextExcerpt: Codable, Hashable, Sendable {
    public let path: String
    public let startLine: Int
    public let endLine: Int
    public let source: String
}

public struct OwnershipContextContract: Codable, Hashable, Sendable {
    public let id: String
    public let subject: String
    public let model: OwnershipModel
    public let lifetime: OwnershipLifetimePolicy?
}

public struct OwnershipContextSection: Codable, Sendable {
    public let policy: OwnershipMemoryPolicyReference?
    public let contracts: [OwnershipContextContract]
    public let zones: [OwnershipZone]
    public let forbiddenEscapes: [String]
    public let lifecycleRequirements: [String]
    public let requiredEvidence: [String]
    public let evaluations: [OwnershipContractEvaluation]
    public let limitations: [String]
}

public struct ContextPacket: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let subject: String
    public let snapshotSHA256: String
    public let declaration: IndexedDeclaration?
    public let impact: ImpactPacket
    public let excerpts: [ContextExcerpt]
    public let recipeCandidates: [TransformationDescriptor]
    public let ownership: OwnershipContextSection?
    public let limitations: [String]
    public let truncated: Bool
    public let continuationArtifact: AgentArtifactReference?
}

public struct ContextAnalyzer: Sendable {
    public init() {}

    /// Builds context using the impact analyzer's bounded-item semantics.
    /// Nonpositive limits retain counts but omit items from every impact group.
    public func inspect(
        subject: String,
        in snapshot: WorkspaceSnapshot,
        registry: TransformationRegistry = .builtIn,
        ownershipSnapshot: OwnershipMemorySnapshot? = nil,
        ownershipPolicy: OwnershipMemoryPolicyReference? = nil,
        maximumItemsPerGroup: Int = 20
    ) -> ContextPacket {
        let impact = ImpactAnalyzer().inspect(
            subject: subject,
            in: snapshot,
            maximumItemsPerGroup: maximumItemsPerGroup
        )
        let declaration = impact.canonicalDeclaration
        let excerpts = declaration.flatMap { excerpt(for: $0, in: snapshot) }.map { [$0] } ?? []
        let available = Set(snapshot.capabilities.filter {
            $0.availability == .available
        }.map(\.capability))
        let candidates = declaration.map { declaration in
            registry.descriptors.filter { descriptor in
                descriptor.requiredPlanningCapabilities.isSubset(of: available) &&
                    descriptor.contextApplicability?.matches(declaration) == true
            }
        } ?? []
        let ownership = ownershipContext(
            subject: subject,
            declaration: declaration,
            snapshot: ownershipSnapshot,
            policy: ownershipPolicy,
            maximumItems: max(0, maximumItemsPerGroup)
        )
        return ContextPacket(
            schemaVersion: 3,
            format: "agent-context",
            subject: subject,
            snapshotSHA256: snapshot.sourceSnapshotSHA256,
            declaration: declaration,
            impact: impact,
            excerpts: excerpts,
            recipeCandidates: candidates,
            ownership: ownership,
            limitations: impact.skipped.map { "\($0.dimension): \($0.reason)" } + [
                "Recipe candidates include only recipes whose applicability can be established from syntax-indexed declaration evidence."
            ],
            truncated: impact.truncated,
            continuationArtifact: nil
        )
    }

    private func ownershipContext(
        subject: String,
        declaration: IndexedDeclaration?,
        snapshot: OwnershipMemorySnapshot?,
        policy: OwnershipMemoryPolicyReference?,
        maximumItems: Int
    ) -> OwnershipContextSection? {
        guard let snapshot else { return nil }
        let nodes = snapshot.nodes.filter { node in
            node.qualifiedName == subject || node.qualifiedName.hasSuffix("." + subject) ||
                (declaration.map {
                    node.identity.path == $0.path && node.location.line == $0.line
                } ?? false)
        }
        let nodeIDs = Set(nodes.map(\.id))
        let evaluations = snapshot.contractEvaluations.filter { evaluation in
            !nodeIDs.isDisjoint(with: evaluation.resolution.resolvedNodeIDs)
        }
        let contractIDs = Set(evaluations.map(\.contractID))
        let contracts = snapshot.contractRegistry.contracts.filter { contract in
            contractIDs.contains(contract.id) ||
                contract.subject.qualifiedSymbol == subject ||
                contract.subject.qualifiedSymbol.hasSuffix("." + subject) ||
                subject.hasSuffix("." + contract.subject.qualifiedSymbol)
        }
        let zones = declaration.map {
            snapshot.contractRegistry.zones(containingRepositoryRelativePath: $0.path)
        } ?? []
        guard !contracts.isEmpty || !zones.isEmpty else { return nil }

        let forbidden = contracts.flatMap { contract in
            OwnershipEscapeChannel.allCases.compactMap { channel in
                contract.escape[channel] == .forbidden
                    ? contract.subject.qualifiedSymbol + " -> " + channel.rawValue
                    : nil
            }
        }.sorted()
        let lifecycle = contracts.compactMap { contract -> String? in
            guard let value = contract.lifecycleRequirements else { return nil }
            var parts = ["\(value.owner).\(value.member) [\(value.kind)]"]
            if !value.cancellation.isEmpty {
                parts.append("cancel: " + value.cancellation.joined(separator: ","))
            }
            if !value.clearing.isEmpty {
                parts.append("clear: " + value.clearing.joined(separator: ","))
            }
            if let replacement = value.replacementPolicy {
                parts.append("replace: " + replacement)
            }
            return parts.joined(separator: "; ")
        }.sorted()
        var requiredEvidence: [String] = []
        for zone in zones {
            if zone.requirements.compilerOwnershipEvidenceOnChange == .required {
                requiredEvidence.append("compiler-ownership evidence on change")
            }
            if let scenario = zone.requirements.runtimeScenarioOnChange {
                requiredEvidence.append("runtime scenario " + scenario)
            }
            if zone.requirements.explicitPublicAPIConventions == .required {
                requiredEvidence.append("explicit public API ownership conventions")
            }
            if zone.requirements.taskOwnershipDeclarations == .required {
                requiredEvidence.append("declared stored-task ownership")
            }
        }
        let semanticAvailable = snapshot.capabilities.contains {
            $0.capability == .semantic && $0.availability == .available
        }
        return OwnershipContextSection(
            policy: policy,
            contracts: contracts.prefix(maximumItems).map {
                OwnershipContextContract(
                    id: $0.id,
                    subject: $0.subject.qualifiedSymbol,
                    model: $0.model,
                    lifetime: $0.lifetime
                )
            },
            zones: Array(zones.prefix(maximumItems)),
            forbiddenEscapes: Array(forbidden.prefix(maximumItems)),
            lifecycleRequirements: Array(lifecycle.prefix(maximumItems)),
            requiredEvidence: Array(Set(requiredEvidence)).sorted(),
            evaluations: Array(evaluations.prefix(maximumItems)),
            limitations: semanticAvailable ? [] : [
                "Resolved semantic call impact is unavailable unless typed semantic relation coverage is supplied."
            ]
        )
    }

    private func excerpt(
        for declaration: IndexedDeclaration,
        in snapshot: WorkspaceSnapshot
    ) -> ContextExcerpt? {
        guard let file = snapshot.sourceFiles.first(where: {
            WorkspaceLoader.relativePath($0.url, from: snapshot.projectRoot) == declaration.path
        }) else { return nil }
        let lines = file.source().split(separator: "\n", omittingEmptySubsequences: false)
        guard !lines.isEmpty else { return nil }
        let start = max(1, declaration.line - 2)
        let end = min(lines.count, declaration.line + 2)
        return ContextExcerpt(
            path: declaration.path,
            startLine: start,
            endLine: end,
            source: lines[(start - 1)..<end].joined(separator: "\n")
        )
    }
}

private extension TransformationContextApplicability {
    func matches(_ declaration: IndexedDeclaration) -> Bool {
        guard subjectKinds.contains(declaration.kind),
              subjectSourceRoles.contains(declaration.sourceRole) else {
            return false
        }
        return requiredInheritedTypesAnyOf.isEmpty ||
            !requiredInheritedTypesAnyOf.isDisjoint(with: declaration.inheritedTypeSpellings)
    }
}
