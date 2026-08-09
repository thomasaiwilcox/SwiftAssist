import Foundation

public enum OwnershipContractResolutionStatus: String, Codable, CaseIterable, Sendable {
    case resolved
    case unresolved
    case ambiguous
}

public struct OwnershipContractResolution: Codable, Hashable, Sendable {
    public let contractID: String
    public let status: OwnershipContractResolutionStatus
    public let subject: OwnershipContractSubject
    public let resolvedNodeIDs: [String]
    public let candidateNodeIDs: [String]
    public let identityCompleteness: OwnershipEvidenceCompleteness
    public let limitation: String?

    public init(
        contractID: String,
        status: OwnershipContractResolutionStatus,
        subject: OwnershipContractSubject,
        resolvedNodeIDs: [String] = [],
        candidateNodeIDs: [String] = [],
        identityCompleteness: OwnershipEvidenceCompleteness,
        limitation: String? = nil
    ) {
        self.contractID = contractID
        self.status = status
        self.subject = subject
        self.resolvedNodeIDs = resolvedNodeIDs.sorted()
        self.candidateNodeIDs = candidateNodeIDs.sorted()
        self.identityCompleteness = identityCompleteness
        self.limitation = limitation
    }
}

public enum OwnershipContractEvaluationStatus: String, Codable, CaseIterable, Sendable {
    case satisfied
    case violated
    case unassessable
    case advisory
    case notAsserted = "not-asserted"
}

public enum OwnershipContractRequirementKind: String, Codable, CaseIterable, Sendable {
    case subjectResolution = "subject-resolution"
    case ownershipModel = "ownership-model"
    case transferPolicy = "transfer-policy"
    case escapePolicy = "escape-policy"
    case ownerPolicy = "owner-policy"
    case lifecycle = "lifecycle"
    case terminalOperations = "terminal-operations"
    case cacheBounds = "cache-bounds"
}

public struct OwnershipContractEvaluation: Codable, Hashable, Sendable {
    public let contractID: String
    public let contributingPolicyIDs: [String]
    public let requirement: OwnershipContractRequirementKind
    public let requirementDetail: String
    public let status: OwnershipContractEvaluationStatus
    public let resolution: OwnershipContractResolution
    public let observedNodeIDs: [String]
    public let observedEdgeIDs: [String]
    public let requiredCapabilities: [AnalysisCapability]
    public let supportingArtifactSHA256: [String]
    public let detail: String

    public init(
        contract: NormalizedOwnershipContract,
        requirement: OwnershipContractRequirementKind,
        requirementDetail: String,
        status: OwnershipContractEvaluationStatus,
        resolution: OwnershipContractResolution,
        observedNodeIDs: [String] = [],
        observedEdgeIDs: [String] = [],
        requiredCapabilities: [AnalysisCapability] = [],
        supportingArtifactSHA256: [String] = [],
        detail: String
    ) {
        contractID = contract.id
        contributingPolicyIDs = contract.contributingPolicyIDs.sorted()
        self.requirement = requirement
        self.requirementDetail = requirementDetail
        self.status = status
        self.resolution = resolution
        self.observedNodeIDs = observedNodeIDs.sorted()
        self.observedEdgeIDs = observedEdgeIDs.sorted()
        self.requiredCapabilities = requiredCapabilities.sorted { $0.rawValue < $1.rawValue }
        self.supportingArtifactSHA256 = supportingArtifactSHA256.sorted()
        self.detail = detail
    }
}

public struct OwnershipContractResolver: Sendable {
    public init() {}

