import Foundation

public struct MemoryPolicyIdentity: Codable, Hashable, Sendable {
    public let present: Bool
    public let path: String
    public let schemaVersion: Int?
    public let sourceSHA256: String?
    public let normalizedSHA256: String?

    public init(
        present: Bool,
        path: String,
        schemaVersion: Int? = nil,
        sourceSHA256: String? = nil,
        normalizedSHA256: String? = nil
    ) {
        self.present = present
        self.path = path
        self.schemaVersion = schemaVersion
        self.sourceSHA256 = sourceSHA256
        self.normalizedSHA256 = normalizedSHA256
    }
}

public struct OwnershipContractDelta: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let id: String
    public let before: NormalizedOwnershipContract?
    public let after: NormalizedOwnershipContract?
}

public struct OwnershipZoneDelta: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let id: String
    public let before: OwnershipZone?
    public let after: OwnershipZone?
}

public struct OwnershipContractEvaluationDelta: Codable, Hashable, Sendable {
    public let contractID: String
    public let requirement: OwnershipContractRequirementKind
    public let requirementDetail: String
    public let before: OwnershipContractEvaluationStatus?
    public let after: OwnershipContractEvaluationStatus?
}

enum OwnershipReviewDiff {
    static func contracts(
        baseline: OwnershipContractRegistry,
        candidate: OwnershipContractRegistry
    ) -> [OwnershipContractDelta] {
        let old = Dictionary(uniqueKeysWithValues: baseline.contracts.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.contracts.map { ($0.id, $0) })
        return Set(old.keys).union(new.keys).sorted().compactMap { id in
            switch (old[id], new[id]) {
            case (.none, .some(let after)):
                OwnershipContractDelta(kind: .added, id: id, before: nil, after: after)
            case (.some(let before), .none):
                OwnershipContractDelta(kind: .removed, id: id, before: before, after: nil)
            case (.some(let before), .some(let after)) where before != after:
                OwnershipContractDelta(kind: .modified, id: id, before: before, after: after)
            default:
                nil
            }
        }
    }

    static func zones(
        baseline: OwnershipContractRegistry,
        candidate: OwnershipContractRegistry
    ) -> [OwnershipZoneDelta] {
        let old = Dictionary(uniqueKeysWithValues: baseline.zones.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.zones.map { ($0.id, $0) })
        return Set(old.keys).union(new.keys).sorted().compactMap { id in
            switch (old[id], new[id]) {
            case (.none, .some(let after)):
                OwnershipZoneDelta(kind: .added, id: id, before: nil, after: after)
            case (.some(let before), .none):
                OwnershipZoneDelta(kind: .removed, id: id, before: before, after: nil)
            case (.some(let before), .some(let after)) where before != after:
                OwnershipZoneDelta(kind: .modified, id: id, before: before, after: after)
            default:
                nil
            }
        }
    }

    static func evaluations(
        baseline: [OwnershipContractEvaluation],
        candidate: [OwnershipContractEvaluation]
    ) -> [OwnershipContractEvaluationDelta] {
        func key(_ value: OwnershipContractEvaluation) -> String {
            [value.contractID, value.requirement.rawValue, value.requirementDetail]
                .joined(separator: "|")
        }
        let old = Dictionary(uniqueKeysWithValues: baseline.map { (key($0), $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.map { (key($0), $0) })
        return Set(old.keys).union(new.keys).sorted().compactMap { key in
            let before = old[key]
            let after = new[key]
            guard before?.status != after?.status else { return nil }
            let value = after ?? before
            return value.map {
                OwnershipContractEvaluationDelta(
                    contractID: $0.contractID,
                    requirement: $0.requirement,
                    requirementDetail: $0.requirementDetail,
                    before: before?.status,
                    after: after?.status
                )
            }
        }
    }

    static func signatures(
        baseline: [OwnershipSignature],
        candidate: [OwnershipSignature]
    ) -> [OwnershipSignatureDiff] {
        let old = Dictionary(grouping: baseline, by: \.callableQualifiedName)
        let new = Dictionary(grouping: candidate, by: \.callableQualifiedName)
        var results: [OwnershipSignatureDiff] = []
        for callable in Set(old.keys).intersection(new.keys).sorted() {
            guard let before = old[callable], let after = new[callable] else { continue }
            if before.count == 1, after.count == 1 {
                let diff = OwnershipSignatureDiff.compare(before: before[0], after: after[0])
                if !diff.changes.isEmpty { results.append(diff) }
                continue
            }
            let beforeByShape = Dictionary(grouping: before, by: { signatureShape($0) })
            let afterByShape = Dictionary(grouping: after, by: { signatureShape($0) })
            for shape in Set(beforeByShape.keys).intersection(afterByShape.keys).sorted() {
                guard beforeByShape[shape]?.count == 1, afterByShape[shape]?.count == 1,
                      let oldValue = beforeByShape[shape]?.first,
                      let newValue = afterByShape[shape]?.first else { continue }
                let diff = OwnershipSignatureDiff.compare(before: oldValue, after: newValue)
                if !diff.changes.isEmpty { results.append(diff) }
            }
        }
        return results.sorted { $0.callable < $1.callable }
    }

    private static func signatureShape(_ signature: OwnershipSignature) -> String {
        let parameters = signature.parameters.map { parameter in
            (parameter.typeName ?? "")
                .replacingOccurrences(of: "borrowing ", with: "")
                .replacingOccurrences(of: "consuming ", with: "")
                .replacingOccurrences(of: "@escaping ", with: "")
        }
        return parameters.joined(separator: "|")
    }
}
