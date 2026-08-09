import Foundation

public struct OwnershipSignatureDeriver: Sendable {
    public init() {}

    public func derive(
        callable: OwnershipNode,
        in snapshot: OwnershipMemorySnapshot
    ) -> OwnershipSignature? {
        guard callable.kind == .declaration else { return nil }
        let parameterNodes = snapshot.incomingEdges(to: callable.id)
            .filter { $0.kind == .containedBy }
            .compactMap { snapshot.node(id: $0.source) }
            .filter { $0.kind == .localBinding || $0.kind == .lifetimeView }
            .sorted { ($0.location.line, $0.location.column, $0.id) < ($1.location.line, $1.location.column, $1.id) }
        let parameters = parameterNodes.map { parameter in
            parameterSignature(parameter, callable: callable, snapshot: snapshot)
        }
        let result = resultSignature(callable: callable, snapshot: snapshot)
        let derivedEffects = parameterNodes.flatMap { parameter in
            deriveEffects(for: parameter, snapshot: snapshot)
        }
        return OwnershipSignature(
            id: "ownership-signature:" + callable.identity.value,
            callableIdentity: callable.identity,
            callableQualifiedName: callable.qualifiedName,
            declarationSignature: callable.typeName,
            location: callable.location,
            parameters: parameters,
            result: result,
            effects: derivedEffects
        )
    }

    public func deriveAll(in snapshot: OwnershipMemorySnapshot) -> [OwnershipSignature] {
        snapshot.nodes.filter { $0.kind == .declaration }
            .compactMap { derive(callable: $0, in: snapshot) }
            .sorted {
                ($0.callableQualifiedName, $0.declarationSignature ?? "", $0.id) <
                    ($1.callableQualifiedName, $1.declarationSignature ?? "", $1.id)
            }
    }

    private func parameterSignature(
        _ parameter: OwnershipNode,
        callable: OwnershipNode,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipParameterSignature {
        let convention: OwnershipParameterConvention
        let ownershipEdges = snapshot.outgoingEdges(from: callable.id).filter {
            $0.destination == parameter.id
        }
        if ownershipEdges.contains(where: { $0.kind == .consumes }) {
            convention = .explicitConsuming
        } else if ownershipEdges.contains(where: { $0.kind == .borrows }) {
            convention = .explicitBorrowing
        } else if ownershipEdges.contains(where: { $0.kind == .mutablyBorrows }) {
            convention = .inoutConvention
        } else {
            convention = .implicitDefault
        }
        let type = parameter.typeName ?? ""
        let closureConvention: OwnershipClosureConvention
        if type.contains("->") {
            closureConvention = type.contains("@escaping") ? .escaping : .nonescaping
        } else {
            closureConvention = .notClosure
        }
        return OwnershipParameterSignature(
            name: parameter.name,
            typeName: parameter.typeName,
            convention: convention,
            closureConvention: closureConvention,
            evidence: evidence(
                location: parameter.location,
                completeness: parameter.identity.kind == .semanticDeclaration ? .exact : .exact
            )
        )
    }

    private func resultSignature(
        callable: OwnershipNode,
        snapshot: OwnershipMemorySnapshot
    ) -> OwnershipResultSignature {
        let view = snapshot.outgoingEdges(from: callable.id).first {
            $0.kind == .vendsLifetimeView || $0.kind == .returnsBorrowed
        }.flatMap { snapshot.node(id: $0.destination) }
        if let view {
            return OwnershipResultSignature(
                typeName: view.typeName,
                convention: .lifetimeView,
                evidence: evidence(
                    location: view.location,
                    completeness: .exact,
                    effectCompleteness: .conservative,
                    limitation: "Backing-storage identity requires semantic or compiler evidence."
                )
            )
        }
        return OwnershipResultSignature(
            typeName: returnType(from: callable.typeName),
            convention: .ordinary,
            evidence: evidence(location: callable.location, completeness: .exact)
        )
    }

    private func deriveEffects(
        for parameter: OwnershipNode,
        snapshot: OwnershipMemorySnapshot
    ) -> [OwnershipEffect] {
        var result: [OwnershipEffect] = []
        for edge in snapshot.incomingEdges(to: parameter.id) {
            guard let source = snapshot.node(id: edge.source) else { continue }
            let kind: OwnershipEffectKind?
            switch edge.kind {
            case .stores where source.kind == .storedProperty || source.kind == .task || source.kind == .cache:
                kind = source.kind == .cache ? .placesInCache : .storesParameter
            case .capturesStrongly:
                kind = .capturesParameterStrongly
            case .capturesWeakly:
                kind = .capturesParameterWeakly
            case .capturesUnowned:
                kind = .capturesParameterUnowned
            default:
                kind = nil
            }
            guard let kind else { continue }
            result.append(OwnershipEffect(
                kind: kind,
                parameter: parameter.name,
                destination: source.qualifiedName,
                evidence: evidence(
                    location: edge.location,
                    completeness: edge.identityCompleteness,
                    effectCompleteness: edge.lifecycleCompleteness,
                    limitation: edge.identityCompleteness == .conservative ? edge.detail : nil
                )
            ))
        }
        for edge in snapshot.outgoingEdges(from: parameter.id) where edge.kind == .transfersToTask {
            let detached = edge.detail?.contains("detached") == true
            result.append(OwnershipEffect(
                kind: detached ? .transfersToDetachedTask : .transfersToUnstructuredTask,
                parameter: parameter.name,
                destination: snapshot.node(id: edge.destination)?.qualifiedName,
                evidence: evidence(
                    location: edge.location,
                    completeness: edge.identityCompleteness,
                    effectCompleteness: edge.lifecycleCompleteness,
                    limitation: edge.detail
                )
            ))
        }
        return result
    }

    private func evidence(
        location: Location,
        completeness: OwnershipEvidenceCompleteness,
        effectCompleteness: OwnershipEvidenceCompleteness = .exact,
        limitation: String? = nil
    ) -> OwnershipSignatureEvidence {
        OwnershipSignatureEvidence(
            provenance: .syntax,
            location: location,
            identityCompleteness: completeness,
            effectCompleteness: effectCompleteness,
            limitation: limitation
        )
    }

    private func returnType(from signature: String?) -> String? {
        guard let signature, let range = signature.range(of: "->", options: .backwards) else {
            return nil
        }
        let suffix = signature[range.upperBound...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return suffix.isEmpty ? nil : suffix
    }
}
