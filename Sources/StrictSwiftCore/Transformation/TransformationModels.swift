import Foundation

public enum TransformationClass: String, Codable, CaseIterable, Sendable {
    case equivalent = "T0-equivalent"
    case explicitPolicy = "T1-explicit-policy"
    case constrainedSynthesis = "T2-constrained-synthesis"
    case semanticJudgement = "T3-semantic-judgement"
}

public enum TransformationAssessment: String, Codable, CaseIterable, Sendable {
    case automatic
    case review
    case protected
    case blocked
    case decisionsRequired = "decisions-required"
}

public enum SourceOwnershipMode: String, Codable, CaseIterable, Hashable, Sendable {
    case managed
    case oneShot = "one-shot"
    case inPlace = "in-place"
    case buildGenerated = "build-generated"
}

public enum ChangeContract: String, Codable, CaseIterable, Sendable {
    case equivalent
    case additive
    case migration
    case managedGeneration = "managed-generation"
    case refactor
}

public struct ArchitectureBudgets: Codable, Hashable, Sendable {
    public let maximumFilesCreated: Int
    public let maximumTypesIntroduced: Int
    public let maximumProtocolsIntroduced: Int
    public let maximumGeneratedLines: Int
    public let maximumGeneratedBytes: Int
    public let maximumPublicAPIGrowth: Int

    public init(
        maximumFilesCreated: Int = 4,
        maximumTypesIntroduced: Int = 4,
        maximumProtocolsIntroduced: Int = 1,
        maximumGeneratedLines: Int = 1_500,
        maximumGeneratedBytes: Int = 128_000,
        maximumPublicAPIGrowth: Int = 30
    ) {
        self.maximumFilesCreated = maximumFilesCreated
        self.maximumTypesIntroduced = maximumTypesIntroduced
        self.maximumProtocolsIntroduced = maximumProtocolsIntroduced
        self.maximumGeneratedLines = maximumGeneratedLines
        self.maximumGeneratedBytes = maximumGeneratedBytes
        self.maximumPublicAPIGrowth = maximumPublicAPIGrowth
    }
}

extension ArchitectureBudgets {
    private enum CodingKeys: String, CodingKey {
        case maximumFilesCreated, maximumTypesIntroduced, maximumProtocolsIntroduced
        case maximumGeneratedLines, maximumGeneratedBytes, maximumPublicAPIGrowth
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maximumFilesCreated: try container.decodeIfPresent(Int.self, forKey: .maximumFilesCreated) ?? 4,
            maximumTypesIntroduced: try container.decodeIfPresent(Int.self, forKey: .maximumTypesIntroduced) ?? 4,
            maximumProtocolsIntroduced: try container.decodeIfPresent(Int.self, forKey: .maximumProtocolsIntroduced) ?? 1,
            maximumGeneratedLines: try container.decodeIfPresent(Int.self, forKey: .maximumGeneratedLines) ?? 1_500,
            maximumGeneratedBytes: try container.decodeIfPresent(Int.self, forKey: .maximumGeneratedBytes) ?? 128_000,
            maximumPublicAPIGrowth: try container.decodeIfPresent(Int.self, forKey: .maximumPublicAPIGrowth) ?? 30
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(maximumFilesCreated, forKey: .maximumFilesCreated)
        try container.encode(maximumTypesIntroduced, forKey: .maximumTypesIntroduced)
        try container.encode(maximumProtocolsIntroduced, forKey: .maximumProtocolsIntroduced)
        try container.encode(maximumGeneratedLines, forKey: .maximumGeneratedLines)
        try container.encode(maximumGeneratedBytes, forKey: .maximumGeneratedBytes)
        try container.encode(maximumPublicAPIGrowth, forKey: .maximumPublicAPIGrowth)
    }
}

public struct VerificationContractDescriptor: Codable, Hashable, Sendable {
    public let changeContract: ChangeContract
    public let recipeVerifier: String?
    public let requiresParse: Bool
    public let requiresBuild: Bool
    public let requiresTests: Bool
    public let requiresIdempotence: Bool
    public let requiresManagedDriftCheck: Bool

