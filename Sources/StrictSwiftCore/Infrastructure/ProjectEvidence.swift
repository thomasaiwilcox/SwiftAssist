import Foundation
import Yams

/// The authoritative project surface inspected by an Apple project-evidence
/// producer. Inputs remain files so StrictSwift can revalidate their bytes.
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
/// StrictSwift independently reject stale project files and metadata.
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

public enum ProjectEvidenceError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case invalidJSON(String)
    case unsupportedSchema(Int)
    case invalidFormat(String)
    case invalidManifest(String)
    case factsMismatch(targetId: String, expected: String, actual: String)
    case inputMismatch(path: String, expected: String, actual: String)
    case sourceMismatch(path: String, expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            return "Project evidence could not be read at '\(path)'."
        case .invalidJSON(let detail):
            return "Invalid project evidence JSON: \(detail)"
        case .unsupportedSchema(let schema):
            return "Unsupported project evidence schema \(schema); StrictSwift v2 requires schema 2."
        case .invalidFormat(let format):
            return "Invalid project evidence format '\(format)'; expected '\(ProjectEvidenceManifest.formatIdentifier)'."
        case .invalidManifest(let detail):
            return "Invalid project evidence manifest: \(detail)"
        case .factsMismatch(let targetId, let expected, let actual):
            return "Project evidence facts hash mismatch for target '\(targetId)': expected \(expected), found \(actual)."
        case .inputMismatch(let path, let expected, let actual):
            return "Project evidence input hash mismatch for '\(path)': expected \(expected), found \(actual). Regenerate evidence from the exact project inputs being analyzed."
        case .sourceMismatch(let path, let expected, let actual):
            return "Project evidence source hash mismatch for '\(path)': expected \(expected), found \(actual). Regenerate evidence from the exact sources being analyzed."
        }
    }
}

/// Validated, immutable project evidence for one analysis run.
public struct ProjectEvidenceStore: Sendable {
    private let projectRoot: URL
    private let targetsById: [String: ProjectTargetEvidence]
    private let targetIdsBySourcePath: [String: Set<String>]
    private let coveredTargetIdsByRule: [String: Set<String>]
    private let findingsByRuleAndPath: [String: [String: [ProjectDiagnosticEvidence]]]
    private let anchorPathByTargetId: [String: String]
    public let manifestSHA256: String
    /// Completely validated target/configuration facts exposed read-only for
    /// repository policies such as strict memory safety.
    public let targets: [ProjectTargetEvidence]

    public static func load(
        from url: URL,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        projectEvidenceRuleIds: Set<String>
    ) throws -> ProjectEvidenceStore {
        guard let data = try? Data(contentsOf: url) else {
            throw ProjectEvidenceError.unreadable(url.path)
        }
        try validateJSONShape(data)
        let manifest: ProjectEvidenceManifest
        do {
            manifest = try JSONDecoder().decode(ProjectEvidenceManifest.self, from: data)
        } catch {
            throw ProjectEvidenceError.invalidJSON(error.localizedDescription)
        }
        return try ProjectEvidenceStore(
            manifest: manifest,
            manifestSHA256: SHA256Digest.hexDigest(data),
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            projectEvidenceRuleIds: projectEvidenceRuleIds
        )
    }

    public func covers(ruleId: String, sourceFile: SourceFile) -> Bool {
        let path = relativePath(for: sourceFile.url)
        guard let sourceTargets = targetIdsBySourcePath[path], !sourceTargets.isEmpty,
              let coveredTargets = coveredTargetIdsByRule[ruleId] else {
            return false
        }
        return sourceTargets.isSubset(of: coveredTargets)
    }

    public func fullyCovers(ruleIds: Set<String>, sourceFiles: [SourceFile]) -> Bool {
        !ruleIds.isEmpty && ruleIds.allSatisfy { ruleId in
            !sourceFiles.isEmpty && sourceFiles.allSatisfy {
                covers(ruleId: ruleId, sourceFile: $0)
            }
        }
    }

    public func fullyCovers(ruleSources: [String: [SourceFile]]) -> Bool {
        !ruleSources.isEmpty && ruleSources.allSatisfy { ruleId, sourceFiles in
            !sourceFiles.isEmpty && sourceFiles.allSatisfy {
                covers(ruleId: ruleId, sourceFile: $0)
            }
        }
    }

