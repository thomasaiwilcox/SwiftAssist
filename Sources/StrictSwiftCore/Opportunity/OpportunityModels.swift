import Foundation

public enum OpportunityDocumentError: Error, LocalizedError, Equatable {
    case invalidDocument(String)
    case unsupportedSchema(String)
    case artifactUnavailable(String)
    case artifactMismatch(String)
    case ledgerConflict(String)
    case staleAssessment
    case unsafePath(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDocument(let detail):
            return "Invalid opportunity document: \(detail)"
        case .unsupportedSchema(let detail):
            return "Unsupported opportunity schema: \(detail)"
        case .artifactUnavailable(let path):
            return "Opportunity artifact is unavailable: \(path)"
        case .artifactMismatch(let detail):
            return "Opportunity artifact binding mismatch: \(detail)"
        case .ledgerConflict(let detail):
            return "Opportunity ledger conflict: \(detail)"
        case .staleAssessment:
            return "The topic observation set changed while the assessment was being written."
        case .unsafePath(let path):
            return "Opportunity path is unsafe or outside its admitted root: \(path)"
        }
    }
}

public enum OpportunityEvidenceOrigin: String, Codable, Hashable, Sendable {
    case engineDerived = "engine-derived"
    case observerSupplied = "observer-supplied"
}

public enum OpportunityGapCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case missingRecipe = "missing-recipe"
    case missingVariant = "missing-variant"
    case nearFitRecipe = "near-fit-recipe"
    case unsupportedRecipeVersion = "unsupported-recipe-version"
    case unsupportedIntentField = "unsupported-intent-field"
    case unsupportedIntentShape = "unsupported-intent-shape"
    case unsupportedSourceShape = "unsupported-source-shape"
    case unsupportedSurface = "unsupported-surface"
    case missingCapability = "missing-capability"
    case missingPlanningCapability = "missing-planning-capability"
    case ambiguousIdentity = "ambiguous-identity"
    case missingRepositoryDeclaration = "missing-repository-declaration"
    case semanticJudgementRequired = "semantic-judgement-required"
    case architectureMismatch = "architecture-mismatch"
    case verificationUnavailable = "verification-unavailable"
    case decisionsRequired = "decisions-required"
    case protectedSource = "protected-source"
    case blockedPlan = "blocked-plan"
    case manualExtension = "manual-extension"
    case verificationFailure = "verification-failure"
    case suspectedRecipeDefect = "suspected-recipe-defect"
    case recipeDefect = "recipe-defect"
    case semanticJudgement = "semantic-judgement"
    case oneOff = "one-off"
    case unknown
}

extension OpportunityGapCategory {
    static func engineDerived(
        gaps: [TransformationGap],
        assessment: TransformationAssessment,
        hasManualExtension: Bool
    ) -> OpportunityGapCategory? {
        let mapped = Set(gaps.map { map($0.category) })
        if mapped.count == 1 { return mapped.first }
        switch assessment {
        case .decisionsRequired: return .decisionsRequired
        case .protected: return .protectedSource
        case .blocked: return .blockedPlan
        case .automatic, .review: return hasManualExtension ? .manualExtension : nil
        }
    }

    private static func map(_ category: TransformationGapCategory) -> OpportunityGapCategory {
        switch category {
        case .missingRecipe: return .missingRecipe
        case .missingVariant: return .missingVariant
        case .unsupportedSurface: return .unsupportedSurface
        case .unsupportedIntentField: return .unsupportedIntentField
        case .missingPlanningCapability: return .missingCapability
        case .missingRepositoryDeclaration: return .missingRepositoryDeclaration
        case .decisionRequired: return .decisionsRequired
        case .ambiguousIdentity: return .ambiguousIdentity
        case .semanticJudgementRequired: return .semanticJudgementRequired
        case .protectedSource: return .protectedSource
        case .manualExtension: return .manualExtension
        case .recipeDefect: return .recipeDefect
        case .unsupportedSourceShape: return .unsupportedSourceShape
        case .architectureBudgetExceeded: return .architectureMismatch
        case .verificationUnavailable: return .verificationUnavailable
        case .blockedPlan: return .blockedPlan
        case .oneOff: return .oneOff
        case .unknown: return .unknown
        }
    }
}

