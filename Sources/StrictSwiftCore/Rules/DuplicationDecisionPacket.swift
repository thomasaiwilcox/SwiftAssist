import Foundation

/// The strongest relationship established between the members of a clone group.
public enum DuplicationClassification: String, Codable, CaseIterable, Sendable {
    case exact
    case renamed
    case structural
    case behavioral
}

public enum DuplicationConfidenceBand: String, Codable, CaseIterable, Sendable {
    case high
    case medium
    case low
}

public enum DuplicationRecommendation: String, Codable, CaseIterable, Sendable {
    case reviewExtraction = "review-extraction"
    case reviewParameterization = "review-parameterization"
    case likelyIntentional = "likely-intentional"
}

public enum DuplicationCodeRole: String, Codable, Sendable {
    case production
    case test
}

/// One complete source region participating in a clone group.
public struct DuplicationRegion: Codable, Hashable, Sendable {
    public let id: String
    public let range: SourceRange
    public let enclosingSymbol: String
    public let module: String
    public let role: DuplicationCodeRole
    public let tokenCount: Int

    public init(
        id: String,
        range: SourceRange,
        enclosingSymbol: String,
        module: String,
        role: DuplicationCodeRole,
        tokenCount: Int
    ) {
        self.id = id
        self.range = range
        self.enclosingSymbol = enclosingSymbol
        self.module = module
        self.role = role
        self.tokenCount = tokenCount
    }
}

/// Independently useful similarity dimensions. A single aggregate score must
/// never be interpreted as proof of behavioral equivalence.
public struct DuplicationSimilarityEvidence: Codable, Hashable, Sendable {
    public let syntax: Double
    public let structure: Double
    public let controlFlow: Double
    public let calls: Double
    public let types: Double?
    public let semanticResolutionCoverage: Double

    public init(
        syntax: Double,
        structure: Double,
        controlFlow: Double,
        calls: Double,
        types: Double?,
        semanticResolutionCoverage: Double
    ) {
        self.syntax = syntax
        self.structure = structure
        self.controlFlow = controlFlow
        self.calls = calls
        self.types = types
        self.semanticResolutionCoverage = semanticResolutionCoverage
    }
}

public struct DuplicationDifference: Codable, Hashable, Sendable {
    public let kind: String
    public let summary: String

    public init(kind: String, summary: String) {
        self.kind = kind
        self.summary = summary
    }
}

/// A review packet designed to let an AI agent decide whether and how to
/// refactor a clone group without presenting a speculative edit as safe.
public struct DuplicationDecisionPacket: Codable, Hashable, Sendable {
    public let groupId: String
    public let classification: DuplicationClassification
    public let confidence: Double
    public let confidenceBand: DuplicationConfidenceBand
    public let evidence: DuplicationSimilarityEvidence
    public let analysisLayersUsed: [FindingProvenance]
    public let regions: [DuplicationRegion]
    public let differences: [DuplicationDifference]
    public let extractionSignals: [String]
    public let cautionSignals: [String]
    public let limitations: [String]
    public let recommendation: DuplicationRecommendation
    public let validationGuidance: [String]

    public init(
        groupId: String,
        classification: DuplicationClassification,
        confidence: Double,
        confidenceBand: DuplicationConfidenceBand,
        evidence: DuplicationSimilarityEvidence,
        analysisLayersUsed: [FindingProvenance],
        regions: [DuplicationRegion],
        differences: [DuplicationDifference],
        extractionSignals: [String],
        cautionSignals: [String],
        limitations: [String],
        recommendation: DuplicationRecommendation,
        validationGuidance: [String]
    ) {
        self.groupId = groupId
        self.classification = classification
        self.confidence = confidence
        self.confidenceBand = confidenceBand
        self.evidence = evidence
        self.analysisLayersUsed = analysisLayersUsed
        self.regions = regions
        self.differences = differences
        self.extractionSignals = extractionSignals
        self.cautionSignals = cautionSignals
        self.limitations = limitations
        self.recommendation = recommendation
        self.validationGuidance = validationGuidance
    }
}
