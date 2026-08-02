import Foundation

public struct ScenarioCanonicalPlanArtifact: Codable, Hashable, Sendable {
    public static let currentSchema = 2
    public static let formatIdentifier = "swiftassist-scenario-plan-expectation"

    public let schema: Int
    public let format: String
    public let recipe: String
    public let recipeRegistrySHA256: String
    public let intentID: String
    public let intentSHA256: String
    public let sourceSnapshotSHA256: String
    public let topologySHA256: String
    public let assessment: TransformationAssessment
    public let changeContract: ChangeContract
    public let ownership: SourceOwnershipMode
    public let operations: [TransformationOperation]
    public let decisions: [TransformationDecisionRequest]
    public let approvals: [TransformationApprovalRequirement]
    public let manualExtensionPoints: [String]
    public let warnings: [String]
    public let blockers: [String]
    public let gaps: [TransformationGap]
    public let budgets: ArchitectureBudgets
    public let metrics: TransformationMetrics

    public init(plan: TransformationPlan) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.recipe = plan.recipe
        self.recipeRegistrySHA256 = plan.recipeRegistrySHA256
        self.intentID = plan.intentID
        self.intentSHA256 = plan.intentSHA256
        self.sourceSnapshotSHA256 = plan.sourceSnapshotSHA256
        self.topologySHA256 = plan.topologySHA256
        self.assessment = plan.assessment
        self.changeContract = plan.changeContract
        self.ownership = plan.ownership
        self.operations = plan.operations.sorted { $0.id < $1.id }
        self.decisions = plan.decisions.sorted { $0.id < $1.id }
        self.approvals = plan.approvals.sorted { $0.id < $1.id }
        self.manualExtensionPoints = plan.manualExtensionPoints.sorted()
        self.warnings = plan.warnings.sorted()
        self.blockers = plan.blockers.sorted()
        self.gaps = plan.gapPackets.sorted { $0.id < $1.id }
        self.budgets = plan.budgets
        self.metrics = plan.metrics
    }

    public var canonicalData: Data {
        Self.encode(self)
    }

    public var sha256: String {
        SHA256Digest.hexDigest(canonicalData)
    }

    private static func encode(_ value: ScenarioCanonicalPlanArtifact) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)) ?? Data()
    }
}

public struct ScenarioCanonicalCheck: Codable, Hashable, Sendable {
    public let name: String
    public let status: TransformationCheckStatus

    public init(name: String, status: TransformationCheckStatus) {
        self.name = name
        self.status = status
    }
}

public struct ScenarioCanonicalCommand: Codable, Hashable, Sendable {
    public let executable: String
    public let exitCode: Int32

    public init(executable: String, exitCode: Int32) {
        self.executable = executable
        self.exitCode = exitCode
    }
}

public struct ScenarioCanonicalApproval: Codable, Hashable, Sendable {
    public let id: String
    public let provenance: String

    public init(id: String, provenance: String) {
        self.id = id
        self.provenance = provenance
    }
}

public struct ScenarioCanonicalProofArtifact: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-scenario-proof-expectation"

    public let schema: Int
    public let format: String
    public let recipe: String
    public let intentID: String
    public let approved: [ScenarioCanonicalApproval]
    public let checks: [ScenarioCanonicalCheck]
    public let commands: [ScenarioCanonicalCommand]
    public let appliedOperations: [String]
    public let beforeSourceSnapshotSHA256: String
    public let afterSourceSnapshotSHA256: String
    public let sourceChanged: Bool
    public let status: TransformationCheckStatus
    public let metrics: TransformationMetrics

    public init(proof: TransformationProofBundle) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.recipe = proof.recipe
        self.intentID = proof.intentID
        self.approved = proof.approved.map {
            ScenarioCanonicalApproval(id: $0.key, provenance: $0.value)
        }.sorted { $0.id < $1.id }
        self.checks = proof.checks.map {
            ScenarioCanonicalCheck(name: $0.name, status: $0.status)
        }
        self.commands = proof.commands.map { command in
            ScenarioCanonicalCommand(
                executable: command.argv.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "",
                exitCode: command.exitCode
            )
        }
        self.appliedOperations = proof.appliedOperations.sorted()
        self.beforeSourceSnapshotSHA256 = proof.beforeSourceSnapshotSHA256
        self.afterSourceSnapshotSHA256 = proof.afterSourceSnapshotSHA256
        self.sourceChanged = proof.beforeSourceSnapshotSHA256 != proof.afterSourceSnapshotSHA256
        self.status = proof.status
        self.metrics = proof.metrics
    }

    public var canonicalData: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data()
    }

    public var sha256: String {
        SHA256Digest.hexDigest(canonicalData)
    }
}

public enum ScenarioFailurePhase: String, Codable, CaseIterable, Sendable {
    case plan
    case apply
    case recovery
}

public struct ScenarioCanonicalErrorArtifact: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-scenario-error-expectation"

    public let schema: Int
    public let format: String
    public let phase: ScenarioFailurePhase
    public let code: String

    public init(phase: ScenarioFailurePhase, code: String) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.phase = phase
        self.code = code
    }

    public init(phase: ScenarioFailurePhase, error: TransformationError) {
        self.init(phase: phase, code: Self.code(for: error))
    }

    public var canonicalData: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data()
    }

    private static func code(for error: TransformationError) -> String {
        switch error {
        case .invalidIntent: "invalid-intent"
        case .unknownRecipe: "unknown-recipe"
        case .unsupportedRecipeVersion: "unsupported-recipe-version"
        case .invalidPlan: "invalid-plan"
        case .staleRegistry: "stale-registry"
        case .staleWorkspace: "stale-workspace"
        case .missingBlob: "missing-blob"
        case .tamperedBlob: "tampered-blob"
        case .unsafePath: "unsafe-path"
        case .decisionsRequired: "decisions-required"
        case .approvalRequired: "approval-required"
        case .blocked: "blocked"
        case .verificationFailed: "verification-failed"
        case .transactionFailed: "transaction-failed"
        }
    }
}