    public func resolve(
        _ contract: NormalizedOwnershipContract,
        in snapshot: OwnershipMemorySnapshot
    ) -> OwnershipContractResolution {
        let subject = contract.subject
        let declarationCandidates = snapshot.nodes.filter {
            module($0.identity.module, matches: subject.module) &&
                symbol($0.qualifiedName, matches: subject.symbol)
        }.filter { node in
            subject.declarationUSR == nil || node.identity.declarationUSR == subject.declarationUSR
        }.filter { node in
            subject.signature == nil || node.typeName == subject.signature
        }

        let candidates: [OwnershipNode]
        switch subject.kind {
        case .type, .resource, .service:
            candidates = declarationCandidates.filter {
                [.nominalType, .uniqueResource, .actor].contains($0.kind)
            }
        case .storedProperty:
            candidates = declarationCandidates.filter { $0.kind == .storedProperty }
        case .task:
            candidates = declarationCandidates.filter { $0.kind == .task }
        case .closure:
            candidates = declarationCandidates.filter { $0.kind == .closureContext }
        case .callable, .result:
            candidates = declarationCandidates.filter { $0.kind == .declaration }
        case .parameter:
            let callables = declarationCandidates.filter { $0.kind == .declaration }
            candidates = callables.flatMap { callable in
                snapshot.incomingEdges(to: callable.id)
                    .filter { $0.kind == .containedBy }
                    .compactMap { snapshot.node(id: $0.source) }
                    .filter { $0.name == subject.parameter }
            }
        }
        let ordered = candidates.sorted {
            ($0.identity.path ?? "", $0.location.line, $0.location.column, $0.id) <
                ($1.identity.path ?? "", $1.location.line, $1.location.column, $1.id)
        }
        if ordered.count == 1, let node = ordered.first {
            return OwnershipContractResolution(
                contractID: contract.id,
                status: .resolved,
                subject: subject,
                resolvedNodeIDs: [node.id],
                identityCompleteness: node.identity.kind == .semanticDeclaration ? .exact : .exact
            )
        }
        if ordered.isEmpty {
            return OwnershipContractResolution(
                contractID: contract.id,
                status: .unresolved,
                subject: subject,
                identityCompleteness: .unavailable,
                limitation: "No source declaration matched the contract subject."
            )
        }
        return OwnershipContractResolution(
            contractID: contract.id,
            status: .ambiguous,
            subject: subject,
            candidateNodeIDs: ordered.map(\.id),
            identityCompleteness: .conservative,
            limitation: "Multiple declarations matched; add target, signature, or declarationUSR."
        )
    }

    private func module(_ candidate: String?, matches expected: String) -> Bool {
        expected.isEmpty || candidate == expected
    }

    private func symbol(_ candidate: String, matches expected: String) -> Bool {
        candidate == expected || candidate.hasSuffix("." + expected) ||
            expected.hasSuffix("." + candidate)
    }
}

public struct OwnershipContractEvaluator: Sendable {
    public init() {}

    public func evaluate(
        registry: OwnershipContractRegistry,
        in snapshot: OwnershipMemorySnapshot
    ) -> [OwnershipContractEvaluation] {
        registry.contracts.flatMap { evaluate($0, in: snapshot) }.sorted {
            ($0.contractID, $0.requirement.rawValue, $0.requirementDetail) <
                ($1.contractID, $1.requirement.rawValue, $1.requirementDetail)
        }
    }