    public init(
        changeContract: ChangeContract,
        recipeVerifier: String? = nil,
        requiresParse: Bool = true,
        requiresBuild: Bool = true,
        requiresTests: Bool = false,
        requiresIdempotence: Bool = true,
        requiresManagedDriftCheck: Bool = false
    ) {
        self.changeContract = changeContract
        self.recipeVerifier = recipeVerifier
        self.requiresParse = requiresParse
        self.requiresBuild = requiresBuild
        self.requiresTests = requiresTests
        self.requiresIdempotence = requiresIdempotence
        self.requiresManagedDriftCheck = requiresManagedDriftCheck
    }
}

public struct TransformationDescriptor: Codable, Hashable, Sendable {
    public let id: String
    public let version: Int
    public let title: String
    public let summary: String
    public let transformationClass: TransformationClass
    public let requiredPlanningCapabilities: Set<AnalysisCapability>
    public let supportedOwnershipModes: Set<SourceOwnershipMode>
    public let defaultAssessment: TransformationAssessment
    public let supportedSourceRoles: Set<SourceRole>
    public let managedOutputRoots: [String]
    public let intentSchema: TransformationIntentSchemaDescriptor
    public let verificationContract: VerificationContractDescriptor
    public let architectureBudgets: ArchitectureBudgets
    public let intentExample: String
    public let compatibilityAliases: [String]

    public init(
        id: String,
        version: Int,
        title: String,
        summary: String,
        transformationClass: TransformationClass,
        requiredPlanningCapabilities: Set<AnalysisCapability>,
        supportedOwnershipModes: Set<SourceOwnershipMode>,
        defaultAssessment: TransformationAssessment,
        supportedSourceRoles: Set<SourceRole>,
        managedOutputRoots: [String] = [],
        intentSchema: TransformationIntentSchemaDescriptor = .permissive,
        verificationContract: VerificationContractDescriptor,
        architectureBudgets: ArchitectureBudgets = ArchitectureBudgets(),
        intentExample: String,
        compatibilityAliases: [String] = []
    ) {
        self.id = id
        self.version = version
        self.title = title
        self.summary = summary
        self.transformationClass = transformationClass
        self.requiredPlanningCapabilities = requiredPlanningCapabilities
        self.supportedOwnershipModes = supportedOwnershipModes
        self.defaultAssessment = defaultAssessment
        self.supportedSourceRoles = supportedSourceRoles
        self.managedOutputRoots = managedOutputRoots.sorted()
        self.intentSchema = intentSchema
        self.verificationContract = verificationContract
        self.architectureBudgets = architectureBudgets
        self.intentExample = intentExample
        self.compatibilityAliases = compatibilityAliases
    }

    public var versionedID: String { "\(id)@\(version)" }
}

extension TransformationDescriptor {
    private enum CodingKeys: String, CodingKey {
        case id, version, title, summary, transformationClass
        case requiredPlanningCapabilities, supportedOwnershipModes, defaultAssessment
        case supportedSourceRoles, managedOutputRoots, intentSchema, verificationContract, architectureBudgets
        case intentExample, compatibilityAliases
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            version: try container.decode(Int.self, forKey: .version),
            title: try container.decode(String.self, forKey: .title),
            summary: try container.decode(String.self, forKey: .summary),
            transformationClass: try container.decode(TransformationClass.self, forKey: .transformationClass),
            requiredPlanningCapabilities: Set(try container.decode([AnalysisCapability].self, forKey: .requiredPlanningCapabilities)),
            supportedOwnershipModes: Set(try container.decode([SourceOwnershipMode].self, forKey: .supportedOwnershipModes)),
            defaultAssessment: try container.decode(TransformationAssessment.self, forKey: .defaultAssessment),
            supportedSourceRoles: Set(try container.decode([SourceRole].self, forKey: .supportedSourceRoles)),
            managedOutputRoots: try container.decodeIfPresent([String].self, forKey: .managedOutputRoots) ?? [],
            intentSchema: try container.decodeIfPresent(
                TransformationIntentSchemaDescriptor.self,
                forKey: .intentSchema
            ) ?? .permissive,
            verificationContract: try container.decode(VerificationContractDescriptor.self, forKey: .verificationContract),
            architectureBudgets: try container.decode(ArchitectureBudgets.self, forKey: .architectureBudgets),
            intentExample: try container.decode(String.self, forKey: .intentExample),
            compatibilityAliases: try container.decode([String].self, forKey: .compatibilityAliases)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(version, forKey: .version)
        try container.encode(title, forKey: .title)
        try container.encode(summary, forKey: .summary)
        try container.encode(transformationClass, forKey: .transformationClass)
        try container.encode(requiredPlanningCapabilities.sorted { $0.rawValue < $1.rawValue }, forKey: .requiredPlanningCapabilities)
        try container.encode(supportedOwnershipModes.sorted { $0.rawValue < $1.rawValue }, forKey: .supportedOwnershipModes)
        try container.encode(defaultAssessment, forKey: .defaultAssessment)
        try container.encode(supportedSourceRoles.sorted { $0.rawValue < $1.rawValue }, forKey: .supportedSourceRoles)
        try container.encode(managedOutputRoots, forKey: .managedOutputRoots)
        try container.encode(intentSchema, forKey: .intentSchema)
        try container.encode(verificationContract, forKey: .verificationContract)
        try container.encode(architectureBudgets, forKey: .architectureBudgets)
        try container.encode(intentExample, forKey: .intentExample)
        try container.encode(compatibilityAliases.sorted(), forKey: .compatibilityAliases)
    }
}