public enum OpportunityInstitutionalDestination: String, Codable, CaseIterable, Hashable, Sendable {
    case recipeEvolution = "recipe-evolution"
    case newRecipe = "new-recipe"
    case newBuiltInRecipe = "new-built-in-recipe"
    case engineeringSkill = "engineering-skill"
    case sharedComponent = "shared-component"
    case analysisRule = "analysis-rule"
    case reviewPolicy = "review-policy"
    case repositoryDeclaration = "repository-declaration"
    case documentation
    case bespoke
    case undecided
}

public struct OpportunityGap: Codable, Hashable, Sendable {
    public let category: OpportunityGapCategory
    public let origin: OpportunityEvidenceOrigin
    public let attemptedRecipe: String?
    public let attemptedRecipeInstalled: Bool?
    public let attemptedRecipeDescriptorSHA256: String?
    public let recipesConsidered: [String]
    public let rationale: String

    public init(
        category: OpportunityGapCategory,
        origin: OpportunityEvidenceOrigin,
        attemptedRecipe: String?,
        attemptedRecipeInstalled: Bool?,
        attemptedRecipeDescriptorSHA256: String?,
        recipesConsidered: [String],
        rationale: String
    ) {
        self.category = category
        self.origin = origin
        self.attemptedRecipe = attemptedRecipe
        self.attemptedRecipeInstalled = attemptedRecipeInstalled
        self.attemptedRecipeDescriptorSHA256 = attemptedRecipeDescriptorSHA256
        self.recipesConsidered = recipesConsidered.sorted()
        self.rationale = rationale
    }
}

public struct OpportunitySuggestions: Codable, Hashable, Sendable {
    public let origin: OpportunityEvidenceOrigin
    public let recurrenceRationale: String?
    public let semanticInputs: [String]
    public let candidateIntentFields: [String]
    public let stableOperations: [String]
    public let verificationIdeas: [String]
    public let refusalIdeas: [String]
    public let possibleDestination: OpportunityInstitutionalDestination

    public init(
        recurrenceRationale: String?,
        semanticInputs: [String],
        candidateIntentFields: [String],
        stableOperations: [String],
        verificationIdeas: [String],
        refusalIdeas: [String],
        possibleDestination: OpportunityInstitutionalDestination
    ) {
        self.origin = .observerSupplied
        self.recurrenceRationale = recurrenceRationale
        self.semanticInputs = semanticInputs.sorted()
        self.candidateIntentFields = candidateIntentFields.sorted()
        self.stableOperations = stableOperations.sorted()
        self.verificationIdeas = verificationIdeas.sorted()
        self.refusalIdeas = refusalIdeas.sorted()
        self.possibleDestination = possibleDestination
    }
}

public struct OpportunityArtifactReference: Codable, Hashable, Sendable {
    public let repositoryRelativePath: String?
    public let contentSHA256: String

    public init(repositoryRelativePath: String?, contentSHA256: String) {
        self.repositoryRelativePath = repositoryRelativePath
        self.contentSHA256 = contentSHA256
    }
}

public struct OpportunityTaskBinding: Codable, Hashable, Sendable {
    public let id: String
    public let specification: OpportunityArtifactReference?

    public init(id: String, specification: OpportunityArtifactReference?) {
        self.id = id
        self.specification = specification
    }
}

public struct OpportunityReviewBinding: Codable, Hashable, Sendable {
    public let artifact: OpportunityArtifactReference
    public let base: String
    public let candidate: String
    public let baseSnapshotSHA256: String
    public let baseSourceSnapshotSHA256: String
    public let baseTopologySHA256: String
    public let candidateSnapshotSHA256: String
    public let candidateSourceSnapshotSHA256: String
    public let candidateTopologySHA256: String
    public let analysisConfigurationSHA256: String
    public let ruleRegistrySHA256: String
    public let reviewPolicySHA256: String
    public let featureSpecificationSHA256: String?
    public let passed: Bool

