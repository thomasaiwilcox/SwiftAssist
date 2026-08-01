import Foundation

public enum ReviewArtifactIdentity {
    public static func sha256(_ data: Data) -> String { SHA256Digest.hexDigest(data) }
}

public enum ReviewEvaluationClock {
    public static func todayUTC() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}

public enum ReviewEvidenceClass: String, Codable, Sendable {
    case deterministic
    case policyDeterministic = "policy-deterministic"
    case advisory
    case unproven
}

public enum ReviewEvidenceSource: String, Codable, Sendable {
    case workspaceDelta = "workspace-delta"
    case analysisFinding = "analysis-finding"
    case explicitReviewPolicy = "explicit-review-policy"
    case featureSpecification = "feature-specification"
    case transformationProof = "transformation-proof"
    case testExecution = "test-execution"
    case mutationExecution = "mutation-execution"
    case historicalComparison = "historical-comparison"
}

public struct ReviewEvidenceRecord: Codable, Hashable, Sendable {
    public let id: String
    public let source: ReviewEvidenceSource
    public let classification: ReviewEvidenceClass
    public let basis: String
    public let artifactSHA256: String?
    public let paths: [String]
    public let symbols: [String]
}

public struct ReviewProposalReference: Codable, Hashable, Sendable {
    public let document: String
    public let relevantSections: [String]

    public init(
        document: String = "swiftassist-change-quality-governance-proposal-v0.1.md",
        relevantSections: [String]
    ) {
        self.document = document
        self.relevantSections = relevantSections
    }
}

public enum ReviewDeltaKind: String, Codable, Sendable {
    case added
    case removed
    case modified
    case moved
}

public enum ReviewAnalysisSelection: String, Codable, Sendable {
    case analyzed
    case notAnalyzed = "not-analyzed"
}

public struct ReviewContentEntry: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let byteCount: Int

    public init(path: String, sha256: String, byteCount: Int) {
        self.path = path
        self.sha256 = sha256
        self.byteCount = byteCount
    }
}

public struct ReviewFileDelta: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let path: String
    public let previousPath: String?
    public let beforeSHA256: String?
    public let afterSHA256: String?
    public let byteDelta: Int
    public let sourceRole: SourceRole?
    public let target: String?
    public let analysisSelection: ReviewAnalysisSelection
    public let ownership: String

    public init(
        kind: ReviewDeltaKind,
        path: String,
        previousPath: String?,
        beforeSHA256: String?,
        afterSHA256: String?,
        byteDelta: Int,
        sourceRole: SourceRole? = nil,
        target: String? = nil,
        analysisSelection: ReviewAnalysisSelection = .notAnalyzed,
        ownership: String = "unclassified"
    ) {
        self.kind = kind
        self.path = path
        self.previousPath = previousPath
        self.beforeSHA256 = beforeSHA256
        self.afterSHA256 = afterSHA256
        self.byteDelta = byteDelta
        self.sourceRole = sourceRole
        self.target = target
        self.analysisSelection = analysisSelection
        self.ownership = ownership
    }
}

public struct ReviewDeclarationIdentity: Codable, Hashable, Sendable {
    public let qualifiedName: String
    public let kind: SymbolKind
    public let module: String
    public let target: String?
    public let sourceRole: SourceRole
    public let path: String
    public let line: Int
    public let signature: String
    public let accessibility: Accessibility?
    public let attributes: [String]
    public let isAsync: Bool
    public let isThrowing: Bool
    public let returnTypeSpelling: String?
    public let isPublic: Bool
}

public struct ReviewConformanceIdentity: Codable, Hashable, Sendable {
    public let typeName: String
    public let protocolName: String
    public let path: String
    public let line: Int
    public let provenance: FindingProvenance
    public let completeness: ImpactCompleteness
}

public struct ReviewConformanceDelta: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let conformance: ReviewConformanceIdentity
}

public struct ReviewDeclarationDelta: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let before: ReviewDeclarationIdentity?
    public let after: ReviewDeclarationIdentity?
}

public struct ReviewDependencyEdge: Codable, Hashable, Sendable {
    public let sourceModule: String
    public let importedModule: String
    public let path: String
}

public struct ReviewDependencyDelta: Codable, Hashable, Sendable {
    public let kind: ReviewDeltaKind
    public let edge: ReviewDependencyEdge
}

