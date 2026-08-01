import Foundation

public enum RecompositionAssessment: String, Codable, CaseIterable, Sendable {
    case automatic
    case review
    case protected
    case blocked
}

public enum RecompositionTopologyProvenance: String, Codable, CaseIterable, Sendable {
    case explicitTarget = "explicit-target"
    case projectEvidence = "project-evidence"
    case swiftPM = "swiftpm"
    case configured
    case conventional

    public var isAuthoritative: Bool {
        self != .conventional
    }
}

public struct RecompositionSourceRange: Codable, Hashable, Sendable {
    public let startUTF8Offset: Int
    public let endUTF8Offset: Int
    public let startLine: Int
    public let endLine: Int

    public init(
        startUTF8Offset: Int,
        endUTF8Offset: Int,
        startLine: Int,
        endLine: Int
    ) {
        self.startUTF8Offset = startUTF8Offset
        self.endUTF8Offset = endUTF8Offset
        self.startLine = startLine
        self.endLine = endLine
    }
}

public struct RecompositionMember: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let lineCount: Int
    public let target: String
    public let module: String
    public let sourceRole: SourceRole
    public let ranges: [RecompositionSourceRange]

    public init(
        path: String,
        sha256: String,
        lineCount: Int,
        target: String,
        module: String,
        sourceRole: SourceRole,
        ranges: [RecompositionSourceRange]
    ) {
        self.path = path
        self.sha256 = sha256
        self.lineCount = lineCount
        self.target = target
        self.module = module
        self.sourceRole = sourceRole
        self.ranges = ranges
    }
}

/// One source identity from the complete planning input, including files that
/// did not participate in a discovered family. This prevents a saved plan from
/// silently being applied against a different source graph.
public struct RecompositionSourceSnapshot: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let target: String
    public let module: String
    public let sourceRole: SourceRole
    public let topologyProvenance: RecompositionTopologyProvenance

    public init(
        path: String,
        sha256: String,
        target: String,
        module: String,
        sourceRole: SourceRole,
        topologyProvenance: RecompositionTopologyProvenance
    ) {
        self.path = path
        self.sha256 = sha256
        self.target = target
        self.module = module
        self.sourceRole = sourceRole
        self.topologyProvenance = topologyProvenance
    }
}

public struct RecompositionMetrics: Codable, Hashable, Sendable {
    public let sourceFileCountBefore: Int
    public let sourceFileCountAfter: Int
    public let totalLinesBefore: Int
    public let destinationLinesAfter: Int
    public let traversalReduction: Int

    public init(
        sourceFileCountBefore: Int,
        sourceFileCountAfter: Int,
        totalLinesBefore: Int,
        destinationLinesAfter: Int
    ) {
        self.sourceFileCountBefore = sourceFileCountBefore
        self.sourceFileCountAfter = sourceFileCountAfter
        self.totalLinesBefore = totalLinesBefore
        self.destinationLinesAfter = destinationLinesAfter
        self.traversalReduction = max(0, sourceFileCountBefore - sourceFileCountAfter)
    }
}

public enum RecompositionOperationKind: String, Codable, CaseIterable, Sendable {
    case create
    case replace
    case delete
}

/// One content-addressed filesystem operation. `newContent` is included only
/// for create/replace so a saved plan is self-contained and reproducible.
public struct RecompositionOperation: Codable, Hashable, Sendable {
    public let id: String
    public let familyID: String
    public let kind: RecompositionOperationKind
    public let path: String
    public let expectedSHA256: String?
    public let outputSHA256: String?
    public let newContent: String?

    public init(
        id: String,
        familyID: String,
        kind: RecompositionOperationKind,
        path: String,
        expectedSHA256: String? = nil,
        outputSHA256: String? = nil,
        newContent: String? = nil
    ) {
        self.id = id
        self.familyID = familyID
        self.kind = kind
        self.path = path
        self.expectedSHA256 = expectedSHA256
        self.outputSHA256 = outputSHA256
        self.newContent = newContent
    }
}

/// Typed review packet used by `check --format agent`.
public struct RecompositionDecisionPacket: Codable, Hashable, Sendable {
    public let familyID: String
    public let owner: String
    public let target: String
    public let module: String
    public let destination: String
    public let members: [String]
    public let assessment: RecompositionAssessment
    public let evidence: [String]
    public let cautions: [String]
    public let blockers: [String]
    public let metrics: RecompositionMetrics