    public init(
        artifact: OpportunityArtifactReference,
        base: String,
        candidate: String,
        baseSnapshotSHA256: String,
        baseSourceSnapshotSHA256: String,
        baseTopologySHA256: String,
        candidateSnapshotSHA256: String,
        candidateSourceSnapshotSHA256: String,
        candidateTopologySHA256: String,
        analysisConfigurationSHA256: String,
        ruleRegistrySHA256: String,
        reviewPolicySHA256: String,
        featureSpecificationSHA256: String?,
        passed: Bool
    ) {
        self.artifact = artifact
        self.base = base
        self.candidate = candidate
        self.baseSnapshotSHA256 = baseSnapshotSHA256
        self.baseSourceSnapshotSHA256 = baseSourceSnapshotSHA256
        self.baseTopologySHA256 = baseTopologySHA256
        self.candidateSnapshotSHA256 = candidateSnapshotSHA256
        self.candidateSourceSnapshotSHA256 = candidateSourceSnapshotSHA256
        self.candidateTopologySHA256 = candidateTopologySHA256
        self.analysisConfigurationSHA256 = analysisConfigurationSHA256
        self.ruleRegistrySHA256 = ruleRegistrySHA256
        self.reviewPolicySHA256 = reviewPolicySHA256
        self.featureSpecificationSHA256 = featureSpecificationSHA256
        self.passed = passed
    }
}

public enum OpportunityChangeScope: String, Codable, Hashable, Sendable {
    case productChange = "product-change"
    case opportunityGovernanceChange = "opportunity-governance-change"
    case operationalArtifact = "operational-artifact"
}

public struct OpportunityChangedPath: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let path: String
    public let previousPath: String?
    public let beforeSHA256: String?
    public let afterSHA256: String?
    public let byteDelta: Int
    public let sourceRole: SourceRole?
    public let target: String?
    public let scope: OpportunityChangeScope

    public init(delta: ReviewFileDelta, scope: OpportunityChangeScope) {
        self.kind = delta.kind
        self.path = delta.path
        self.previousPath = delta.previousPath
        self.beforeSHA256 = delta.beforeSHA256
        self.afterSHA256 = delta.afterSHA256
        self.byteDelta = delta.byteDelta
        self.sourceRole = delta.sourceRole
        self.target = delta.target
        self.scope = scope
    }
}

public struct OpportunityChangedDeclaration: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let qualifiedName: String
    public let declarationKind: SymbolKind
    public let module: String
    public let target: String?
    public let path: String
    public let line: Int
    public let isPublic: Bool

    public init?(delta: ReviewDeclarationDelta) {
        guard let identity = delta.after ?? delta.before else { return nil }
        self.kind = delta.kind
        self.qualifiedName = identity.qualifiedName
        self.declarationKind = identity.kind
        self.module = identity.module
        self.target = identity.target
        self.path = identity.path
        self.line = identity.line
        self.isPublic = identity.isPublic
    }
}

public struct OpportunityChangeIndex: Codable, Hashable, Sendable {
    public let productPathCount: Int
    public let governancePathCount: Int
    public let operationalArtifactCount: Int
    public let declarationCount: Int
    public let reviewFindingCount: Int
    public let paths: [OpportunityChangedPath]
    public let declarations: [OpportunityChangedDeclaration]
    public let reviewMetrics: ReviewMetrics
    public let overflow: OpportunityArtifactReference?

    public init(
        productPathCount: Int,
        governancePathCount: Int,
        operationalArtifactCount: Int,
        declarationCount: Int,
        reviewFindingCount: Int,
        paths: [OpportunityChangedPath],
        declarations: [OpportunityChangedDeclaration],
        reviewMetrics: ReviewMetrics,
        overflow: OpportunityArtifactReference?
    ) {
        self.productPathCount = productPathCount
        self.governancePathCount = governancePathCount
        self.operationalArtifactCount = operationalArtifactCount
        self.declarationCount = declarationCount
        self.reviewFindingCount = reviewFindingCount
        self.paths = paths.sorted { ($0.path, $0.kind.rawValue) < ($1.path, $1.kind.rawValue) }
        self.declarations = declarations.sorted {
            ($0.path, $0.line, $0.qualifiedName) < ($1.path, $1.line, $1.qualifiedName)
        }
        self.reviewMetrics = reviewMetrics
        self.overflow = overflow
    }
}