    public func evaluate(
        _ contract: NormalizedOwnershipContract,
        in snapshot: OwnershipMemorySnapshot
    ) -> [OwnershipContractEvaluation] {
        let resolution = OwnershipContractResolver().resolve(contract, in: snapshot)
        guard resolution.status == .resolved,
              let nodeID = resolution.resolvedNodeIDs.first,
              let node = snapshot.node(id: nodeID) else {
            return [OwnershipContractEvaluation(
                contract: contract,
                requirement: .subjectResolution,
                requirementDetail: contract.subject.selectorKey,
                status: .unassessable,
                resolution: resolution,
                requiredCapabilities: [.syntax],
                detail: resolution.limitation ?? "Contract subject could not be resolved."
            )]
        }
        var evaluations: [OwnershipContractEvaluation]
        if contract.model == .unspecified {
            evaluations = [OwnershipContractEvaluation(
                contract: contract,
                requirement: .ownershipModel,
                requirementDetail: contract.model.rawValue,
                status: .notAsserted,
                resolution: resolution,
                observedNodeIDs: [node.id],
                detail: "The contract intentionally makes no ownership assertion."
            )]
        } else {
            evaluations = [modelEvaluation(
                contract,
                node: node,
                resolution: resolution,
                snapshot: snapshot
            )]
        }
        if let transfer = contract.transfer {
            evaluations.append(transferEvaluation(
                contract,
                transfer: transfer,
                node: node,
                resolution: resolution,
                snapshot: snapshot
            ))
        }
        evaluations.append(contentsOf: escapeEvaluations(
            contract,
            node: node,
            resolution: resolution,
            snapshot: snapshot
        ))
        if !contract.permittedOwners.isEmpty || !contract.forbiddenOwners.isEmpty {
            evaluations.append(ownerEvaluation(
                contract,
                node: node,
                resolution: resolution,
                snapshot: snapshot
            ))
        }
        if let lifecycle = contract.lifecycleRequirements {
            evaluations.append(lifecycleEvaluation(
                contract,
                requirements: lifecycle,
                node: node,
                resolution: resolution,
                snapshot: snapshot
            ))
        }
        if let resource = contract.resourceRequirements {
            evaluations.append(resourceEvaluation(
                contract,
                requirements: resource,
                node: node,
                resolution: resolution,
                snapshot: snapshot
            ))
        }
        if contract.cacheRequirements != nil {
            evaluations.append(OwnershipContractEvaluation(
                contract: contract,
                requirement: .cacheBounds,
                requirementDetail: "declared cache bounds",
                status: node.kind == .cache ? .satisfied : .violated,
                resolution: resolution,
                observedNodeIDs: [node.id],
                requiredCapabilities: [.syntax],
                detail: node.kind == .cache
                    ? "The declared cache-like storage is present. Runtime bound enforcement is scenario-dependent."
                    : "The declared cache subject is not classified as cache storage."
            ))
        }
        return evaluations
    }