public struct ReviewBudget: Codable, Hashable, Sendable {
    public let maximumNewFiles: Int?
    public let maximumNewDeclarations: Int?
    public let maximumNewProtocols: Int?
    public let maximumPublicSymbols: Int?
    public let maximumNewModuleDependencies: Int?

    public init(
        maximumNewFiles: Int? = nil,
        maximumNewDeclarations: Int? = nil,
        maximumNewProtocols: Int? = nil,
        maximumPublicSymbols: Int? = nil,
        maximumNewModuleDependencies: Int? = nil
    ) {
        self.maximumNewFiles = maximumNewFiles
        self.maximumNewDeclarations = maximumNewDeclarations
        self.maximumNewProtocols = maximumNewProtocols
        self.maximumPublicSymbols = maximumPublicSymbols
        self.maximumNewModuleDependencies = maximumNewModuleDependencies
    }

    enum CodingKeys: String, CodingKey {
        case maximumNewFiles = "maximumAddedSwiftFiles"
        case maximumNewDeclarations = "maximumAddedDeclarations"
        case maximumNewProtocols = "maximumAddedProtocols"
        case maximumPublicSymbols = "maximumSyntaxPublicAPIGrowth"
        case maximumNewModuleDependencies = "maximumAddedImports"
    }

}

public struct ReviewPatternSubject: Codable, Hashable, Sendable {
    public let module: String
    public let nameSuffix: String
}

public struct ReviewPatternExemplar: Codable, Hashable, Sendable {
    public let module: String
    public let symbol: String
}

public struct ReviewPattern: Codable, Hashable, Sendable {
    public let id: String
    public let subjects: [ReviewPatternSubject]
    public let exemplars: [ReviewPatternExemplar]
    public let compare: [String]
}

public struct ReviewException: Codable, Hashable, Sendable {
    public let id: String
    public let check: String
    public let symbols: [String]
    public let rationale: String
    public let approvedBy: String
    public let reviewAfter: String?
}

public struct ReviewTestRunner: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case swiftpm, argv }
    public let id: String
    public let kind: Kind
    public let executable: String?
    public let arguments: [String]?
    public let timeoutSeconds: Int
}

public struct ReviewPolicy: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let format: String
    public let budgets: ReviewBudget?
    public let patterns: [ReviewPattern]
    public let exceptions: [ReviewException]
    public let testRunners: [ReviewTestRunner]
    public let allowNetworkPackageResolution: Bool

    public init(
        schemaVersion: Int = currentSchemaVersion,
        format: String = "swiftassist-review-policy",
        budgets: ReviewBudget? = nil,
        patterns: [ReviewPattern] = [],
        exceptions: [ReviewException] = [],
        testRunners: [ReviewTestRunner] = [],
        allowNetworkPackageResolution: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.format = format
        self.budgets = budgets
        self.patterns = patterns
        self.exceptions = exceptions
        self.testRunners = testRunners
        self.allowNetworkPackageResolution = allowNetworkPackageResolution
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema"
        case format, budgets, patterns, exceptions, testRunners, allowNetworkPackageResolution
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        format = try values.decode(String.self, forKey: .format)
        budgets = try values.decodeIfPresent(ReviewBudget.self, forKey: .budgets)
        patterns = try values.decodeIfPresent([ReviewPattern].self, forKey: .patterns) ?? []
        exceptions = try values.decodeIfPresent([ReviewException].self, forKey: .exceptions) ?? []
        testRunners = try values.decodeIfPresent([ReviewTestRunner].self, forKey: .testRunners) ?? []
        allowNetworkPackageResolution = try values.decodeIfPresent(Bool.self, forKey: .allowNetworkPackageResolution) ?? false
    }
}

public struct FeatureRequirement: Codable, Hashable, Sendable {
    public let id: String
    public let description: String

    public init(id: String, description: String) {
        self.id = id
        self.description = description
    }

    enum CodingKeys: String, CodingKey {
        case id
        case description = "statement"
    }
}

public struct FeatureScope: Codable, Hashable, Sendable {
    public let allowedPaths: [String]
}

public struct FeatureRequiredEvidence: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case testRunner = "test-runner" }
    public let id: String
    public let requirement: String
    public let kind: Kind
    public let runner: String
    public let selector: String
}