public struct OpportunityPlanBinding: Codable, Hashable, Sendable {
    public let artifact: OpportunityArtifactReference
    public let canonicalPlanSHA256: String
    public let recipe: String
    public let intentID: String
    public let intentSHA256: String
    public let recipeRegistrySHA256: String
    public let sourceSnapshotSHA256: String
    public let topologySHA256: String
    public let assessment: TransformationAssessment
    public let operationIDs: [String]
    public let affectedPaths: [String]
    public let affectedSymbols: [String]
    public let decisionIDs: [String]
    public let approvalIDs: [String]
    public let manualExtensionPoints: [String]
    public let blockers: [String]
    /// Typed engine evidence. Optional preserves decoding of observations made
    /// from schema-1 and schema-2 transformation plans.
    public let gaps: [TransformationGap]?
    public let candidateContainsDeclaredOutputs: Bool

    public var gapPackets: [TransformationGap] { gaps ?? [] }
}

public struct OpportunityProofCheck: Codable, Hashable, Sendable {
    public let name: String
    public let status: TransformationCheckStatus
}

public struct OpportunityProofBinding: Codable, Hashable, Sendable {
    public let artifact: OpportunityArtifactReference
    public let planSHA256: String
    public let recipe: String
    public let intentID: String
    public let beforeSourceSnapshotSHA256: String
    public let afterSourceSnapshotSHA256: String
    public let status: TransformationCheckStatus
    public let checks: [OpportunityProofCheck]
    public let commandCount: Int
    public let appliedOperations: [String]
    public let matchesReviewCandidate: Bool
}

public struct RecipeOpportunityObservation: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-opportunity-observation"

    public let schema: Int
    public let format: String
    public let id: String
    public let topic: String
    public let repositoryIdentity: String
    public let toolVersion: String
    public let recordedAt: Date
    public let task: OpportunityTaskBinding?
    public let review: OpportunityReviewBinding
    public let transformationRegistrySHA256: String
    public let scenarioCatalogSHA256: String
    public let gap: OpportunityGap
    public let change: OpportunityChangeIndex
    public let suggestions: OpportunitySuggestions
    public let plan: OpportunityPlanBinding?
    public let proof: OpportunityProofBinding?
    public let supersedesObservationSHA256: [String]

    public init(
        id: String,
        topic: String,
        repositoryIdentity: String,
        toolVersion: String,
        recordedAt: Date,
        task: OpportunityTaskBinding?,
        review: OpportunityReviewBinding,
        transformationRegistrySHA256: String,
        scenarioCatalogSHA256: String,
        gap: OpportunityGap,
        change: OpportunityChangeIndex,
        suggestions: OpportunitySuggestions,
        plan: OpportunityPlanBinding?,
        proof: OpportunityProofBinding?,
        supersedesObservationSHA256: [String]
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.id = id
        self.topic = topic
        self.repositoryIdentity = repositoryIdentity
        self.toolVersion = toolVersion
        self.recordedAt = recordedAt
        self.task = task
        self.review = review
        self.transformationRegistrySHA256 = transformationRegistrySHA256
        self.scenarioCatalogSHA256 = scenarioCatalogSHA256
        self.gap = gap
        self.change = change
        self.suggestions = suggestions
        self.plan = plan
        self.proof = proof
        self.supersedesObservationSHA256 = supersedesObservationSHA256.sorted()
    }
}

public enum OpportunityDisposition: String, Codable, CaseIterable, Hashable, Sendable {
    case recipeEvolution = "recipe-evolution"
    case newRecipe = "new-recipe"
    case newBuiltInRecipe = "new-built-in-recipe"
    case engineeringSkill = "engineering-skill"
    case sharedComponent = "shared-component"
    case analysisRule = "analysis-rule"
    case reviewPolicy = "review-policy"
    case repositoryDeclaration = "repository-declaration"
    case documentation
    case bespoke
    case insufficientEvidence = "insufficient-evidence"
    case rejected
}

public enum AssessmentObservationDisposition: String, Codable, CaseIterable, Hashable, Sendable {
    case supporting
    case negativeRefusal = "negative-refusal"
    case contradictory
    case invalidEvidence = "invalid-evidence"
    case irrelevant
}

public struct AssessmentObservationCoverage: Codable, Hashable, Sendable {
    public let observationSHA256: String
    public let disposition: AssessmentObservationDisposition
    public let rationale: String
}