    public func target(named name: String) -> ProjectTargetEvidence? {
        let matches = targets.filter { $0.name == name }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Returns one validated target name only when project evidence assigns
    /// this exact source hash to exactly one extracted target.
    func recompositionTargetName(for sourceFile: SourceFile) -> String? {
        let path = relativePath(for: sourceFile.url)
        guard let targetIDs = targetIdsBySourcePath[path],
              targetIDs.count == 1,
              let targetID = targetIDs.first,
              let target = targetsById[targetID],
              target.extractionComplete else {
            return nil
        }
        return target.name
    }

    public func violations(
        ruleId: String,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        let path = relativePath(for: sourceFile.url)
        let supplied: [Violation] = findingsByRuleAndPath[ruleId]?[path, default: []].map { finding in
            let target = targetsById[finding.targetId]
            var context = finding.supportingContext
            context["projectEvidenceSHA256"] = manifestSHA256
            context["projectFactKind"] = finding.factKind.rawValue
            context["projectCheckIdentifier"] = finding.checkIdentifier
            context["targetId"] = finding.targetId
            if let target {
                context["targetName"] = target.name
                context["productType"] = target.productType
                context["platform"] = target.platform
                context["buildConfiguration"] = target.configuration
                context["targetFactsSHA256"] = target.factsSHA256
            }
            return Violation(
                ruleId: ruleId,
                category: category,
                severity: severity,
                message: finding.message,
                location: Location(file: sourceFile.url, line: finding.line, column: finding.column),
                evidence: .deterministic,
                provenance: .projectGraph,
                gateable: true,
                matchedConstruct: finding.matchedConstruct,
                supportingContext: context
            )
        } ?? []
        return supplied + policyViolations(
            ruleId: ruleId,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        )
    }

    private init(
        manifest: ProjectEvidenceManifest,
        manifestSHA256: String,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        projectEvidenceRuleIds: Set<String>
    ) throws {
        try Self.validateManifestHeader(manifest)
        let root = projectRoot.standardizedFileURL
        let analyzedByPath = Dictionary(uniqueKeysWithValues: sourceFiles.map {
            (Self.relativePath(for: $0.url, projectRoot: root), $0)
        })
        let targetState = try Self.validateTargets(
            manifest.targets,
            projectRoot: root,
            analyzedByPath: analyzedByPath
        )
        let coverage = try Self.validateCoverage(
            manifest.coverage,
            projectEvidenceRuleIds: projectEvidenceRuleIds,
            targetsById: targetState.targetsById
        )
        let findings = try Self.validateFindings(
            manifest.findings,
            projectEvidenceRuleIds: projectEvidenceRuleIds,
            coveredTargetIdsByRule: coverage,
            targetsById: targetState.targetsById,
            analyzedByPath: analyzedByPath
        )

        self.projectRoot = root
        self.targetsById = targetState.targetsById
        self.targetIdsBySourcePath = targetState.targetIdsBySourcePath
        self.coveredTargetIdsByRule = coverage
        self.findingsByRuleAndPath = findings
        self.anchorPathByTargetId = targetState.anchorPathByTargetId
        self.manifestSHA256 = manifestSHA256
        self.targets = manifest.targets.sorted {
            ($0.name, $0.configuration, $0.id) < ($1.name, $1.configuration, $1.id)
        }
    }

    private static func validateManifestHeader(_ manifest: ProjectEvidenceManifest) throws {
        guard manifest.schema == ProjectEvidenceManifest.currentSchemaVersion else {
            throw ProjectEvidenceError.unsupportedSchema(manifest.schema)
        }
        guard manifest.format == ProjectEvidenceManifest.formatIdentifier else {
            throw ProjectEvidenceError.invalidFormat(manifest.format)
        }
        guard !manifest.producer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProjectEvidenceError.invalidManifest("producer must not be empty")
        }
        let targetIds = manifest.targets.map(\.id)
        guard !targetIds.isEmpty, Set(targetIds).count == targetIds.count else {
            throw ProjectEvidenceError.invalidManifest("target IDs must be non-empty and unique")
        }
    }