public struct TransformationDecisionRequest: Codable, Hashable, Sendable {
    public let id: String
    public let prompt: String
    public let allowedValues: [String]
    public let impact: String

    public init(id: String, prompt: String, allowedValues: [String], impact: String) {
        self.id = id
        self.prompt = prompt
        self.allowedValues = allowedValues
        self.impact = impact
    }
}

public struct TransformationApprovalRequirement: Codable, Hashable, Sendable {
    public let id: String
    public let reason: String

    public init(id: String, reason: String) {
        self.id = id
        self.reason = reason
    }
}

public enum TransformationOperationKind: String, Codable, CaseIterable, Sendable {
    case create
    case replace
    case delete
}

public struct TransformationOperation: Codable, Hashable, Sendable {
    public let id: String
    public let kind: TransformationOperationKind
    public let path: String
    public let expectedSHA256: String?
    public let outputSHA256: String?
    public let blobSHA256: String?
    public let affectedSymbols: [String]

    public init(
        id: String,
        kind: TransformationOperationKind,
        path: String,
        expectedSHA256: String?,
        outputSHA256: String?,
        blobSHA256: String?,
        affectedSymbols: [String]
    ) {
        self.id = id
        self.kind = kind
        self.path = path
        self.expectedSHA256 = expectedSHA256
        self.outputSHA256 = outputSHA256
        self.blobSHA256 = blobSHA256
        self.affectedSymbols = affectedSymbols.sorted()
    }
}

public struct TransformationMetrics: Codable, Hashable, Sendable {
    public let filesCreated: Int
    public let filesReplaced: Int
    public let filesDeleted: Int
    public let generatedLines: Int
    public let generatedBytes: Int
    public let typesIntroduced: Int
    public let protocolsIntroduced: Int
    public let intentBytes: Int
    public let mechanicalExpansionRatio: Double

    public init(
        filesCreated: Int,
        filesReplaced: Int,
        filesDeleted: Int,
        generatedLines: Int,
        generatedBytes: Int,
        typesIntroduced: Int,
        protocolsIntroduced: Int,
        intentBytes: Int
    ) {
        self.filesCreated = filesCreated
        self.filesReplaced = filesReplaced
        self.filesDeleted = filesDeleted
        self.generatedLines = generatedLines
        self.generatedBytes = generatedBytes
        self.typesIntroduced = typesIntroduced
        self.protocolsIntroduced = protocolsIntroduced
        self.intentBytes = intentBytes
        self.mechanicalExpansionRatio = intentBytes == 0
            ? 0
            : Double(generatedBytes) / Double(intentBytes)
    }
}

public struct TransformationPlan: Codable, Sendable {
    public static let currentSchema = 2
    public static let formatIdentifier = "swiftassist-transformation-plan"