public struct FeatureConstraint: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case forbiddenImport = "forbidden-import"
        case maximumPublicSymbols = "maximum-syntax-public-api-growth"
        case requiredEvidence = "required-evidence"
    }

    public let id: String
    public let kind: Kind
    public let paths: [String]?
    public let modules: [String]?
    public let value: String?
    public let maximum: Int?
    public let evidence: String?
}

public struct FeatureSpecification: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let format: String
    public let feature: String
    public let summary: String?
    public let scope: FeatureScope?
    public let requirements: [FeatureRequirement]
    public let constraints: [FeatureConstraint]
    public let requiredEvidence: [FeatureRequiredEvidence]?

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema"
        case format
        case feature = "id"
        case summary, scope, requirements, constraints, requiredEvidence
    }
}

public struct ReviewRequirementResult: Codable, Hashable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case satisfied
        case violated
        case review
        case unproven
        case unassessable
    }

    public let id: String
    public let description: String
    public let outcome: Outcome
    public let evidence: [String]
    public let acceptedEvidence: [ReviewAcceptedEvidence]

    public init(
        id: String, description: String, outcome: Outcome, evidence: [String],
        acceptedEvidence: [ReviewAcceptedEvidence] = []
    ) {
        self.id = id
        self.description = description
        self.outcome = outcome
        self.evidence = evidence
        self.acceptedEvidence = acceptedEvidence
    }
}

public struct ReviewPolicyResult: Codable, Hashable, Sendable {
    public let id: String
    public let classification: ReviewEvidenceClass
    public let passed: Bool
    public let actual: Int?
    public let maximum: Int?
    public let detail: String
}

public struct ReviewFindingLead: Codable, Hashable, Sendable {
    public let stableID: String
    public let ruleID: String
    public let path: String
    public let line: Int
    public let message: String
    public let evidence: EvidenceTier
    public let provenance: FindingProvenance
    public let gateable: Bool
}

public struct ReviewSemanticStatus: Codable, Hashable, Sendable {
    public let requestedMode: SemanticMode
    public let effectiveMode: SemanticMode
    public let configurationSource: String
    public let degradationReason: String?
}

public struct ReviewLineageArtifact: Codable, Hashable, Sendable {
    public let kind: String
    public let path: String
    public let sha256: String
    public let planSHA256: String?
    public let intentID: String
    public let recipe: String
    public let affectedPaths: [String]
    public let affectedSymbols: [String]
    public let verificationStatus: String?
}

public struct ReviewBenchmarkReference: Codable, Sendable {
    public let path: String
    public let sha256: String
    public let run: AgentBenchmarkRun

    public init(path: String, sha256: String, run: AgentBenchmarkRun) {
        self.path = path
        self.sha256 = sha256
        self.run = run
    }
}

public struct ReviewMemberShape: Codable, Hashable, Sendable {
    public let name: String
    public let kind: SymbolKind
    public let argumentLabels: [String]
    public let accessibility: Accessibility
    public let attributes: [String]
    public let isAsync: Bool
    public let isThrowing: Bool
    public let isMutable: Bool
    public let returnTypeSpelling: String?
}

public struct ReviewPatternShape: Codable, Hashable, Sendable {
    public let symbol: String
    public let nominalKind: SymbolKind
    public let module: String
    public let target: String?
    public let accessibility: Accessibility
    public let attributes: [String]
    public let inheritedTypeSpellings: [String]
    public let members: [ReviewMemberShape]
    public let imports: [String]
    public let observationTypes: [String]
    public let syntaxPublicDeclarationCount: Int
}

public struct ReviewPatternComparison: Codable, Hashable, Sendable {
    public let id: String
    public let patternID: String
    public let subject: ReviewPatternShape?
    public let exemplar: ReviewPatternShape?
    public let comparedTraits: [String]
    public let differences: [String]
    public let evidence: ReviewEvidenceClass
    public let completeness: ImpactCompleteness
    public let assessment: String
}

public struct ReviewConceptualOverlapCandidate: Codable, Hashable, Sendable {
    public let id: String
    public let subject: String
    public let candidate: String
    public let sharedMemberShapes: [String]
    public let sharedReferencedConcepts: [String]
    public let sharedConsumers: [String]
    public let relatedTests: [String]
    public let sharedRepresentationFamilies: [String]
    public let declaredExemplarPatterns: [String]
    public let materialDifferences: [String]
    public let completeness: ImpactCompleteness
    public let evidence: ReviewEvidenceClass
}

