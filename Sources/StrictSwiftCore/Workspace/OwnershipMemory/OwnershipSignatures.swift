import Foundation

public enum OwnershipSignatureProvenance: String, Codable, CaseIterable, Sendable {
    case syntax
    case structuralIndex = "structural-index"
    case semanticIndex = "semantic-index"
    case compilerOwnership = "compiler-ownership"
    case repositoryPolicy = "repository-policy"
}

public enum OwnershipParameterConvention: String, Codable, CaseIterable, Sendable {
    case explicitBorrowing = "explicit-borrowing"
    case explicitConsuming = "explicit-consuming"
    case inoutConvention = "inout"
    case implicitDefault = "implicit-default"
    case unknown
}

public enum OwnershipClosureConvention: String, Codable, CaseIterable, Sendable {
    case nonescaping
    case escaping
    case notClosure = "not-closure"
    case unknown
}

public enum OwnershipResultConvention: String, Codable, CaseIterable, Sendable {
    case owned
    case lifetimeView = "lifetime-view"
    case ordinary
    case unknown
}

public enum OwnershipEffectKind: String, Codable, CaseIterable, Sendable {
    case storesParameter = "stores-parameter"
    case returnsParameter = "returns-parameter"
    case returnsDerivedView = "returns-derived-view"
    case capturesParameterStrongly = "captures-parameter-strongly"
    case capturesParameterWeakly = "captures-parameter-weakly"
    case capturesParameterUnowned = "captures-parameter-unowned"
    case transfersToStructuredTask = "transfers-to-structured-task"
    case transfersToUnstructuredTask = "transfers-to-unstructured-task"
    case transfersToDetachedTask = "transfers-to-detached-task"
    case transfersToActor = "transfers-to-actor"
    case placesInGlobalStorage = "places-in-global-storage"
    case placesInCache = "places-in-cache"
    case crossesObjectiveC = "crosses-objective-c"
    case crossesUnsafeBoundary = "crosses-unsafe-boundary"
    case invokesTerminalOperation = "invokes-terminal-operation"
}

public struct OwnershipSignatureEvidence: Codable, Hashable, Sendable {
    public let provenance: OwnershipSignatureProvenance
    public let location: Location?
    public let identityCompleteness: OwnershipEvidenceCompleteness
    public let effectCompleteness: OwnershipEvidenceCompleteness
    public let supportingArtifactSHA256: [String]
    public let limitation: String?

    public init(
        provenance: OwnershipSignatureProvenance,
        location: Location? = nil,
        identityCompleteness: OwnershipEvidenceCompleteness,
        effectCompleteness: OwnershipEvidenceCompleteness = .unavailable,
        supportingArtifactSHA256: [String] = [],
        limitation: String? = nil
    ) {
        self.provenance = provenance
        self.location = location
        self.identityCompleteness = identityCompleteness
        self.effectCompleteness = effectCompleteness
        self.supportingArtifactSHA256 = supportingArtifactSHA256.sorted()
        self.limitation = limitation
    }
}

public struct OwnershipParameterSignature: Codable, Hashable, Sendable {
    public let name: String
    public let typeName: String?
    public let convention: OwnershipParameterConvention
    public let closureConvention: OwnershipClosureConvention
    public let evidence: OwnershipSignatureEvidence

    public init(
        name: String,
        typeName: String?,
        convention: OwnershipParameterConvention,
        closureConvention: OwnershipClosureConvention,
        evidence: OwnershipSignatureEvidence
    ) {
        self.name = name
        self.typeName = typeName
        self.convention = convention
        self.closureConvention = closureConvention
        self.evidence = evidence
    }
}

public struct OwnershipResultSignature: Codable, Hashable, Sendable {
    public let typeName: String?
    public let convention: OwnershipResultConvention
    public let evidence: OwnershipSignatureEvidence

    public init(
        typeName: String?,
        convention: OwnershipResultConvention,
        evidence: OwnershipSignatureEvidence
    ) {
        self.typeName = typeName
        self.convention = convention
        self.evidence = evidence
    }
}

public struct OwnershipEffect: Codable, Hashable, Sendable {
    public let kind: OwnershipEffectKind
    public let parameter: String?
    public let destination: String?
    public let evidence: OwnershipSignatureEvidence

    public init(
        kind: OwnershipEffectKind,
        parameter: String? = nil,
        destination: String? = nil,
        evidence: OwnershipSignatureEvidence
    ) {
        self.kind = kind
        self.parameter = parameter
        self.destination = destination
        self.evidence = evidence
    }
}

public struct OwnershipSignature: Codable, Hashable, Sendable {
    public let id: String
    public let callableIdentity: OwnershipIdentity
    public let callableQualifiedName: String
    public let declarationSignature: String?
    public let location: Location
    public let parameters: [OwnershipParameterSignature]
    public let result: OwnershipResultSignature
    public let effects: [OwnershipEffect]