public struct RecipeOpportunityAssessment: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-opportunity-assessment"

    public let schema: Int
    public let format: String
    public let id: String
    public let version: Int
    public let topic: String
    public let toolVersion: String
    public let createdAt: Date
    public let topicObservationSetSHA256: String
    public let observationCoverage: [AssessmentObservationCoverage]
    public let disposition: OpportunityDisposition
    public let transformationClass: TransformationClass?
    public let ownershipModes: [SourceOwnershipMode]
    public let intentSchema: TransformationIntentSchemaDescriptor?
    public let changeContract: ChangeContract?
    public let architectureBudgets: ArchitectureBudgets?
    public let stableOperations: [String]
    public let variableInputs: [String]
    public let semanticDecisions: [String]
    public let refusalConditions: [String]
    public let verificationRequirements: [String]
    public let selectedExemplarSHA256: [String]
    public let limitations: [String]
    public let supersedesAssessmentSHA256: String?

    public init(
        id: String,
        version: Int,
        topic: String,
        toolVersion: String,
        createdAt: Date,
        topicObservationSetSHA256: String,
        observationCoverage: [AssessmentObservationCoverage],
        disposition: OpportunityDisposition,
        transformationClass: TransformationClass?,
        ownershipModes: [SourceOwnershipMode],
        intentSchema: TransformationIntentSchemaDescriptor?,
        changeContract: ChangeContract?,
        architectureBudgets: ArchitectureBudgets?,
        stableOperations: [String],
        variableInputs: [String],
        semanticDecisions: [String],
        refusalConditions: [String],
        verificationRequirements: [String],
        selectedExemplarSHA256: [String],
        limitations: [String],
        supersedesAssessmentSHA256: String?
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.id = id
        self.version = version
        self.topic = topic
        self.toolVersion = toolVersion
        self.createdAt = createdAt
        self.topicObservationSetSHA256 = topicObservationSetSHA256
        self.observationCoverage = observationCoverage.sorted { $0.observationSHA256 < $1.observationSHA256 }
        self.disposition = disposition
        self.transformationClass = transformationClass
        self.ownershipModes = Array(Set(ownershipModes)).sorted { $0.rawValue < $1.rawValue }
        self.intentSchema = intentSchema
        self.changeContract = changeContract
        self.architectureBudgets = architectureBudgets
        self.stableOperations = stableOperations.sorted()
        self.variableInputs = variableInputs.sorted()
        self.semanticDecisions = semanticDecisions.sorted()
        self.refusalConditions = refusalConditions.sorted()
        self.verificationRequirements = verificationRequirements.sorted()
        self.selectedExemplarSHA256 = selectedExemplarSHA256.sorted()
        self.limitations = limitations.sorted()
        self.supersedesAssessmentSHA256 = supersedesAssessmentSHA256
    }
}

public struct OpportunityObservationSummary: Codable, Hashable, Sendable {
    public let id: String
    public let sha256: String
    public let topic: String
    public let recordedAt: String
    public let category: OpportunityGapCategory
    public let gapOrigin: OpportunityEvidenceOrigin
    public let suggestionOrigin: OpportunityEvidenceOrigin
    public let attemptedRecipe: String?
    public let reviewPassed: Bool
    public let proofStatus: TransformationCheckStatus?
    public let productPathCount: Int
    public let governancePathCount: Int
    public let changedByteDelta: Int
    public let reviewMetrics: ReviewMetrics
    public let supersededHashes: [String]
}

public struct OpportunityAssessmentSummary: Codable, Hashable, Sendable {
    public let id: String
    public let sha256: String
    public let version: Int
    public let topic: String
    public let disposition: OpportunityDisposition
    public let coveredObservationCount: Int
    public let currentObservationCount: Int
    public let usedInCandidateReasoningCount: Int
    public let excludedObservationCount: Int
    public let exclusionRationaleComplete: Bool
    public let dispositionCounts: [String: Int]
    public let newValidObservationCount: Int
    public let outdatedForCurrentTopic: Bool
}