    public let schema: Int
    public let format: String
    public let toolVersion: String
    public let recipe: String
    public let recipeRegistrySHA256: String
    public let intentID: String
    public let intentSHA256: String
    public let projectRootSHA256: String
    public let sourceSnapshotSHA256: String
    public let topologySHA256: String
    public let createdAt: Date
    public let sources: [WorkspaceSourceIdentity]
    public let assessment: TransformationAssessment
    public let changeContract: ChangeContract
    /// Full recipe verification contract. Optional only when decoding a
    /// schema-1 plan created before contracts were embedded in the artifact.
    public let verificationContract: VerificationContractDescriptor?
    public let ownership: SourceOwnershipMode
    public let operations: [TransformationOperation]
    public let decisions: [TransformationDecisionRequest]
    public let approvals: [TransformationApprovalRequirement]
    public let manualExtensionPoints: [String]
    public let warnings: [String]
    public let blockers: [String]
    public let budgets: ArchitectureBudgets
    public let metrics: TransformationMetrics

    public init(
        toolVersion: String,
        recipe: String,
        recipeRegistrySHA256: String,
        intentID: String,
        intentSHA256: String,
        projectRootSHA256: String,
        sourceSnapshotSHA256: String,
        topologySHA256: String,
        createdAt: Date = Date(timeIntervalSince1970: 0),
        sources: [WorkspaceSourceIdentity],
        assessment: TransformationAssessment,
        changeContract: ChangeContract,
        verificationContract: VerificationContractDescriptor? = nil,
        ownership: SourceOwnershipMode,
        operations: [TransformationOperation],
        decisions: [TransformationDecisionRequest],
        approvals: [TransformationApprovalRequirement],
        manualExtensionPoints: [String],
        warnings: [String],
        blockers: [String],
        budgets: ArchitectureBudgets,
        metrics: TransformationMetrics
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.toolVersion = toolVersion
        self.recipe = recipe
        self.recipeRegistrySHA256 = recipeRegistrySHA256
        self.intentID = intentID
        self.intentSHA256 = intentSHA256
        self.projectRootSHA256 = projectRootSHA256
        self.sourceSnapshotSHA256 = sourceSnapshotSHA256
        self.topologySHA256 = topologySHA256
        self.createdAt = createdAt
        self.sources = sources.sorted { $0.path < $1.path }
        self.assessment = assessment
        self.changeContract = changeContract
        self.verificationContract = verificationContract
        self.ownership = ownership
        self.operations = operations.sorted { $0.id < $1.id }
        self.decisions = decisions.sorted { $0.id < $1.id }
        self.approvals = approvals.sorted { $0.id < $1.id }
        self.manualExtensionPoints = manualExtensionPoints.sorted()
        self.warnings = warnings.sorted()
        self.blockers = blockers.sorted()
        self.budgets = budgets
        self.metrics = metrics
    }

    public func validateContract() throws {
        guard (schema == 1 || schema == Self.currentSchema),
              format == Self.formatIdentifier else {
            throw TransformationError.invalidPlan("unsupported schema or format")
        }
        guard Set(operations.map(\.id)).count == operations.count else {
            throw TransformationError.invalidPlan("duplicate operation IDs")
        }
        guard Set(operations.map(\.path)).count == operations.count else {
            throw TransformationError.invalidPlan("more than one operation targets the same path")
        }
        let planDigests = [
            recipeRegistrySHA256, intentSHA256, projectRootSHA256,
            sourceSnapshotSHA256, topologySHA256,
        ] + sources.map(\.sha256)
        guard planDigests.allSatisfy(SHA256Digest.isCanonicalHexDigest) else {
            throw TransformationError.invalidPlan("plan contains a non-canonical SHA-256 digest")
        }
        for operation in operations {
            guard TransformationIdentifier.isValid(operation.id) else {
                throw TransformationError.invalidPlan("operation ID '\(operation.id)' is invalid")
            }
            try TransformationPathValidator.validate(operation.path)
            guard [operation.expectedSHA256, operation.outputSHA256, operation.blobSHA256]
                .compactMap({ $0 })
                .allSatisfy(SHA256Digest.isCanonicalHexDigest) else {
                throw TransformationError.invalidPlan("operation '\(operation.id)' contains a non-canonical SHA-256 digest")
            }
            switch operation.kind {
            case .create, .replace:
                guard operation.outputSHA256 != nil,
                      operation.blobSHA256 == operation.outputSHA256 else {
                    throw TransformationError.invalidPlan("operation '\(operation.id)' has an invalid blob binding")
                }
            case .delete:
                guard operation.blobSHA256 == nil, operation.outputSHA256 == nil else {
                    throw TransformationError.invalidPlan("delete operation '\(operation.id)' carries output content")
                }
            }
        }
    }
}