    public init(
        id: String,
        callableIdentity: OwnershipIdentity,
        callableQualifiedName: String,
        declarationSignature: String?,
        location: Location,
        parameters: [OwnershipParameterSignature],
        result: OwnershipResultSignature,
        effects: [OwnershipEffect]
    ) {
        self.id = id
        self.callableIdentity = callableIdentity
        self.callableQualifiedName = callableQualifiedName
        self.declarationSignature = declarationSignature
        self.location = location
        self.parameters = parameters.sorted { $0.name < $1.name }
        self.result = result
        self.effects = effects.sorted {
            ($0.kind.rawValue, $0.parameter ?? "", $0.destination ?? "") <
                ($1.kind.rawValue, $1.parameter ?? "", $1.destination ?? "")
        }
    }
}

public enum OwnershipSignatureChangeKind: String, Codable, CaseIterable, Sendable {
    case parameterConvention = "parameter-convention"
    case closureEscape = "closure-escape"
    case resultConvention = "result-convention"
    case effectAdded = "effect-added"
    case effectRemoved = "effect-removed"
}

public struct OwnershipSignatureChange: Codable, Hashable, Sendable {
    public let kind: OwnershipSignatureChangeKind
    public let component: String
    public let before: String?
    public let after: String?
    public let gateable: Bool

    public init(
        kind: OwnershipSignatureChangeKind,
        component: String,
        before: String?,
        after: String?,
        gateable: Bool = false
    ) {
        self.kind = kind
        self.component = component
        self.before = before
        self.after = after
        self.gateable = gateable
    }
}

public struct OwnershipSignatureDiff: Codable, Hashable, Sendable {
    public let callable: String
    public let changes: [OwnershipSignatureChange]

    public init(callable: String, changes: [OwnershipSignatureChange]) {
        self.callable = callable
        self.changes = changes.sorted {
            ($0.kind.rawValue, $0.component, $0.before ?? "", $0.after ?? "") <
                ($1.kind.rawValue, $1.component, $1.before ?? "", $1.after ?? "")
        }
    }

    public static func compare(
        before: OwnershipSignature,
        after: OwnershipSignature
    ) -> OwnershipSignatureDiff {
        var changes: [OwnershipSignatureChange] = []
        let beforeParameters = Dictionary(uniqueKeysWithValues: before.parameters.map { ($0.name, $0) })
        let afterParameters = Dictionary(uniqueKeysWithValues: after.parameters.map { ($0.name, $0) })
        for name in Set(beforeParameters.keys).intersection(afterParameters.keys).sorted() {
            guard let old = beforeParameters[name], let new = afterParameters[name] else { continue }
            if old.convention != new.convention {
                changes.append(OwnershipSignatureChange(
                    kind: .parameterConvention,
                    component: name,
                    before: old.convention.rawValue,
                    after: new.convention.rawValue
                ))
            }
            if old.closureConvention != new.closureConvention {
                changes.append(OwnershipSignatureChange(
                    kind: .closureEscape,
                    component: name,
                    before: old.closureConvention.rawValue,
                    after: new.closureConvention.rawValue
                ))
            }
        }
        if before.result.convention != after.result.convention {
            changes.append(OwnershipSignatureChange(
                kind: .resultConvention,
                component: "result",
                before: before.result.convention.rawValue,
                after: after.result.convention.rawValue
            ))
        }
        let oldEffects = Dictionary(uniqueKeysWithValues: before.effects.map { (effectKey($0), $0) })
        let newEffects = Dictionary(uniqueKeysWithValues: after.effects.map { (effectKey($0), $0) })
        for key in Set(newEffects.keys).subtracting(oldEffects.keys).sorted() {
            guard let effect = newEffects[key] else { continue }
            changes.append(OwnershipSignatureChange(
                kind: .effectAdded,
                component: effect.parameter ?? effect.destination ?? "callable",
                before: nil,
                after: effect.kind.rawValue
            ))
        }
        for key in Set(oldEffects.keys).subtracting(newEffects.keys).sorted() {
            guard let effect = oldEffects[key] else { continue }
            changes.append(OwnershipSignatureChange(
                kind: .effectRemoved,
                component: effect.parameter ?? effect.destination ?? "callable",
                before: effect.kind.rawValue,
                after: nil
            ))
        }
        return OwnershipSignatureDiff(callable: after.callableQualifiedName, changes: changes)
    }

    private static func effectKey(_ effect: OwnershipEffect) -> String {
        [effect.kind.rawValue, effect.parameter ?? "", effect.destination ?? ""]
            .joined(separator: "|")
    }
}