public struct OpportunityTopicReport: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let topic: String
    public let observationSetSHA256: String
    public let firstRecordedAt: String
    public let lastRecordedAt: String
    public let observations: [OpportunityObservationSummary]
    public let assessments: [OpportunityAssessmentSummary]
    public let events: [OpportunityEventSummary]
    public let state: RecipeOpportunityState?
    public let reviewPassedCount: Int
    public let planBackedCount: Int
    public let proofPassedCount: Int
    public let productPathCount: Int
    public let governancePathCount: Int
    public let valueDimensions: OpportunityValueDimensions
    public let categories: [String: Int]
    public let recipeVersions: [String: Int]
    public let planAssessments: [String: Int]
    public let decisionIDs: [String: Int]
    public let blockerText: [String: Int]
    public let manualExtensionPoints: [String: Int]
    public let limitations: [String]
}

public struct OpportunityValueDimensions: Codable, Hashable, Sendable {
    public let filesAdded: Int
    public let filesRemoved: Int
    public let filesModified: Int
    public let declarationsAdded: Int
    public let declarationsRemoved: Int
    public let declarationsModified: Int
    public let publicSymbolsAdded: Int
    public let publicSymbolsRemoved: Int
    public let syntaxPublicAPIGrowth: Int
    public let dependencyEdgesAdded: Int
    public let productionLineDelta: Int
    public let changedByteDelta: Int
}

public struct OpportunityChecklistBinding: Codable, Hashable, Sendable {
    public let assessmentID: String
    public let assessmentVersion: Int
    public let assessmentSHA256: String
    public let topicObservationSetSHA256: String
    public let observationSHA256: [String]
    public let outdatedForCurrentTopic: Bool
}

public struct OpportunityIntentFieldDraft: Codable, Hashable, Sendable {
    public let field: String
    public let source: String
    public let requiredResolution: String
}

public struct OpportunityAuthoringChecklist: Codable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-recipe-authoring-checklist"

    public let schema: Int
    public let format: String
    public let toolVersion: String
    public let authorityNotice: String
    public let binding: OpportunityChecklistBinding
    public let disposition: OpportunityDisposition
    public let transformationClass: TransformationClass
    public let ownershipModes: [SourceOwnershipMode]
    public let intentSchema: TransformationIntentSchemaDescriptor
    public let changeContract: ChangeContract
    public let architectureBudgets: ArchitectureBudgets
    public let descriptorRequirements: [String]
    public let intentSchemaDraft: [OpportunityIntentFieldDraft]
    public let stableOperations: [String]
    public let semanticDecisions: [String]
    public let refusalConditions: [String]
    public let verifierRequirements: [String]
    public let scenarioRequirements: [String]
    public let admissionSteps: [String]
    public let unresolvedAuthoringDecisions: [String]
    public let limitations: [String]

    public init(
        binding: OpportunityChecklistBinding,
        disposition: OpportunityDisposition,
        transformationClass: TransformationClass,
        ownershipModes: [SourceOwnershipMode],
        intentSchema: TransformationIntentSchemaDescriptor,
        changeContract: ChangeContract,
        architectureBudgets: ArchitectureBudgets,
        descriptorRequirements: [String],
        intentSchemaDraft: [OpportunityIntentFieldDraft],
        stableOperations: [String],
        semanticDecisions: [String],
        refusalConditions: [String],
        verifierRequirements: [String],
        scenarioRequirements: [String],
        admissionSteps: [String],
        unresolvedAuthoringDecisions: [String],
        limitations: [String]
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.toolVersion = SwiftAssistVersion.current
        self.authorityNotice = "This read-only checklist grants no recipe, review, or source-writing authority."
        self.binding = binding
        self.disposition = disposition
        self.transformationClass = transformationClass
        self.ownershipModes = ownershipModes.sorted { $0.rawValue < $1.rawValue }
        self.intentSchema = intentSchema
        self.changeContract = changeContract
        self.architectureBudgets = architectureBudgets
        self.descriptorRequirements = descriptorRequirements
        self.intentSchemaDraft = intentSchemaDraft.sorted { ($0.field, $0.source) < ($1.field, $1.source) }
        self.stableOperations = stableOperations.sorted()
        self.semanticDecisions = semanticDecisions.sorted()
        self.refusalConditions = refusalConditions.sorted()
        self.verifierRequirements = verifierRequirements.sorted()
        self.scenarioRequirements = scenarioRequirements
        self.admissionSteps = admissionSteps
        self.unresolvedAuthoringDecisions = unresolvedAuthoringDecisions.sorted()
        self.limitations = limitations.sorted()
    }
}
