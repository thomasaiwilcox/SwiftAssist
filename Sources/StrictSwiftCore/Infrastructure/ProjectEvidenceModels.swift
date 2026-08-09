import Foundation

/// The authoritative project surface inspected by an Apple project-evidence
/// producer. Inputs remain files so SwiftAssist can revalidate their bytes.
public enum ProjectEvidenceInputKind: String, Codable, CaseIterable, Sendable {
    case xcodeProject = "xcode-project"
    case packageManifest = "package-manifest"
    case buildSettings = "build-settings"
    case entitlements
    case infoPlist = "info-plist"
    case privacyManifest = "privacy-manifest"
    case assetCatalog = "asset-catalog"
    case stringCatalog = "string-catalog"
    case dataModel = "data-model"
    case validationOutput = "validation-output"
    case other
}

/// One project input whose exact bytes were inspected by the producer.
public struct ProjectEvidenceInput: Codable, Hashable, Sendable {
    public let kind: ProjectEvidenceInputKind
    public let path: String
    public let sha256: String

    public init(kind: ProjectEvidenceInputKind, path: String, sha256: String) {
        self.kind = kind
        self.path = path
        self.sha256 = sha256
    }
}

/// One exact source identity belonging to a resolved target/configuration.
public struct ProjectEvidenceSource: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String

    public init(path: String, sha256: String) {
        self.path = path
        self.sha256 = sha256
    }
}

/// Canonical resolved facts for one target/configuration. Dictionary values
/// that are themselves dictionaries must be flattened by the producer using
/// stable dotted keys. Array order is preserved in the facts hash but policy
/// membership checks use set semantics where Apple treats order as irrelevant.
public struct ProjectTargetFacts: Codable, Hashable, Sendable {
    public let buildSettings: [String: String]
    public let entitlements: [String: ConfigurationValue]
    public let infoPlist: [String: ConfigurationValue]
    public let resources: [String]
    public let privacyAccessedAPITypes: [String]
    public let iCloudContainers: [String]
    public let appGroups: [String]
    public let backgroundModes: [String]
    public let persistence: [String: String]

    public init(
        buildSettings: [String: String] = [:],
        entitlements: [String: ConfigurationValue] = [:],
        infoPlist: [String: ConfigurationValue] = [:],
        resources: [String] = [],
        privacyAccessedAPITypes: [String] = [],
        iCloudContainers: [String] = [],
        appGroups: [String] = [],
        backgroundModes: [String] = [],
        persistence: [String: String] = [:]
    ) {
        self.buildSettings = buildSettings
        self.entitlements = entitlements
        self.infoPlist = infoPlist
        self.resources = resources
        self.privacyAccessedAPITypes = privacyAccessedAPITypes
        self.iCloudContainers = iCloudContainers
        self.appGroups = appGroups
        self.backgroundModes = backgroundModes
        self.persistence = persistence
    }

    public func canonicalSHA256() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256Digest.hexDigest(try encoder.encode(self))
    }
}

/// A completely extracted build target and configuration. `factsSHA256` binds
/// the producer's canonical resolved-facts payload, while `inputs` let
/// SwiftAssist independently reject stale project files and metadata.
public struct ProjectTargetEvidence: Codable, Sendable {
    public let id: String
    public let name: String
    public let productType: String
    public let platform: String
    public let configuration: String
    public let extractionComplete: Bool
    public let factsSHA256: String
    public let facts: ProjectTargetFacts
    public let sources: [ProjectEvidenceSource]
    public let inputs: [ProjectEvidenceInput]

    public init(
        id: String,
        name: String,
        productType: String,
        platform: String,
        configuration: String,
        extractionComplete: Bool,
        factsSHA256: String,
        facts: ProjectTargetFacts,
        sources: [ProjectEvidenceSource],
        inputs: [ProjectEvidenceInput]
    ) {
        self.id = id
        self.name = name
        self.productType = productType
        self.platform = platform
        self.configuration = configuration
        self.extractionComplete = extractionComplete
        self.factsSHA256 = factsSHA256
        self.facts = facts
        self.sources = sources
        self.inputs = inputs
    }
}

/// Declares which completely extracted targets provide evidence for a rule.
public struct ProjectRuleCoverage: Codable, Sendable {
    public let ruleId: String
    public let targetIds: [String]

    public init(ruleId: String, targetIds: [String]) {
        self.ruleId = ruleId
        self.targetIds = targetIds
    }
}

/// The normalized deterministic project fact represented by a finding.
public enum ProjectEvidenceFactKind: String, Codable, CaseIterable, Sendable {
    case targetCapability = "target-capability"
    case privacyMetadata = "privacy-metadata"
    case bundleResource = "bundle-resource"
    case buildConfiguration = "build-configuration"
    case persistenceConfiguration = "persistence-configuration"
    case strictMemorySafety = "strict-memory-safety"

    static func expected(forRuleId ruleId: String) -> ProjectEvidenceFactKind? {
        switch ruleId {
        case "apple-target-capability": return .targetCapability
        case "apple-privacy-metadata": return .privacyMetadata
        case "apple-bundle-resource": return .bundleResource
        case "apple-build-configuration": return .buildConfiguration
        case "apple-persistence-configuration": return .persistenceConfiguration
        case "strict-memory-safety-disabled": return .strictMemorySafety
        default: return nil
        }
    }
}

/// One finding emitted by an authoritative project adapter. The anchor must be
/// a source in the covered target so findings remain suppressible, portable,
/// and attributable without inventing a location in a non-Swift file.
public struct ProjectDiagnosticEvidence: Codable, Sendable {
    public let ruleId: String
    public let targetId: String
    public let factKind: ProjectEvidenceFactKind
    public let checkIdentifier: String
    public let message: String
    public let file: String
    public let line: Int
    public let column: Int
    public let matchedConstruct: String?
    public let supportingContext: [String: String]

    public init(
        ruleId: String,
        targetId: String,
        factKind: ProjectEvidenceFactKind,
        checkIdentifier: String,
        message: String,
        file: String,
        line: Int,
        column: Int,
        matchedConstruct: String? = nil,
        supportingContext: [String: String] = [:]
    ) {
        self.ruleId = ruleId
        self.targetId = targetId
        self.factKind = factKind
        self.checkIdentifier = checkIdentifier
        self.message = message
        self.file = file
        self.line = line
        self.column = column
        self.matchedConstruct = matchedConstruct
        self.supportingContext = supportingContext
    }
}

/// Schema-v2 Apple project-evidence exchange format.
public struct ProjectEvidenceManifest: Codable, Sendable {
    public static let currentSchemaVersion = 2
    public static let formatIdentifier = "strictswift-project-evidence"

    public let schema: Int
    public let format: String
    public let producer: String
    public let targets: [ProjectTargetEvidence]
    public let coverage: [ProjectRuleCoverage]
    public let findings: [ProjectDiagnosticEvidence]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        targets: [ProjectTargetEvidence],
        coverage: [ProjectRuleCoverage],
        findings: [ProjectDiagnosticEvidence]
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.targets = targets
        self.coverage = coverage
        self.findings = findings
    }
}