public struct TransformationPlanSummary: Encodable, Sendable {
    public let schemaVersion = 1
    public let format = "agent-transformation-plan-summary"
    public let status: TransformationAssessment
    public let planSHA256: String
    public let recipe: String
    public let intentID: String
    public let operationCount: Int
    public let changedFiles: [String]
    public let affectedSymbols: [String]
    public let decisions: [TransformationDecisionRequest]
    public let approvals: [TransformationApprovalRequirement]
    public let manualExtensionPoints: [String]
    public let blockers: [String]
    public let metrics: TransformationMetrics
    public let planArtifact: String
}

public enum TransformationCheckStatus: String, Codable, Sendable {
    case passed
    case failed
    case skipped
}

public struct TransformationCheck: Codable, Hashable, Sendable {
    public let name: String
    public let status: TransformationCheckStatus
    public let detail: String
}

public struct TransformationCommandRecord: Codable, Hashable, Sendable {
    public let argv: [String]
    public let exitCode: Int32
    public let outputSHA256: String
    public let durationSeconds: Double
}

public struct TransformationProofBundle: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let planSHA256: String
    public let recipe: String
    public let intentID: String
    public let approved: [String: String]
    public let checks: [TransformationCheck]
    public let commands: [TransformationCommandRecord]
    public let appliedOperations: [String]
    public let beforeSourceSnapshotSHA256: String
    public let afterSourceSnapshotSHA256: String
    public let status: TransformationCheckStatus
    public let metrics: TransformationMetrics
}

public enum TransformationError: Error, LocalizedError, Equatable {
    case invalidIntent(String)
    case unknownRecipe(String)
    case unsupportedRecipeVersion(String)
    case invalidPlan(String)
    case staleRegistry
    case staleWorkspace
    case missingBlob(String)
    case tamperedBlob(String)
    case unsafePath(String)
    case decisionsRequired([String])
    case approvalRequired([String])
    case blocked([String])
    case verificationFailed(String)
    case transactionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidIntent(let reason): return "Invalid transformation intent: \(reason)"
        case .unknownRecipe(let recipe): return "Unknown transformation recipe '\(recipe)'."
        case .unsupportedRecipeVersion(let recipe): return "Unsupported transformation recipe version '\(recipe)'."
        case .invalidPlan(let reason): return "Invalid transformation plan: \(reason)"
        case .staleRegistry: return "The transformation recipe registry changed after this plan was created."
        case .staleWorkspace: return "The workspace changed after this plan was created; create a fresh plan."
        case .missingBlob(let hash): return "The plan bundle is missing content blob \(hash)."
        case .tamperedBlob(let hash): return "Content blob \(hash) does not match its SHA-256 identity."
        case .unsafePath(let path): return "Transformation path escapes or targets a protected project boundary: \(path)"
        case .decisionsRequired(let ids): return "Transformation decisions are required: \(ids.sorted().joined(separator: ", "))"
        case .approvalRequired(let ids): return "Explicit transformation approval is required: \(ids.sorted().joined(separator: ", "))"
        case .blocked(let reasons): return "Transformation is blocked: \(reasons.joined(separator: "; "))"
        case .verificationFailed(let reason): return "Transformation verification failed: \(reason)"
        case .transactionFailed(let reason): return "Transformation transaction failed: \(reason)"
        }
    }
}

enum TransformationPathValidator {
    static func validate(_ path: String) throws {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("~"),
              standardized != ".",
              !path.split(separator: "/").contains(".."),
              !path.hasPrefix(".git/"),
              path != ".git" else {
            throw TransformationError.unsafePath(path)
        }
    }
}

enum TransformationIdentifier {
    static func isValid(_ value: String) -> Bool {
        guard (1...128).contains(value.utf8.count),
              let first = value.utf8.first,
              let last = value.utf8.last,
              isASCIIAlphanumeric(first),
              isASCIIAlphanumeric(last) else {
            return false
        }
        return value.utf8.allSatisfy {
            isASCIIAlphanumeric($0) || $0 == 45 || $0 == 46 || $0 == 95
        }
    }

    private static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) ||
            (byte >= 65 && byte <= 90) ||
            (byte >= 97 && byte <= 122)
    }
}