    public init(
        familyID: String,
        owner: String,
        target: String,
        module: String,
        destination: String,
        members: [String],
        assessment: RecompositionAssessment,
        evidence: [String],
        cautions: [String],
        blockers: [String],
        metrics: RecompositionMetrics
    ) {
        self.familyID = familyID
        self.owner = owner
        self.target = target
        self.module = module
        self.destination = destination
        self.members = members
        self.assessment = assessment
        self.evidence = evidence
        self.cautions = cautions
        self.blockers = blockers
        self.metrics = metrics
    }
}

public struct RecompositionFamily: Codable, Hashable, Sendable {
    public let id: String
    public let owner: String
    public let target: String
    public let module: String
    public let sourceRole: SourceRole
    public let topologyProvenance: RecompositionTopologyProvenance
    public let destination: String
    public let members: [RecompositionMember]
    public let assessment: RecompositionAssessment
    public let evidence: [String]
    public let cautions: [String]
    public let blockers: [String]
    public let metrics: RecompositionMetrics
    public let operationIDs: [String]

    public init(
        id: String,
        owner: String,
        target: String,
        module: String,
        sourceRole: SourceRole,
        topologyProvenance: RecompositionTopologyProvenance,
        destination: String,
        members: [RecompositionMember],
        assessment: RecompositionAssessment,
        evidence: [String],
        cautions: [String],
        blockers: [String],
        metrics: RecompositionMetrics,
        operationIDs: [String]
    ) {
        self.id = id
        self.owner = owner
        self.target = target
        self.module = module
        self.sourceRole = sourceRole
        self.topologyProvenance = topologyProvenance
        self.destination = destination
        self.members = members
        self.assessment = assessment
        self.evidence = evidence
        self.cautions = cautions
        self.blockers = blockers
        self.metrics = metrics
        self.operationIDs = operationIDs
    }

    public var decisionPacket: RecompositionDecisionPacket {
        RecompositionDecisionPacket(
            familyID: id,
            owner: owner,
            target: target,
            module: module,
            destination: destination,
            members: members.map(\.path),
            assessment: assessment,
            evidence: evidence,
            cautions: cautions,
            blockers: blockers,
            metrics: metrics
        )
    }
}

public struct RecompositionPlan: Codable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "strictswift-recomposition-plan"

    public let schema: Int
    public let format: String
    public let toolVersion: String
    public let projectRootSHA256: String
    public let configurationSHA256: String
    public let topologySHA256: String
    public let sourceSnapshotSHA256: String
    public let createdAt: Date
    public let sources: [RecompositionSourceSnapshot]
    public let families: [RecompositionFamily]
    public let operations: [RecompositionOperation]
    public let warnings: [String]

    public init(
        toolVersion: String,
        projectRootSHA256: String,
        configurationSHA256: String,
        topologySHA256: String,
        sourceSnapshotSHA256: String,
        createdAt: Date = Date(),
        sources: [RecompositionSourceSnapshot],
        families: [RecompositionFamily],
        operations: [RecompositionOperation],
        warnings: [String] = []
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.toolVersion = toolVersion
        self.projectRootSHA256 = projectRootSHA256
        self.configurationSHA256 = configurationSHA256
        self.topologySHA256 = topologySHA256
        self.sourceSnapshotSHA256 = sourceSnapshotSHA256
        self.createdAt = createdAt
        self.sources = sources.sorted { $0.path < $1.path }
        self.families = families
        self.operations = operations
        self.warnings = warnings
    }

    public func validateContract() throws {
        guard schema == Self.currentSchema else {
            throw RecompositionError.invalidPlan(
                "unsupported schema \(schema); expected \(Self.currentSchema)"
            )
        }
        guard format == Self.formatIdentifier else {
            throw RecompositionError.invalidPlan(
                "unexpected format '\(format)'"
            )
        }
        let familyIDs = Set(families.map(\.id))
        guard familyIDs.count == families.count else {
            throw RecompositionError.invalidPlan("duplicate family identifiers")
        }
        let operationIDs = Set(operations.map(\.id))
        guard operationIDs.count == operations.count else {
            throw RecompositionError.invalidPlan("duplicate operation identifiers")
        }
        guard operations.allSatisfy({ familyIDs.contains($0.familyID) }) else {
            throw RecompositionError.invalidPlan("operation references an unknown family")
        }
        guard Set(sources.map(\.path)).count == sources.count else {
            throw RecompositionError.invalidPlan("duplicate source snapshot paths")
        }
    }
}