    private static func validateTargets(
        _ targets: [ProjectTargetEvidence],
        projectRoot: URL,
        analyzedByPath: [String: SourceFile]
    ) throws -> TargetValidationState {
        let targetsById = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })
        var targetIdsBySourcePath: [String: Set<String>] = [:]
        var anchorPathByTargetId: [String: String] = [:]
        for target in targets {
            try validateTargetIdentityAndFacts(target)
            let sourcePaths = target.sources.map(\.path)
            guard !sourcePaths.isEmpty, Set(sourcePaths).count == sourcePaths.count else {
                throw ProjectEvidenceError.invalidManifest("target '\(target.id)' must contain unique source paths")
            }
            let inputPaths = target.inputs.map(\.path)
            guard !inputPaths.isEmpty, Set(inputPaths).count == inputPaths.count else {
                throw ProjectEvidenceError.invalidManifest("target '\(target.id)' must contain unique project input paths")
            }

            for source in target.sources {
                try validateSource(source, projectRoot: projectRoot, analyzedByPath: analyzedByPath)
                targetIdsBySourcePath[source.path, default: []].insert(target.id)
            }
            anchorPathByTargetId[target.id] = target.sources
                .map(\.path)
                .filter { analyzedByPath[$0] != nil }
                .sorted()
                .first

            for input in target.inputs {
                try validateInput(input, projectRoot: projectRoot)
            }
        }
        return TargetValidationState(
            targetsById: targetsById,
            targetIdsBySourcePath: targetIdsBySourcePath,
            anchorPathByTargetId: anchorPathByTargetId
        )
    }

    private static func validateTargetIdentityAndFacts(_ target: ProjectTargetEvidence) throws {
        guard !target.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !target.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !target.productType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !target.platform.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !target.configuration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProjectEvidenceError.invalidManifest("target identity, product type, platform, and configuration must not be empty")
        }
        guard target.extractionComplete else {
            throw ProjectEvidenceError.invalidManifest("target '\(target.id)' does not attest complete project extraction")
        }
        guard isSHA256(target.factsSHA256) else {
            throw ProjectEvidenceError.invalidManifest("target '\(target.id)' has an invalid factsSHA256")
        }
        let actual = try target.facts.canonicalSHA256()
        guard actual == target.factsSHA256 else {
            throw ProjectEvidenceError.factsMismatch(
                targetId: target.id,
                expected: target.factsSHA256,
                actual: actual
            )
        }
        try validate(facts: target.facts, targetId: target.id)
    }

    private static func validateSource(
        _ source: ProjectEvidenceSource,
        projectRoot: URL,
        analyzedByPath: [String: SourceFile]
    ) throws {
        try validateRelativePath(source.path)
        guard isSHA256(source.sha256) else {
            throw ProjectEvidenceError.invalidManifest("source '\(source.path)' has an invalid SHA-256")
        }
        let sourceURL = try containedURL(for: source.path, projectRoot: projectRoot, kind: "source")
        let actual: String
        if let analyzed = analyzedByPath[source.path] {
            actual = analyzed.contentSHA256
        } else {
            guard let data = try? Data(contentsOf: sourceURL) else {
                throw ProjectEvidenceError.invalidManifest("source '\(source.path)' is unreadable")
            }
            actual = SHA256Digest.hexDigest(data)
        }
        guard actual == source.sha256 else {
            throw ProjectEvidenceError.sourceMismatch(
                path: source.path,
                expected: source.sha256,
                actual: actual
            )
        }
    }

    private static func validateInput(_ input: ProjectEvidenceInput, projectRoot: URL) throws {
        try validateRelativePath(input.path)
        guard isSHA256(input.sha256) else {
            throw ProjectEvidenceError.invalidManifest("input '\(input.path)' has an invalid SHA-256")
        }
        let url = try containedURL(for: input.path, projectRoot: projectRoot, kind: "project input")
        guard let data = try? Data(contentsOf: url) else {
            throw ProjectEvidenceError.invalidManifest("project input '\(input.path)' is unreadable")
        }
        let actual = SHA256Digest.hexDigest(data)
        guard actual == input.sha256 else {
            throw ProjectEvidenceError.inputMismatch(
                path: input.path,
                expected: input.sha256,
                actual: actual
            )
        }
    }

    private static func validateCoverage(
        _ coverageEntries: [ProjectRuleCoverage],
        projectEvidenceRuleIds: Set<String>,
        targetsById: [String: ProjectTargetEvidence]
    ) throws -> [String: Set<String>] {
        let coveredRuleIds = coverageEntries.map(\.ruleId)
        guard Set(coveredRuleIds).count == coveredRuleIds.count else {
            throw ProjectEvidenceError.invalidManifest("coverage rule IDs must be unique")
        }
        var coveredTargetIdsByRule: [String: Set<String>] = [:]
        for coverage in coverageEntries {
            guard projectEvidenceRuleIds.contains(coverage.ruleId) else {
                throw ProjectEvidenceError.invalidManifest("'\(coverage.ruleId)' is not a registered project-evidence rule")
            }
            let ids = Set(coverage.targetIds)
            guard !ids.isEmpty, ids.count == coverage.targetIds.count else {
                throw ProjectEvidenceError.invalidManifest("coverage for '\(coverage.ruleId)' must contain unique target IDs")
            }
            for targetId in ids where targetsById[targetId] == nil {
                throw ProjectEvidenceError.invalidManifest("coverage for '\(coverage.ruleId)' references unknown target '\(targetId)'")
            }
            coveredTargetIdsByRule[coverage.ruleId] = ids
        }
        return coveredTargetIdsByRule
    }

    private static func validateFindings(
        _ findings: [ProjectDiagnosticEvidence],
        projectEvidenceRuleIds: Set<String>,
        coveredTargetIdsByRule: [String: Set<String>],
        targetsById: [String: ProjectTargetEvidence],
        analyzedByPath: [String: SourceFile]
    ) throws -> [String: [String: [ProjectDiagnosticEvidence]]] {
        var findingsByRuleAndPath: [String: [String: [ProjectDiagnosticEvidence]]] = [:]
        for finding in findings {
            guard projectEvidenceRuleIds.contains(finding.ruleId),
                  let coveredTargets = coveredTargetIdsByRule[finding.ruleId],
                  coveredTargets.contains(finding.targetId),
                  let target = targetsById[finding.targetId] else {
                throw ProjectEvidenceError.invalidManifest("finding for '\(finding.ruleId)' is not backed by declared target coverage")
            }
            guard finding.factKind == Self.expectedFactKind(for: finding.ruleId) else {
                throw ProjectEvidenceError.invalidManifest("finding for '\(finding.ruleId)' has incompatible fact kind '\(finding.factKind.rawValue)'")
            }
            try Self.validateRelativePath(finding.file)
            guard target.sources.contains(where: { $0.path == finding.file }) else {
                throw ProjectEvidenceError.invalidManifest("finding source '\(finding.file)' is not part of target '\(finding.targetId)'")
            }
            guard !finding.checkIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !finding.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  finding.line > 0,
                  finding.column > 0 else {
                throw ProjectEvidenceError.invalidManifest("finding check identifiers, messages, and 1-based locations are required")
            }
            if let analyzed = analyzedByPath[finding.file] {
                let lines = analyzed.source().split(separator: "\n", omittingEmptySubsequences: false)
                guard finding.line <= lines.count,
                      finding.column <= lines[finding.line - 1].utf8.count + 1 else {
                    throw ProjectEvidenceError.invalidManifest("finding location for '\(finding.file)' is outside the source file")
                }
            }
            findingsByRuleAndPath[finding.ruleId, default: [:]][finding.file, default: []].append(finding)
        }
        return findingsByRuleAndPath
    }

    private struct TargetValidationState {
        let targetsById: [String: ProjectTargetEvidence]
        let targetIdsBySourcePath: [String: Set<String>]
        let anchorPathByTargetId: [String: String]
    }

    private static func validateJSONShape(_ data: Data) throws {
        try rejectDuplicateJSONKeys(data)
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ProjectEvidenceError.invalidJSON(error.localizedDescription)
        }
        guard let object = raw as? [String: Any] else {
            throw ProjectEvidenceError.invalidManifest("top-level value must be an object")
        }
        guard let schema = object["schema"] as? Int else {
            throw ProjectEvidenceError.invalidManifest("integer schema is required")
        }
        guard schema == ProjectEvidenceManifest.currentSchemaVersion else {
            throw ProjectEvidenceError.unsupportedSchema(schema)
        }
        try rejectUnknownKeys(
            object,
            allowed: ["schema", "format", "producer", "targets", "coverage", "findings"],
            path: "manifest"
        )
        try validateTargetJSONShapes(object["targets"])
        try rejectUnknownKeys(
            inObjectArray: object["coverage"],
            allowed: ["ruleId", "targetIds"],
            path: "coverage"
        )
        try rejectUnknownKeys(
            inObjectArray: object["findings"],
            allowed: [
                "ruleId", "targetId", "factKind", "checkIdentifier",
                "message", "file", "line", "column", "matchedConstruct",
                "supportingContext",
            ],
            path: "findings"
        )
    }

    private static func rejectDuplicateJSONKeys(_ data: Data) throws {
        guard let source = String(data: data, encoding: .utf8) else {
            throw ProjectEvidenceError.invalidJSON("manifest is not valid UTF-8")
        }
        do {
            // JSONDecoder and JSONSerialization silently choose one duplicate.
            // Yams rejects duplicate mapping keys recursively before either runs.
            _ = try Yams.load(yaml: source)
        } catch {
            throw ProjectEvidenceError.invalidJSON(error.localizedDescription)
        }
    }

    private static func validateTargetJSONShapes(_ rawTargets: Any?) throws {
        guard let targets = rawTargets as? [[String: Any]] else { return }
        for (index, target) in targets.enumerated() {
            let path = "targets[\(index)]"
            try rejectUnknownKeys(
                target,
                allowed: [
                    "id", "name", "productType", "platform", "configuration",
                    "extractionComplete", "factsSHA256", "facts", "sources", "inputs",
                ],
                path: path
            )
            try rejectUnknownKeys(
                inObject: target["facts"],
                allowed: [
                    "buildSettings", "entitlements", "infoPlist", "resources",
                    "privacyAccessedAPITypes", "iCloudContainers", "appGroups",
                    "backgroundModes", "persistence",
                ],
                path: "\(path).facts"
            )
            try rejectUnknownKeys(
                inObjectArray: target["sources"],
                allowed: ["path", "sha256"],
                path: "\(path).sources"
            )
            try rejectUnknownKeys(
                inObjectArray: target["inputs"],
                allowed: ["kind", "path", "sha256"],
                path: "\(path).inputs"
            )
        }
    }

    private static func rejectUnknownKeys(
        inObject rawObject: Any?,
        allowed: Set<String>,
        path: String
    ) throws {
        guard let object = rawObject as? [String: Any] else { return }
        try rejectUnknownKeys(object, allowed: allowed, path: path)
    }

    private static func rejectUnknownKeys(
        inObjectArray rawObjects: Any?,
        allowed: Set<String>,
        path: String
    ) throws {
        guard let objects = rawObjects as? [[String: Any]] else { return }
        for (index, object) in objects.enumerated() {
            try rejectUnknownKeys(object, allowed: allowed, path: "\(path)[\(index)]")
        }
    }

    private static func expectedFactKind(for ruleId: String) -> ProjectEvidenceFactKind? {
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

    private func policyViolations(
        ruleId: String,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        let path = relativePath(for: sourceFile.url)
        let targetIds = targetIdsBySourcePath[path, default: []]
            .filter { anchorPathByTargetId[$0] == path }
            .sorted()
        var violations: [Violation] = []
        for targetId in targetIds {
            guard let target = targetsById[targetId] else { continue }
            switch ruleId {
            case "apple-build-configuration":
                violations += exactMapPolicyViolations(
                    option: "requiredBuildSettings",
                    observed: target.facts.buildSettings,
                    noun: "build setting",
                    target: target,
                    sourceFile: sourceFile,
                    category: category,
                    severity: severity,
                    parameters: parameters
                )
            case "apple-target-capability":
                violations += targetCapabilityPolicyViolations(
                    target: target,
                    sourceFile: sourceFile,
                    category: category,
                    severity: severity,
                    parameters: parameters
                )
            case "apple-privacy-metadata":
                violations += privacyPolicyViolations(
                    target: target,
                    sourceFile: sourceFile,
                    category: category,
                    severity: severity,
                    parameters: parameters
                )
            case "apple-bundle-resource":
                violations += setMembershipPolicyViolations(
                    option: "requiredResources",
                    observed: target.facts.resources,
                    noun: "bundled resource",
                    target: target,
                    sourceFile: sourceFile,
                    category: category,
                    severity: severity,
                    parameters: parameters
                )
            case "apple-persistence-configuration":
                violations += exactMapPolicyViolations(
                    option: "requiredPersistenceFacts",
                    observed: target.facts.persistence,
                    noun: "persistence fact",
                    target: target,
                    sourceFile: sourceFile,
                    category: category,
                    severity: severity,
                    parameters: parameters
                )
            default:
                break
            }
        }
        return violations
    }

    private func targetCapabilityPolicyViolations(
        target: ProjectTargetEvidence,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        exactValuePolicyViolations(
            option: "requiredEntitlements",
            observed: target.facts.entitlements,
            noun: "entitlement",
            target: target,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        ) + exactValuePolicyViolations(
            option: "requiredInfoPlistValues",
            observed: target.facts.infoPlist,
            noun: "Info.plist value",
            target: target,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        ) + setMembershipPolicyViolations(
            option: "requiredICloudContainers",
            observed: target.facts.iCloudContainers,
            noun: "iCloud container",
            target: target,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        ) + setMembershipPolicyViolations(
            option: "requiredAppGroups",
            observed: target.facts.appGroups,
            noun: "App Group",
            target: target,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        ) + setMembershipPolicyViolations(
            option: "requiredBackgroundModes",
            observed: target.facts.backgroundModes,
            noun: "background mode",
            target: target,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        )
    }

    private func privacyPolicyViolations(
        target: ProjectTargetEvidence,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        nonEmptyValuePolicyViolations(
            option: "requiredNonEmptyInfoPlistKeys",
            observed: target.facts.infoPlist,
            noun: "privacy purpose key",
            target: target,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        ) + setMembershipPolicyViolations(
            option: "requiredPrivacyAccessedAPITypes",
            observed: target.facts.privacyAccessedAPITypes,
            noun: "privacy accessed-API type",
            target: target,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        )
    }

    private func exactMapPolicyViolations(
        option: String,
        observed: [String: String],
        noun: String,
        target: ProjectTargetEvidence,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        requirements(option, parameters: parameters).compactMap { key, required in
            let actual = observed[key]
            guard actual != required else { return nil }
            return policyViolation(
                ruleId: optionRuleId(option),
                checkIdentifier: option,
                message: "Target '\(target.name)' \(noun) '\(key)' must equal '\(required)' but is '\(actual ?? "<missing>")'.",
                required: required,
                observed: actual,
                target: target,
                sourceFile: sourceFile,
                category: category,
                severity: severity
            )
        }
    }

    private func exactValuePolicyViolations(
        option: String,
        observed: [String: ConfigurationValue],
        noun: String,
        target: ProjectTargetEvidence,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        exactMapPolicyViolations(
            option: option,
            observed: observed.mapValues(\.asString),
            noun: noun,
            target: target,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        )
    }

    private func nonEmptyValuePolicyViolations(
        option: String,
        observed: [String: ConfigurationValue],
        noun: String,
        target: ProjectTargetEvidence,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        stringValues(option, parameters: parameters).compactMap { key in
            let actual = observed[key]?.asString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard actual?.isEmpty != false else { return nil }
            return policyViolation(
                ruleId: optionRuleId(option),
                checkIdentifier: option,
                message: "Target '\(target.name)' requires non-empty \(noun) '\(key)'.",
                required: "non-empty",
                observed: actual,
                target: target,
                sourceFile: sourceFile,
                category: category,
                severity: severity
            )
        }
    }

    private func setMembershipPolicyViolations(
        option: String,
        observed: [String],
        noun: String,
        target: ProjectTargetEvidence,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        let observedSet = Set(observed)
        return stringValues(option, parameters: parameters).compactMap { required in
            guard !observedSet.contains(required) else { return nil }
            return policyViolation(
                ruleId: optionRuleId(option),
                checkIdentifier: option,
                message: "Target '\(target.name)' requires \(noun) '\(required)'.",
                required: required,
                observed: observed.sorted().joined(separator: ","),
                target: target,
                sourceFile: sourceFile,
                category: category,
                severity: severity
            )
        }
    }

    private func policyViolation(
        ruleId: String,
        checkIdentifier: String,
        message: String,
        required: String,
        observed: String?,
        target: ProjectTargetEvidence,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity
    ) -> Violation {
        var context = commonContext(for: target)
        context["projectFactKind"] = Self.expectedFactKind(for: ruleId)?.rawValue ?? "project-policy"
        context["projectCheckIdentifier"] = checkIdentifier
        context["policySource"] = "strictswift-configuration"
        context["requiredValue"] = required
        context["observedValue"] = observed ?? "<missing>"
        return Violation(
            ruleId: ruleId,
            category: category,
            severity: severity,
            message: message,
            location: Location(file: sourceFile.url, line: 1, column: 1),
            evidence: .deterministic,
            provenance: .projectGraph,
            gateable: true,
            matchedConstruct: nil,
            supportingContext: context
        )
    }

    private func commonContext(for target: ProjectTargetEvidence) -> [String: String] {
        [
            "projectEvidenceSHA256": manifestSHA256,
            "targetId": target.id,
            "targetName": target.name,
            "productType": target.productType,
            "platform": target.platform,
            "buildConfiguration": target.configuration,
            "targetFactsSHA256": target.factsSHA256,
        ]
    }

    private func optionRuleId(_ option: String) -> String {
        switch option {
        case "requiredBuildSettings": return "apple-build-configuration"
        case "requiredEntitlements", "requiredInfoPlistValues", "requiredICloudContainers",
             "requiredAppGroups", "requiredBackgroundModes": return "apple-target-capability"
        case "requiredNonEmptyInfoPlistKeys", "requiredPrivacyAccessedAPITypes": return "apple-privacy-metadata"
        case "requiredResources": return "apple-bundle-resource"
        case "requiredPersistenceFacts": return "apple-persistence-configuration"
        default: return ""
        }
    }

    private func requirements(
        _ option: String,
        parameters: [String: ConfigurationValue]
    ) -> [(String, String)] {
        stringValues(option, parameters: parameters).compactMap { value in
            guard let separator = value.firstIndex(of: "=") else { return nil }
            let key = String(value[..<separator]).trimmingCharacters(in: .whitespaces)
            let expected = String(value[value.index(after: separator)...])
                .trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !expected.isEmpty else { return nil }
            return (key, expected)
        }
    }

    private func stringValues(
        _ option: String,
        parameters: [String: ConfigurationValue]
    ) -> [String] {
        parameters[option]?.asArray?.map(\.asString) ?? []
    }

    private static func validate(facts: ProjectTargetFacts, targetId: String) throws {
        let collections: [(String, [String])] = [
            ("resources", facts.resources),
            ("privacyAccessedAPITypes", facts.privacyAccessedAPITypes),
            ("iCloudContainers", facts.iCloudContainers),
            ("appGroups", facts.appGroups),
            ("backgroundModes", facts.backgroundModes),
        ]
        for (name, values) in collections {
            guard values.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  Set(values).count == values.count else {
                throw ProjectEvidenceError.invalidManifest("target '\(targetId)' facts.\(name) must contain unique non-empty values")
            }
        }
    }

    private static func rejectUnknownKeys(
        _ object: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw ProjectEvidenceError.invalidManifest("unknown key '\(path).\(key)'")
        }
    }

    private func relativePath(for file: URL) -> String {
        Self.relativePath(for: file, projectRoot: projectRoot)
    }

    private static func relativePath(for file: URL, projectRoot: URL) -> String {
        let root = projectRoot.standardizedFileURL.path
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(root + "/") else { return path }
        return String(path.dropFirst(root.count + 1))
    }

    private static func validateRelativePath(_ path: String) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ProjectEvidenceError.invalidManifest("paths must be normalized paths relative to the project root: '\(path)'")
        }
    }

    private static func containedURL(
        for path: String,
        projectRoot: URL,
        kind: String
    ) throws -> URL {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = projectRoot.appendingPathComponent(path)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard candidate.path.hasPrefix(root.path + "/") else {
            throw ProjectEvidenceError.invalidManifest(
                "\(kind) path escapes the project root through a symbolic link: '\(path)'"
            )
        }
        return candidate
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