public struct ReviewMetrics: Codable, Hashable, Sendable {
    public let filesAdded: Int
    public let filesRemoved: Int
    public let filesModified: Int
    public let declarationsAdded: Int
    public let declarationsRemoved: Int
    public let declarationsModified: Int
    public let protocolsAdded: Int
    public let publicSymbolsAdded: Int
    public let publicSymbolsRemoved: Int
    public let syntaxPublicAPIGrowth: Int
    public let dependencyEdgesAdded: Int
    public let productionLineDelta: Int
}

public struct RepositoryHealthMetric: Codable, Hashable, Sendable {
    public let id: String
    public let value: Double
    public let unit: String
    public let sourceScope: String
    public let evidence: ReviewEvidenceClass
    public let provenance: String
    public let completeness: ImpactCompleteness
    public let configurationSHA256: String
    public let registrySHA256: String
    public let snapshotSHA256: String
}

public struct RepositoryHealthReport: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let format: String
    public let proposalReference: ReviewProposalReference
    public let snapshotSHA256: String
    public let scopeIdentitySHA256: String
    public let policySHA256: String
    public let configurationSHA256: String
    public let registrySHA256: String
    public let productionLines: Int
    public let sourceFiles: Int
    public let declarations: Int
    public let publicSymbols: Int
    public let protocols: Int
    public let singleConformerProtocols: Int
    public let dependencyEdges: Int
    public let metrics: [RepositoryHealthMetric]
    public let reviewLeads: [String]
    public let notEstablished: [String]
}

public struct ChangeReviewReport: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let format: String
    public let proposalReference: ReviewProposalReference
    public let toolVersion: String
    public let base: String
    public let candidate: String
    public let evaluationDate: String
    public let baseSnapshotSHA256: String
    public let candidateSnapshotSHA256: String
    public let baseSourceSnapshotSHA256: String
    public let candidateSourceSnapshotSHA256: String
    public let baseTopologySHA256: String
    public let candidateTopologySHA256: String
    public let analysisConfigurationSHA256: String
    public let ruleRegistrySHA256: String
    public let reviewPolicySHA256: String
    public let featureSpecificationSHA256: String?
    public let benchmarkSHA256: [String]
    public let excludedRoots: [String]
    public let files: [ReviewFileDelta]
    public let declarations: [ReviewDeclarationDelta]
    public let conformances: [ReviewConformanceDelta]
    public let dependencies: [ReviewDependencyDelta]
    public let metrics: ReviewMetrics
    public let policyResults: [ReviewPolicyResult]
    public let requirements: [ReviewRequirementResult]
    public let findings: [ReviewFindingLead]
    public let capabilities: [WorkspaceCapabilityStatus]
    public let skippedRules: [SkippedRule]
    public let semanticStatus: ReviewSemanticStatus
    public let evidenceRecords: [ReviewEvidenceRecord]
    public let duplicationPackets: [DuplicationDecisionPacket]
    public let fragmentationPackets: [RecompositionDecisionPacket]
    public let linkedArtifacts: [ReviewLineageArtifact]
    public let linkedBenchmarks: [ReviewBenchmarkReference]
    public let patternComparisons: [ReviewPatternComparison]
    public let conceptualOverlap: [ReviewConceptualOverlapCandidate]
    public let advisoryLeads: [String]
    public let limitations: [String]
    public let health: RepositoryHealthReport
    public let passed: Bool
}

public struct ReviewRequestArtifact: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let format: String
    public let toolVersion: String
    public let base: String
    public let candidate: String
    public let evaluationDate: String
    public let reviewPolicySHA256: String
    public let featureSpecificationSHA256: String?
    public let benchmarkSHA256: [String]
    public let proposalReference: ReviewProposalReference

    public init(
        toolVersion: String,
        base: String,
        candidate: String,
        evaluationDate: String,
        reviewPolicySHA256: String,
        featureSpecificationSHA256: String?,
        benchmarkSHA256: [String] = [],
        proposalReference: ReviewProposalReference
    ) {
        schemaVersion = Self.currentSchemaVersion
        format = "swiftassist-review-request"
        self.toolVersion = toolVersion
        self.base = base
        self.candidate = candidate
        self.evaluationDate = evaluationDate
        self.reviewPolicySHA256 = reviewPolicySHA256
        self.featureSpecificationSHA256 = featureSpecificationSHA256
        self.benchmarkSHA256 = benchmarkSHA256.sorted()
        self.proposalReference = proposalReference
    }
}

