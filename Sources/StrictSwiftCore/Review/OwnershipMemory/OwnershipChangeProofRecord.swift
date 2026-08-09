import Foundation

public enum OwnershipChangeProofOutcome: String, Codable, Sendable {
    case reviewPassed = "review-passed"
    case applied
}

public enum OwnershipChangeProofError: Error, LocalizedError, Equatable {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let detail): "Invalid ownership-change proof: \(detail)"
        }
    }
}

/// A compact audit envelope. It references, but never replaces or grants the
/// authority of, the memory review and transformation publication proof.
public struct OwnershipChangeProofRecord: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public static let formatIdentifier = "swiftassist-ownership-change-proof"

    public let schema: Int
    public let format: String
    public let intentID: String
    public let contractIDs: [String]
    public let baselinePolicySHA256: String?
    public let candidatePolicySHA256: String
    public let baselineSourceSnapshotSHA256: String
    public let candidateSourceSnapshotSHA256: String
    public let memoryReviewSHA256: String
    public let compilerOwnershipEvidenceSHA256: [String]
    public let runtimeMemoryEvidenceSHA256: [String]
    public let transformationPlanSHA256: String?
    public let transformationProofSHA256: String?
    public let decisionReferences: [String]
    public let limitations: [String]
    public let outcome: OwnershipChangeProofOutcome

    public init(
        intentID: String,
        contractIDs: [String],
        baselinePolicySHA256: String?,
        candidatePolicySHA256: String,
        baselineSourceSnapshotSHA256: String,
        candidateSourceSnapshotSHA256: String,
        memoryReviewSHA256: String,
        compilerOwnershipEvidenceSHA256: [String] = [],
        runtimeMemoryEvidenceSHA256: [String] = [],
        transformationPlanSHA256: String? = nil,
        transformationProofSHA256: String? = nil,
        decisionReferences: [String] = [],
        limitations: [String] = [],
        outcome: OwnershipChangeProofOutcome
    ) throws {
        schema = Self.currentSchemaVersion
        format = Self.formatIdentifier
        self.intentID = intentID
        self.contractIDs = contractIDs.sorted()
        self.baselinePolicySHA256 = baselinePolicySHA256
        self.candidatePolicySHA256 = candidatePolicySHA256
        self.baselineSourceSnapshotSHA256 = baselineSourceSnapshotSHA256
        self.candidateSourceSnapshotSHA256 = candidateSourceSnapshotSHA256
        self.memoryReviewSHA256 = memoryReviewSHA256
        self.compilerOwnershipEvidenceSHA256 = compilerOwnershipEvidenceSHA256.sorted()
        self.runtimeMemoryEvidenceSHA256 = runtimeMemoryEvidenceSHA256.sorted()
        self.transformationPlanSHA256 = transformationPlanSHA256
        self.transformationProofSHA256 = transformationProofSHA256
        self.decisionReferences = decisionReferences.sorted()
        self.limitations = limitations.sorted()
        self.outcome = outcome
        try validate()
    }

    public func validate() throws {
        guard !intentID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OwnershipChangeProofError.invalid("intentID must not be empty")
        }
        guard !contractIDs.isEmpty, Set(contractIDs).count == contractIDs.count else {
            throw OwnershipChangeProofError.invalid("contractIDs must be nonempty and unique")
        }
        let required = [
            candidatePolicySHA256, baselineSourceSnapshotSHA256,
            candidateSourceSnapshotSHA256, memoryReviewSHA256,
        ]
        let optional = [baselinePolicySHA256, transformationPlanSHA256, transformationProofSHA256]
            .compactMap { $0 }
        guard (required + optional + compilerOwnershipEvidenceSHA256 + runtimeMemoryEvidenceSHA256)
            .allSatisfy(Self.isSHA256) else {
            throw OwnershipChangeProofError.invalid("all artifact identities must be lowercase SHA-256 values")
        }
        switch outcome {
        case .reviewPassed:
            break
        case .applied:
            guard transformationPlanSHA256 != nil, transformationProofSHA256 != nil else {
                throw OwnershipChangeProofError.invalid(
                    "an applied record requires transformation plan and proof identities"
                )
            }
        }
    }

    public static func make(
        intentID: String,
        contractIDs: [String],
        report: MemoryReviewReport,
        reportBytes: Data,
        compilerOwnershipEvidenceSHA256: [String] = [],
        runtimeMemoryEvidenceSHA256: [String] = [],
        transformationProofBytes: Data? = nil,
        decisionReferences: [String] = []
    ) throws -> OwnershipChangeProofRecord {
        let proof: TransformationProofBundle?
        if let transformationProofBytes {
            do {
                proof = try JSONDecoder().decode(
                    TransformationProofBundle.self,
                    from: transformationProofBytes
                )
            } catch {
                throw OwnershipChangeProofError.invalid("transformation proof is not valid JSON")
            }
            guard proof?.schemaVersion == 1,
                  proof?.format == "swiftassist-transformation-proof",
                  proof?.status == .passed,
                  proof?.intentID == intentID else {
                throw OwnershipChangeProofError.invalid(
                    "applied records require a passing schema-1 transformation proof for the same intent"
                )
            }
            guard proof?.beforeSourceSnapshotSHA256 == report.baseSourceSnapshotSHA256,
                  proof?.afterSourceSnapshotSHA256 == report.candidateSourceSnapshotSHA256 else {
                throw OwnershipChangeProofError.invalid(
                    "transformation proof source snapshots do not match the memory review"
                )
            }
        } else {
            proof = nil
        }
        guard report.passed else {
            throw OwnershipChangeProofError.invalid("memory review did not pass")
        }
        return try OwnershipChangeProofRecord(
            intentID: intentID,
            contractIDs: contractIDs,
            baselinePolicySHA256: report.baselinePolicy.sourceSHA256,
            candidatePolicySHA256: report.candidatePolicy.sourceSHA256 ?? report.memoryPolicySHA256,
            baselineSourceSnapshotSHA256: report.baseSourceSnapshotSHA256,
            candidateSourceSnapshotSHA256: report.candidateSourceSnapshotSHA256,
            memoryReviewSHA256: SHA256Digest.hexDigest(reportBytes),
            compilerOwnershipEvidenceSHA256: compilerOwnershipEvidenceSHA256,
            runtimeMemoryEvidenceSHA256: runtimeMemoryEvidenceSHA256,
            transformationPlanSHA256: proof?.planSHA256,
            transformationProofSHA256: transformationProofBytes.map(SHA256Digest.hexDigest),
            decisionReferences: decisionReferences,
            limitations: report.limitations,
            outcome: proof == nil ? .reviewPassed : .applied
        )
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { character in
            character.isNumber || ("a"..."f").contains(String(character))
        }
    }
}