public enum RecompositionCheckStatus: String, Codable, Sendable {
    case passed
    case failed
    case skipped
}

public struct RecompositionVerificationResult: Codable, Sendable {
    public let name: String
    public let status: RecompositionCheckStatus
    public let detail: String
    public let durationSeconds: Double

    public init(
        name: String,
        status: RecompositionCheckStatus,
        detail: String,
        durationSeconds: Double = 0
    ) {
        self.name = name
        self.status = status
        self.detail = detail
        self.durationSeconds = durationSeconds
    }
}

public struct RecompositionCommandRecord: Codable, Sendable {
    public let name: String
    public let phase: String
    public let executable: String
    public let arguments: [String]
    public let exitCode: Int32
    public let outputSHA256: String
    public let durationSeconds: Double

    public init(
        name: String,
        phase: String,
        executable: String,
        arguments: [String],
        exitCode: Int32,
        outputSHA256: String,
        durationSeconds: Double
    ) {
        self.name = name
        self.phase = phase
        self.executable = executable
        self.arguments = arguments
        self.exitCode = exitCode
        self.outputSHA256 = outputSHA256
        self.durationSeconds = durationSeconds
    }
}

public struct RecompositionProofBundle: Codable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "strictswift-recomposition-proof"

    public let schema: Int
    public let format: String
    public let planSHA256: String
    public let selectedFamilyIDs: [String]
    public let approvedReviewFamilyIDs: [String]
    public let approvalProvenance: [String: String]
    public let toolVersions: [String: String]
    public let checks: [RecompositionVerificationResult]
    public let commands: [RecompositionCommandRecord]
    public let beforeSourceSnapshotSHA256: String
    public let afterSourceSnapshotSHA256: String
    public let appliedOperations: [String]
    public let status: RecompositionCheckStatus
    public let completedAt: Date

    public init(
        planSHA256: String,
        selectedFamilyIDs: [String],
        approvedReviewFamilyIDs: [String],
        approvalProvenance: [String: String] = [:],
        toolVersions: [String: String]? = nil,
        checks: [RecompositionVerificationResult],
        commands: [RecompositionCommandRecord] = [],
        beforeSourceSnapshotSHA256: String,
        afterSourceSnapshotSHA256: String,
        appliedOperations: [String],
        status: RecompositionCheckStatus,
        completedAt: Date = Date()
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.planSHA256 = planSHA256
        self.selectedFamilyIDs = selectedFamilyIDs.sorted()
        self.approvedReviewFamilyIDs = approvedReviewFamilyIDs.sorted()
        self.approvalProvenance = approvalProvenance
        self.toolVersions = toolVersions ?? [
            "strictswift": RecompositionEngine.toolVersion,
            "operating-system": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
        self.checks = checks
        self.commands = commands
        self.beforeSourceSnapshotSHA256 = beforeSourceSnapshotSHA256
        self.afterSourceSnapshotSHA256 = afterSourceSnapshotSHA256
        self.appliedOperations = appliedOperations
        self.status = status
        self.completedAt = completedAt
    }
}

public enum RecompositionError: Error, LocalizedError, Equatable {
    case invalidPlan(String)
    case unsafePath(String)
    case staleSource(String)
    case unavailableTopology(String)
    case verificationFailed(String)
    case transactionFailed(String)
    case familyNotFound(String)
    case approvalRequired(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPlan(let detail): return "Invalid recomposition plan: \(detail)"
        case .unsafePath(let path): return "Recomposition path is unsafe: \(path)"
        case .staleSource(let path): return "Recomposition source changed after planning: \(path)"
        case .unavailableTopology(let detail): return "Target topology unavailable: \(detail)"
        case .verificationFailed(let detail): return "Recomposition verification failed: \(detail)"
        case .transactionFailed(let detail): return "Recomposition transaction failed: \(detail)"
        case .familyNotFound(let identifier): return "Unknown recomposition family '\(identifier)'"
        case .approvalRequired(let identifier):
            return "Recomposition family '\(identifier)' requires explicit approval"
        }
    }
}