    private func modelEvaluation(
        _ contract: NormalizedOwnershipContract,
        node: OwnershipNode,
        resolution: OwnershipContractResolution,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipContractEvaluation {
        let status: OwnershipContractEvaluationStatus
        let detail: String
        let resolvedAliases = (snapshot.incomingEdges(to: node.id) +
            snapshot.outgoingEdges(from: node.id)).filter {
                $0.kind == .strongReference && $0.provenance == .semantic &&
                    $0.identityCompleteness == .exact
            }
        let semanticAvailable = snapshot.capabilities.contains {
            $0.capability == .semantic && $0.availability == .available
        }
        if contract.model == .unique, !resolvedAliases.isEmpty, !semanticAvailable {
            status = .unassessable
            detail = "Strong alias evidence was supplied without complete semantic capability coverage."
        } else if contract.model == .unique, !resolvedAliases.isEmpty {
            status = .violated
            detail = "Resolved semantic evidence introduced \(resolvedAliases.count) strong alias relationship(s)."
        } else if contract.model == .unique,
           contract.resourceRequirements != nil || contract.subject.kind == .resource {
            status = node.kind == .uniqueResource ? .satisfied : .violated
            detail = node.kind == .uniqueResource
                ? "The source declaration is explicitly noncopyable."
                : "The unique resource contract resolves to a copyable source declaration."
        } else {
            status = .advisory
            detail = "The ownership model is declared; complete runtime alias and lifetime behavior is not inferred from source shape."
        }
        return OwnershipContractEvaluation(
            contract: contract,
            requirement: .ownershipModel,
            requirementDetail: contract.model.rawValue,
            status: status,
            resolution: resolution,
            observedNodeIDs: [node.id],
            observedEdgeIDs: resolvedAliases.map(\.id),
            requiredCapabilities: [.syntax],
            detail: detail
        )
    }

    private func ownerEvaluation(
        _ contract: NormalizedOwnershipContract,
        node: OwnershipNode,
        resolution: OwnershipContractResolution,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipContractEvaluation {
        let semanticStatus = snapshot.capabilities.first { $0.capability == .semantic }
        let ownerEdges = snapshot.incomingEdges(to: node.id).filter {
            $0.kind.isRetaining && $0.provenance == .semantic &&
                $0.identityCompleteness == .exact
        }
        let owners = ownerEdges.compactMap { snapshot.node(id: $0.source) }
        guard semanticStatus?.availability == .available else {
            return OwnershipContractEvaluation(
                contract: contract,
                requirement: .ownerPolicy,
                requirementDetail: "permitted/forbidden owners",
                status: .unassessable,
                resolution: resolution,
                observedNodeIDs: [node.id],
                observedEdgeIDs: ownerEdges.map(\.id),
                requiredCapabilities: [.semantic],
                detail: "Resolved cross-declaration retaining relations require complete typed semantic coverage."
            )
        }
        func matches(_ owner: OwnershipNode, _ expected: String) -> Bool {
            owner.qualifiedName == expected || owner.qualifiedName.hasSuffix("." + expected) ||
                expected.hasSuffix("." + owner.qualifiedName)
        }
        let forbidden = owners.filter { owner in
            contract.forbiddenOwners.contains { matches(owner, $0) }
        }
        let undeclared = contract.permittedOwners.isEmpty ? [] : owners.filter { owner in
            !contract.permittedOwners.contains { matches(owner, $0) }
        }
        let violations = forbidden + undeclared
        return OwnershipContractEvaluation(
            contract: contract,
            requirement: .ownerPolicy,
            requirementDetail: "permitted/forbidden owners",
            status: violations.isEmpty ? .satisfied : .violated,
            resolution: resolution,
            observedNodeIDs: [node.id] + owners.map(\.id),
            observedEdgeIDs: ownerEdges.map(\.id),
            requiredCapabilities: [.semantic],
            supportingArtifactSHA256: ownerEdges.flatMap(\.supportingArtifactSHA256),
            detail: violations.isEmpty
                ? "All resolved retaining owners comply with the contract."
                : "Resolved prohibited retaining owners: " +
                    violations.map(\.qualifiedName).sorted().joined(separator: ", ") + "."
        )
    }

    private func transferEvaluation(
        _ contract: NormalizedOwnershipContract,
        transfer: OwnershipTransferPolicy,
        node: OwnershipNode,
        resolution: OwnershipContractResolution,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipContractEvaluation {
        let consumes = parameterConventionEdge(for: node, kind: .consumes, snapshot: snapshot)
        let status: OwnershipContractEvaluationStatus
        let detail: String
        switch transfer.mode {
        case .required:
            status = consumes == nil ? .violated : .satisfied
            detail = consumes == nil
                ? "The parameter contract requires an explicit consuming convention."
                : "The parameter has an explicit consuming convention."
        case .forbidden where consumes != nil:
            status = .violated
            detail = "The parameter consumes a value whose contract forbids transfer."
        case .forbidden, .permitted:
            status = .satisfied
            detail = "No conflicting syntax-visible transfer convention was observed."
        case .targetOnly, .operationOnly:
            status = .unassessable
            detail = "Target- and operation-scoped transfers require resolved semantic relation coverage."
        case .external:
            status = .advisory
            detail = "Transfer ownership is declared external and is not traced beyond that boundary."
        }
        return OwnershipContractEvaluation(
            contract: contract,
            requirement: .transferPolicy,
            requirementDetail: transfer.mode.rawValue,
            status: status,
            resolution: resolution,
            observedNodeIDs: [node.id],
            observedEdgeIDs: [consumes?.id].compactMap { $0 },
            requiredCapabilities: [.syntax],
            detail: detail
        )
    }

    private func escapeEvaluations(
        _ contract: NormalizedOwnershipContract,
        node: OwnershipNode,
        resolution: OwnershipContractResolution,
        snapshot: OwnershipMemorySnapshot
    ) -> [OwnershipContractEvaluation] {
        OwnershipEscapeChannel.allCases.compactMap { channel in
            let disposition = contract.escape[channel]
            guard disposition != .unspecified else { return nil }
            let edges = escapeEdges(channel: channel, node: node, snapshot: snapshot)
            let exact = edges.filter { $0.identityCompleteness == .exact }
            let status: OwnershipContractEvaluationStatus
            let requiresSemanticTransfer = channel == .actorState &&
                [.permitted, .declaredOnly].contains(disposition)
            let semanticAvailable = snapshot.capabilities.contains {
                $0.capability == .semantic && $0.availability == .available
            }
            let authoritativeExact = exact.filter {
                $0.provenance != .semantic || semanticAvailable
            }
            if requiresSemanticTransfer && !semanticAvailable {
                status = .unassessable
            } else if disposition == .forbidden, !authoritativeExact.isEmpty {
                status = .violated
            } else if disposition == .forbidden, !edges.isEmpty {
                status = .advisory
            } else if disposition == .declaredOnly, !edges.isEmpty {
                status = .unassessable
            } else if disposition == .external {
                status = .advisory
            } else {
                status = .satisfied
            }
            return OwnershipContractEvaluation(
                contract: contract,
                requirement: .escapePolicy,
                requirementDetail: channel.rawValue + ":" + disposition.rawValue,
                status: status,
                resolution: resolution,
                observedNodeIDs: [node.id],
                observedEdgeIDs: edges.map(\.id),
                requiredCapabilities: requiresSemanticTransfer ? [.semantic] : [.syntax],
                detail: escapeDetail(channel: channel, disposition: disposition, edges: edges, status: status)
            )
        }
    }

    private func lifecycleEvaluation(
        _ contract: NormalizedOwnershipContract,
        requirements: OwnershipLifecycleRequirements,
        node: OwnershipNode,
        resolution: OwnershipContractResolution,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipContractEvaluation {
        let cancellations = Set(snapshot.outgoingEdges(from: node.id).filter {
            $0.kind == .taskCancelledBy || $0.kind == .subscriptionCancelledBy
        }.compactMap { snapshot.node(id: $0.destination)?.name })
        let clearing = Set(snapshot.outgoingEdges(from: node.id).filter {
            $0.kind == .taskClearedBy
        }.compactMap { snapshot.node(id: $0.destination)?.name })
        let missingCancellation = Set(requirements.cancellation).subtracting(cancellations).sorted()
        let missingClearing = Set(requirements.clearing).subtracting(clearing).sorted()
        let consumers = [requirements.resultConsumer, requirements.errorConsumer].compactMap { $0 }
        let ownerPrefix = requirements.owner + "."
        let missingConsumers = consumers.filter { name in
            !snapshot.nodes.contains {
                $0.kind == .declaration &&
                    ($0.qualifiedName == ownerPrefix + name || $0.qualifiedName.hasSuffix("." + ownerPrefix + name))
            }
        }
        let wrongKind = requirements.kind == "stored-task" && node.kind != .task
        let creators = Set(snapshot.outgoingEdges(from: node.id).filter {
            $0.kind == .taskCreatedBy
        }.map(\.destination))
        let cancellers = Set(snapshot.outgoingEdges(from: node.id).filter {
            $0.kind == .taskCancelledBy
        }.map(\.destination))
        let replacementViolation = requirements.replacementPolicy == "cancel-before-replace" &&
            !creators.subtracting(cancellers).isEmpty
        let missing = missingCancellation + missingClearing + missingConsumers
        return OwnershipContractEvaluation(
            contract: contract,
            requirement: .lifecycle,
            requirementDetail: requirements.kind,
            status: wrongKind || !missing.isEmpty || replacementViolation ? .violated : .satisfied,
            resolution: resolution,
            observedNodeIDs: [node.id],
            requiredCapabilities: [.syntax],
            detail: wrongKind
                ? "The lifecycle member is not a stored task."
                : replacementViolation
                    ? "A task creation or replacement path does not cancel the existing task before replacement."
                : missing.isEmpty
                    ? "All declared source-visible lifecycle operations are present."
                    : "Missing declared lifecycle operations: " + missing.joined(separator: ", ") + "."
        )
    }

    private func resourceEvaluation(
        _ contract: NormalizedOwnershipContract,
        requirements: OwnershipResourceRequirements,
        node: OwnershipNode,
        resolution: OwnershipContractResolution,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipContractEvaluation {
        let operations = requirements.terminalOperations + [requirements.destructionFallback].compactMap { $0 }
        let missing = operations.filter { operation in
            !snapshot.nodes.contains {
                $0.kind == .declaration &&
                    ($0.qualifiedName == node.qualifiedName + "." + operation ||
                        $0.qualifiedName.hasSuffix("." + node.qualifiedName + "." + operation))
            }
        }.sorted()
        return OwnershipContractEvaluation(
            contract: contract,
            requirement: .terminalOperations,
            requirementDetail: operations.sorted().joined(separator: ","),
            status: missing.isEmpty ? .satisfied : .violated,
            resolution: resolution,
            observedNodeIDs: [node.id],
            requiredCapabilities: [.syntax],
            detail: missing.isEmpty
                ? "All declared terminal operations are present."
                : "Missing declared terminal operations: " + missing.joined(separator: ", ") + "."
        )
    }

    private func parameterConventionEdge(
        for node: OwnershipNode,
        kind: OwnershipEdgeKind,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipEdge? {
        snapshot.incomingEdges(to: node.id).first { $0.kind == kind }
    }

    private func escapeEdges(
        channel: OwnershipEscapeChannel,
        node: OwnershipNode,
        snapshot: OwnershipMemorySnapshot
    ) -> [OwnershipEdge] {
        let incoming = snapshot.incomingEdges(to: node.id)
        let outgoing = snapshot.outgoingEdges(from: node.id)
        return (incoming + outgoing).filter { edge in
            let otherID = edge.source == node.id ? edge.destination : edge.source
            let other = snapshot.node(id: otherID)
            switch channel {
            case .storedProperty:
                return edge.kind == .stores && other?.kind == .storedProperty
            case .storedClosure:
                guard [.capturesStrongly, .capturesWeakly, .capturesUnowned].contains(edge.kind),
                      other?.kind == .closureContext,
                      let closure = other else { return false }
                return snapshot.outgoingEdges(from: closure.id).contains { storedEdge in
                    storedEdge.kind == .containedBy &&
                        snapshot.node(id: storedEdge.destination)?.kind == .storedProperty
                } || snapshot.incomingEdges(to: closure.id).contains { storedEdge in
                    storedEdge.kind == .stores &&
                        snapshot.node(id: storedEdge.source)?.kind == .storedProperty
                }
            case .escapingCallback:
                return [.capturesStrongly, .capturesWeakly, .capturesUnowned].contains(edge.kind) &&
                    other?.kind == .closureContext && edge.detail?.contains("escaping") == true
            case .unstructuredTask:
                return edge.kind == .transfersToTask && edge.detail?.contains("unstructured") == true
            case .detachedTask:
                return edge.kind == .transfersToTask && edge.detail?.contains("detached") == true
            case .actorState:
                return edge.kind == .transfersToActor
            case .globalStorage:
                return edge.kind == .placesInGlobalStorage
            case .cache:
                return edge.kind == .cacheRetains || (edge.kind == .stores && other?.kind == .cache)
            case .objectiveC:
                return edge.kind == .crossesObjectiveC
            case .unsafeBoundary:
                return edge.kind == .crossesUnsafeBoundary || edge.kind == .unsafeScopeContainedBy
            case .continuation:
                return false
            }
        }.uniqued(by: \.id).sorted { $0.id < $1.id }
    }

    private func escapeDetail(
        channel: OwnershipEscapeChannel,
        disposition: OwnershipEscapeDisposition,
        edges: [OwnershipEdge],
        status: OwnershipContractEvaluationStatus
    ) -> String {
        if edges.isEmpty {
            return "No source-visible \(channel.rawValue) escape was observed; semantic and runtime completeness remain separate."
        }
        switch status {
        case .violated:
            return "A resolved source-visible \(channel.rawValue) escape violates the \(disposition.rawValue) policy."
        case .advisory:
            return "A conservative or external \(channel.rawValue) relationship was observed and cannot gate."
        case .unassessable:
            return "A \(channel.rawValue) relationship exists, but its required declaration could not be resolved completely."
        case .satisfied, .notAsserted:
            return "Observed \(channel.rawValue) relationships comply with the declared policy."
        }
    }
}

private extension Sequence {
    func uniqued<Key: Hashable>(by keyPath: KeyPath<Element, Key>) -> [Element] {
        var seen: Set<Key> = []
        return filter { seen.insert($0[keyPath: keyPath]).inserted }
    }
}