public struct RepositoryHealthComparison: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let format: String
    public let proposalReference: ReviewProposalReference
    public let baseline: RepositoryHealthReport
    public let candidate: RepositoryHealthReport
    public let productionLinePercentChange: Double
    public let sourceFilePercentChange: Double
    public let declarationPercentChange: Double
    public let publicSymbolPercentChange: Double
    public let dimensions: [RepositoryHealthDimensionChange]
    public let interpretation: [String]
}

public struct RepositoryHealthDimensionChange: Codable, Hashable, Sendable {
    public let id: String
    public let unit: String
    public let baseline: Double
    public let candidate: Double
    public let absoluteChange: Double
    public let percentChange: Double
}

public struct ReviewMutationOperator: Codable, Hashable, Sendable {
    public let id: String
    public let version: Int
    public let summary: String
    public let supportedShape: String
    public let evidenceClass: ReviewEvidenceClass

    public init(
        id: String, version: Int = 1, summary: String,
        supportedShape: String,
        evidenceClass: ReviewEvidenceClass = .deterministic
    ) {
        self.id = id
        self.version = version
        self.summary = summary
        self.supportedShape = supportedShape
        self.evidenceClass = evidenceClass
    }
}

public enum ReviewMutationOutcome: String, Codable, Sendable {
    case killed
    case survived
    case invalid
    case timedOut = "timed-out"
    case unassessable
}

public enum ReviewExecutionPhase: String, Codable, Sendable {
    case control
    case parse
    case build
    case test
}

public struct ReviewCommandRecord: Codable, Hashable, Sendable {
    public let phase: ReviewExecutionPhase
    public let argv: [String]
    public let argvSHA256: String
    public let exitCode: Int32
    public let timedOut: Bool
    public let durationSeconds: Double
    public let outputSHA256: String
    public let outputExcerpt: String

    public init(
        phase: ReviewExecutionPhase,
        argv: [String],
        exitCode: Int32,
        timedOut: Bool,
        durationSeconds: Double,
        output: String
    ) {
        self.phase = phase
        self.argv = argv
        argvSHA256 = SHA256Digest.hexDigest(argv.joined(separator: "\0"))
        self.exitCode = exitCode
        self.timedOut = timedOut
        self.durationSeconds = durationSeconds
        outputSHA256 = SHA256Digest.hexDigest(output)
        outputExcerpt = String(output.trimmingCharacters(in: .whitespacesAndNewlines).suffix(2_000))
    }
}

public struct ReviewAcceptedEvidence: Codable, Hashable, Sendable {
    public let evidenceID: String
    public let runnerID: String
    public let selector: String
    public let observation: String
    public let command: ReviewCommandRecord
}

public struct ReviewExecutionOutput: Codable, Hashable, Sendable {
    public let sha256: String
    public let content: String
}

public struct ReviewMutationResult: Codable, Hashable, Sendable {
    public let id: String
    public let operatorID: String
    public let path: String
    public let line: Int
    public let original: String
    public let mutation: String
    public let outcome: ReviewMutationOutcome
    public let commands: [ReviewCommandRecord]
    public let detail: String
}

public struct TestChallengeReport: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let format: String
    public let proposalReference: ReviewProposalReference
    public let reviewSnapshotSHA256: String
    public let operatorRegistrySHA256: String
    public let testScopeSHA256: String
    public let baselineTestsPassed: Bool
    public let testMode: String
    public let controlCommands: [ReviewCommandRecord]
    public let requirementEvidence: [ReviewRequirementResult]
    public let mutations: [ReviewMutationResult]
    public let outputs: [ReviewExecutionOutput]
    public let killed: Int
    public let survived: Int
    public let limitations: [String]
    public let passed: Bool
}

public enum ReviewError: Error, LocalizedError {
    case invalidDocument(String)
    case unsupportedSchema(String)
    case baselineUnavailable(String)
    case invalidRequest(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDocument(let detail): return "Invalid review document: \(detail)"
        case .unsupportedSchema(let detail): return "Unsupported review schema: \(detail)"
        case .baselineUnavailable(let detail): return "Review baseline unavailable: \(detail)"
        case .invalidRequest(let detail): return "Invalid review request: \(detail)"
        }
    }
}
