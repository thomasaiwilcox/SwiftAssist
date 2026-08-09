import Foundation
import CoreFoundation
import Yams

/// A schema-v2 recipe for turning already-exported Apple build artifacts into
/// project evidence. StrictSwift deliberately does not invoke Xcode or SwiftPM.
public struct ProjectEvidenceGenerationSpec: Codable, Sendable {
    public static let currentSchemaVersion = 2
    public static let formatIdentifier = "strictswift-project-evidence-spec"

    public let schema: Int
    public let format: String
    public let producer: String
    public let targets: [ProjectEvidenceGenerationTarget]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        targets: [ProjectEvidenceGenerationTarget]
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.targets = targets
    }
}

/// Exported files for one concrete target/configuration. A rule can be listed
/// in `coveredRuleIds` only when all authoritative artifacts for that fact
/// family are present; omission makes StrictSwift abstain rather than infer.
public struct ProjectEvidenceGenerationTarget: Codable, Sendable {
    public let id: String
    public let name: String
    public let productType: String
    public let platform: String
    public let configuration: String
    public let sources: [String]
    public let coveredRuleIds: [String]
    public let buildSettings: String?
    public let entitlements: String?
    public let infoPlist: String?
    public let privacyManifest: String?
    public let resources: String?
    public let persistence: String?
    public let additionalInputs: [ProjectEvidenceGenerationInput]?

    public init(
        id: String,
        name: String,
        productType: String,
        platform: String,
        configuration: String,
        sources: [String],
        coveredRuleIds: [String],
        buildSettings: String? = nil,
        entitlements: String? = nil,
        infoPlist: String? = nil,
        privacyManifest: String? = nil,
        resources: String? = nil,
        persistence: String? = nil,
        additionalInputs: [ProjectEvidenceGenerationInput]? = nil
    ) {
        self.id = id
        self.name = name
        self.productType = productType
        self.platform = platform
        self.configuration = configuration
        self.sources = sources
        self.coveredRuleIds = coveredRuleIds
        self.buildSettings = buildSettings
        self.entitlements = entitlements
        self.infoPlist = infoPlist
        self.privacyManifest = privacyManifest
        self.resources = resources
        self.persistence = persistence
        self.additionalInputs = additionalInputs
    }
}

public struct ProjectEvidenceGenerationInput: Codable, Sendable {
    public let kind: ProjectEvidenceInputKind
    public let path: String

    public init(kind: ProjectEvidenceInputKind, path: String) {
        self.kind = kind
        self.path = path
    }
}

public enum EvidenceProductionError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case invalidSpec(String)
    case unsupportedSchema(Int)
    case invalidFormat(String)
    case invalidArtifact(path: String, detail: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            return "Evidence input could not be read at '\(path)'."
        case .invalidSpec(let detail):
            return "Invalid evidence generation spec: \(detail)"
        case .unsupportedSchema(let schema):
            return "Unsupported evidence generation schema \(schema) for this evidence format."
        case .invalidFormat(let format):
            return "Invalid evidence generation format '\(format)'."
        case .invalidArtifact(let path, let detail):
            return "Invalid exported evidence artifact '\(path)': \(detail)"
        }
    }
}

public enum ProjectEvidenceProducer {
    private static let specKeys: Set<String> = ["schema", "format", "producer", "targets"]
    private static let targetKeys: Set<String> = [
        "id", "name", "productType", "platform", "configuration",
        "sources", "coveredRuleIds", "buildSettings", "entitlements",
        "infoPlist", "privacyManifest", "resources", "persistence",
        "additionalInputs",
    ]
    private static let additionalInputKeys: Set<String> = ["kind", "path"]

    private static let projectRuleIds: Set<String> = [
        "apple-build-configuration",
        "apple-bundle-resource",
        "apple-persistence-configuration",
        "apple-privacy-metadata",
        "apple-target-capability",
    ]

    public static func loadSpec(from url: URL) throws -> ProjectEvidenceGenerationSpec {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceGenerationSpec
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw EvidenceProductionError.invalidSpec("spec exceeds 16 MiB")
        } catch {
            throw EvidenceProductionError.unreadable(url.path)
        }
        try validateSpecShape(data)
        do {
            return try JSONDecoder().decode(ProjectEvidenceGenerationSpec.self, from: data)
        } catch let error as EvidenceProductionError {
            throw error
        } catch {
            throw EvidenceProductionError.invalidSpec(error.localizedDescription)
        }
    }

    public static func generate(
        spec: ProjectEvidenceGenerationSpec,
        projectRoot: URL
    ) throws -> ProjectEvidenceManifest {
        guard spec.schema == ProjectEvidenceGenerationSpec.currentSchemaVersion else {
            throw EvidenceProductionError.unsupportedSchema(spec.schema)
        }
        guard spec.format == ProjectEvidenceGenerationSpec.formatIdentifier else {
            throw EvidenceProductionError.invalidFormat(spec.format)
        }
        guard !spec.producer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EvidenceProductionError.invalidSpec("producer must not be empty")
        }
        guard !spec.targets.isEmpty else {
            throw EvidenceProductionError.invalidSpec("at least one target is required")
        }
        let targetIds = spec.targets.map(\.id)
        guard Set(targetIds).count == targetIds.count else {
            throw EvidenceProductionError.invalidSpec("target IDs must be unique")
        }

        let root = projectRoot.standardizedFileURL
        var targets: [ProjectTargetEvidence] = []
        var coveredTargetIds: [String: [String]] = [:]
        for target in spec.targets.sorted(by: { $0.id < $1.id }) {
            let evidence = try generateTarget(target, projectRoot: root)
            targets.append(evidence)
            for ruleId in target.coveredRuleIds {
                coveredTargetIds[ruleId, default: []].append(target.id)
            }
        }

        let coverage = coveredTargetIds.keys.sorted().map { ruleId in
            ProjectRuleCoverage(
                ruleId: ruleId,
                targetIds: Array(Set(coveredTargetIds[ruleId, default: []])).sorted()
            )
        }
        return ProjectEvidenceManifest(
            producer: spec.producer,
            targets: targets,
            coverage: coverage,
            findings: []
        )
    }

    private static func generateTarget(
        _ target: ProjectEvidenceGenerationTarget,
        projectRoot: URL
    ) throws -> ProjectTargetEvidence {
        for value in [target.id, target.name, target.productType, target.platform, target.configuration] {
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw EvidenceProductionError.invalidSpec("target identity fields must not be empty")
            }
        }
        guard !target.sources.isEmpty, Set(target.sources).count == target.sources.count else {
            throw EvidenceProductionError.invalidSpec(
                "target '\(target.id)' must declare unique source paths"
            )
        }
        let coveredRules = Set(target.coveredRuleIds)
        guard !coveredRules.isEmpty, coveredRules.count == target.coveredRuleIds.count else {
            throw EvidenceProductionError.invalidSpec(
                "target '\(target.id)' must declare unique coveredRuleIds"
            )
        }
        if let unknown = coveredRules.sorted().first(where: { !projectRuleIds.contains($0) }) {
            throw EvidenceProductionError.invalidSpec(
                "target '\(target.id)' references unknown project-evidence rule '\(unknown)'"
            )
        }
        try requireArtifacts(for: coveredRules, target: target)

        let sources = try target.sources.sorted().map { path -> ProjectEvidenceSource in
            let data = try EvidenceInputPath.read(path, projectRoot: projectRoot)
            return ProjectEvidenceSource(path: path, sha256: SHA256Digest.hexDigest(data))
        }

        let artifacts = try readArtifacts(for: target, projectRoot: projectRoot)

        let buildSettings = try parseArtifact(artifacts.buildSettings, path: target.buildSettings) {
            try parseBuildSettings($0, path: $1, targetName: target.name)
        } ?? [:]
        let entitlements = try parseArtifact(artifacts.entitlements, path: target.entitlements) {
            try parseFlattenedPlist($0, path: $1)
        } ?? [:]
        let infoPlist = try parseArtifact(artifacts.infoPlist, path: target.infoPlist) {
            try parseFlattenedPlist($0, path: $1)
        } ?? [:]
        let privacyTypes = try parseArtifact(artifacts.privacyManifest, path: target.privacyManifest) {
            try parsePrivacyAccessedAPITypes($0, path: $1)
        } ?? []
        let resources = try parseArtifact(artifacts.resources, path: target.resources) {
            try parseStringList($0, path: $1, objectKey: "resources")
        } ?? []
        let persistence = try parseArtifact(artifacts.persistence, path: target.persistence) {
            try parseStringDictionary($0, path: $1)
        } ?? [:]

        let facts = ProjectTargetFacts(
            buildSettings: buildSettings,
            entitlements: entitlements,
            infoPlist: infoPlist,
            resources: stableUnique(resources),
            privacyAccessedAPITypes: stableUnique(privacyTypes),
            iCloudContainers: stringValues(
                entitlements["com.apple.developer.icloud-container-identifiers"]
            ),
            appGroups: stringValues(entitlements["com.apple.security.application-groups"]),
            backgroundModes: stringValues(infoPlist["UIBackgroundModes"]),
            persistence: persistence
        )
        return ProjectTargetEvidence(
            id: target.id,
            name: target.name,
            productType: target.productType,
            platform: target.platform,
            configuration: target.configuration,
            extractionComplete: true,
            factsSHA256: try facts.canonicalSHA256(),
            facts: facts,
            sources: sources,
            inputs: artifacts.inputs.sorted { lhs, rhs in
                lhs.path == rhs.path ? lhs.kind.rawValue < rhs.kind.rawValue : lhs.path < rhs.path
            }
        )
    }

    private struct TargetArtifacts {
        let inputs: [ProjectEvidenceInput]
        let buildSettings: Data?
        let entitlements: Data?
        let infoPlist: Data?
        let privacyManifest: Data?
        let resources: Data?
        let persistence: Data?
    }

    private static func readArtifacts(
        for target: ProjectEvidenceGenerationTarget,
        projectRoot: URL
    ) throws -> TargetArtifacts {
        var inputs: [ProjectEvidenceInput] = []
        func record(_ kind: ProjectEvidenceInputKind, _ path: String?) throws -> Data? {
            guard let path else { return nil }
            let data = try EvidenceInputPath.read(path, projectRoot: projectRoot)
            inputs.append(ProjectEvidenceInput(
                kind: kind,
                path: path,
                sha256: SHA256Digest.hexDigest(data)
            ))
            return data
        }

        let buildSettings = try record(.buildSettings, target.buildSettings)
        let entitlements = try record(.entitlements, target.entitlements)
        let infoPlist = try record(.infoPlist, target.infoPlist)
        let privacyManifest = try record(.privacyManifest, target.privacyManifest)
        let resources = try record(.validationOutput, target.resources)
        let persistence = try record(.dataModel, target.persistence)
        for additional in target.additionalInputs ?? [] {
            _ = try record(additional.kind, additional.path)
        }
        let paths = inputs.map(\.path)
        guard Set(paths).count == paths.count else {
            throw EvidenceProductionError.invalidSpec(
                "target '\(target.id)' references the same input path more than once"
            )
        }
        return TargetArtifacts(
            inputs: inputs,
            buildSettings: buildSettings,
            entitlements: entitlements,
            infoPlist: infoPlist,
            privacyManifest: privacyManifest,
            resources: resources,
            persistence: persistence
        )
    }

    private static func requireArtifacts(
        for rules: Set<String>,
        target: ProjectEvidenceGenerationTarget
    ) throws {
        var missing: [String] = []
        func require(_ path: String?, _ label: String) {
            if path?.isEmpty != false { missing.append(label) }
        }
        if rules.contains("apple-build-configuration") {
            require(target.buildSettings, "buildSettings")
        }
        if rules.contains("apple-target-capability") {
            require(target.entitlements, "entitlements")
            require(target.infoPlist, "infoPlist")
        }
        if rules.contains("apple-privacy-metadata") {
            require(target.infoPlist, "infoPlist")
            require(target.privacyManifest, "privacyManifest")
        }
        if rules.contains("apple-bundle-resource") {
            require(target.resources, "resources")
        }
        if rules.contains("apple-persistence-configuration") {
            require(target.persistence, "persistence")
        }
        if !missing.isEmpty {
            throw EvidenceProductionError.invalidSpec(
                "target '\(target.id)' cannot claim its configured coverage without exported \(Array(Set(missing)).sorted().joined(separator: ", "))"
            )
        }
    }

    private static func parseArtifact<Value>(
        _ data: Data?,
        path: String?,
        using parser: (Data, String) throws -> Value
    ) rethrows -> Value? {
        guard let data, let path else { return nil }
        return try parser(data, path)
    }

    private static func parseBuildSettings(
        _ data: Data,
        path: String,
        targetName: String
    ) throws -> [String: String] {
        let raw = try jsonObject(data, path: path)
        if let dictionary = raw as? [String: Any] {
            return try stringDictionary(dictionary, path: path)
        }
        if let entries = raw as? [[String: Any]] {
            let matching = entries.filter { ($0["target"] as? String) == targetName }
            guard matching.count == 1,
                  let settings = matching[0]["buildSettings"] as? [String: Any] else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "xcodebuild settings must contain exactly one entry for target '\(targetName)'"
                )
            }
            let unknown = Set(matching[0].keys).subtracting(["action", "buildSettings", "target"])
            guard unknown.isEmpty else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "unknown build-settings entry key '\(unknown.sorted()[0])'"
                )
            }
            return try stringDictionary(settings, path: path)
        }
        throw EvidenceProductionError.invalidArtifact(
            path: path,
            detail: "expected a string dictionary or xcodebuild -showBuildSettings -json array"
        )
    }

    private static func parseFlattenedPlist(
        _ data: Data,
        path: String
    ) throws -> [String: ConfigurationValue] {
        let raw: Any
        do {
            raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: error.localizedDescription)
        }
        guard let dictionary = raw as? [String: Any] else {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: "plist root must be a dictionary")
        }
        var flattened: [String: ConfigurationValue] = [:]
        try flatten(dictionary, prefix: nil, path: path, into: &flattened)
        return flattened
    }

    private static func flatten(
        _ dictionary: [String: Any],
        prefix: String?,
        path: String,
        into result: inout [String: ConfigurationValue]
    ) throws {
        for (key, value) in dictionary.sorted(by: { $0.key < $1.key }) {
            guard !key.isEmpty else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "plist keys must be non-empty"
                )
            }
            let flattenedKey = prefix.map { "\($0).\(key)" } ?? key
            if let nested = value as? [String: Any] {
                try flatten(nested, prefix: flattenedKey, path: path, into: &result)
            } else {
                guard result[flattenedKey] == nil else {
                    throw EvidenceProductionError.invalidArtifact(
                        path: path,
                        detail: "flattened plist key collision at '\(flattenedKey)'"
                    )
                }
                result[flattenedKey] = try configurationValue(value, path: path)
            }
        }
    }

    private static func configurationValue(_ value: Any, path: String) throws -> ConfigurationValue {
        // strictswift:ignore dynamic-cast -- Property-list decoding intentionally enters through Any and is closed here into ConfigurationValue.
        if let value = value as? String { return .stringValue(value) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .booleanValue(number.boolValue)
            }
            let type = String(cString: number.objCType)
            if type == "f" || type == "d" {
                return .doubleValue(number.doubleValue)
            }
            if let integer = Int(number.stringValue) {
                return .integerValue(integer)
            }
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "contains an integer outside schema-v2 range"
            )
        }
        if let values = value as? [Any] {
            let converted = try values.map { try configurationValue($0, path: path) }
            if converted.allSatisfy({ value in
                if case .stringValue = value { return true }
                return false
            }) {
                return .stringArrayValue(converted.map(\.asString))
            }
            return .arrayValue(converted)
        }
        throw EvidenceProductionError.invalidArtifact(
            path: path,
            detail: "contains a value that cannot be represented by schema v2"
        )
    }

    private static func parsePrivacyAccessedAPITypes(_ data: Data, path: String) throws -> [String] {
        let raw: Any
        do {
            raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: error.localizedDescription)
        }
        guard let root = raw as? [String: Any] else {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: "privacy manifest root must be a dictionary")
        }
        guard let entries = root["NSPrivacyAccessedAPITypes"] else { return [] }
        guard let dictionaries = entries as? [[String: Any]] else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "NSPrivacyAccessedAPITypes must be an array of dictionaries"
            )
        }
        return try dictionaries.enumerated().map { index, entry in
            guard let value = entry["NSPrivacyAccessedAPIType"] as? String, !value.isEmpty else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "NSPrivacyAccessedAPITypes[\(index)] requires NSPrivacyAccessedAPIType"
                )
            }
            return value
        }
    }

    private static func parseStringList(
        _ data: Data,
        path: String,
        objectKey: String
    ) throws -> [String] {
        let raw = try jsonObject(data, path: path)
        let values: [Any]
        if let array = raw as? [Any] {
            values = array
        } else if let object = raw as? [String: Any],
                  Set(object.keys) == [objectKey],
                  let array = object[objectKey] as? [Any] {
            values = array
        } else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "expected a string array or an object containing only '\(objectKey)'"
            )
        }
        guard values.allSatisfy({ ($0 as? String)?.isEmpty == false }) else {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: "list values must be non-empty strings")
        }
        let strings = values.compactMap { $0 as? String }
        for value in strings {
            do {
                try EvidenceInputPath.validateRelative(value)
            } catch {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "resource paths must be normalized relative paths: '\(value)'"
                )
            }
        }
        return strings
    }

    private static func parseStringDictionary(_ data: Data, path: String) throws -> [String: String] {
        let raw = try jsonObject(data, path: path)
        guard let dictionary = raw as? [String: Any] else {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: "expected a string dictionary")
        }
        return try stringDictionary(dictionary, path: path)
    }

    private static func stringDictionary(_ dictionary: [String: Any], path: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for key in dictionary.keys.sorted() {
            guard !key.isEmpty, let value = dictionary[key] as? String else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "dictionary keys must be non-empty and values must be strings"
                )
            }
            result[key] = value
        }
        return result
    }

    private static func jsonObject(_ data: Data, path: String) throws -> Any {
        try rejectDuplicateJSONKeys(data) {
            EvidenceProductionError.invalidArtifact(path: path, detail: $0)
        }
        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: error.localizedDescription)
        }
    }

    private static func stringValues(_ value: ConfigurationValue?) -> [String] {
        guard let value else { return [] }
        switch value {
        case .stringValue(let value): return value.isEmpty ? [] : [value]
        case .stringArrayValue(let values): return stableUnique(values.filter { !$0.isEmpty })
        case .arrayValue(let values):
            return stableUnique(values.compactMap {
                if case .stringValue(let value) = $0, !value.isEmpty { return value }
                return nil
            })
        default: return []
        }
    }

    private static func stableUnique(_ values: [String]) -> [String] {
        Array(Set(values)).sorted()
    }

    private static func validateSpecShape(_ data: Data) throws {
        try rejectDuplicateJSONKeys(data) { EvidenceProductionError.invalidSpec($0) }
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw EvidenceProductionError.invalidSpec(error.localizedDescription)
        }
        guard let object = raw as? [String: Any] else {
            throw EvidenceProductionError.invalidSpec("top-level value must be an object")
        }
        guard let schema = object["schema"] as? Int else {
            throw EvidenceProductionError.invalidSpec("integer schema is required")
        }
        guard schema == ProjectEvidenceGenerationSpec.currentSchemaVersion else {
            throw EvidenceProductionError.unsupportedSchema(schema)
        }
        try rejectUnknownKeys(
            object,
            allowed: specKeys,
            path: "spec"
        )
        if let targets = object["targets"] as? [[String: Any]] {
            for (index, target) in targets.enumerated() {
                try rejectUnknownKeys(
                    target,
                    allowed: targetKeys,
                    path: "targets[\(index)]"
                )
                if let inputs = target["additionalInputs"] as? [[String: Any]] {
                    for (inputIndex, input) in inputs.enumerated() {
                        try rejectUnknownKeys(
                            input,
                            allowed: additionalInputKeys,
                            path: "targets[\(index)].additionalInputs[\(inputIndex)]"
                        )
                    }
                }
            }
        }
    }

    private static func rejectDuplicateJSONKeys(
        _ data: Data,
        error makeError: (String) -> EvidenceProductionError
    ) throws {
        guard let source = String(data: data, encoding: .utf8) else {
            throw makeError("JSON is not valid UTF-8")
        }
        do {
            _ = try Yams.load(yaml: source)
        } catch {
            throw makeError(error.localizedDescription)
        }
    }

    private static func rejectUnknownKeys(
        _ object: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw EvidenceProductionError.invalidSpec("unknown key '\(path).\(key)'")
        }
    }
}

enum EvidenceInputPath {
    static func read(_ path: String, projectRoot: URL) throws -> Data {
        try validateRelative(path)
        let resolvedRoot = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = projectRoot.appendingPathComponent(path)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard candidate.path.hasPrefix(resolvedRoot.path + "/") else {
            throw EvidenceProductionError.invalidSpec(
                "input path escapes the project root through a symbolic link: '\(path)'"
            )
        }
        do {
            return try BoundedFileReader.read(
                from: candidate,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "input exceeds 64 MiB"
            )
        } catch {
            throw EvidenceProductionError.unreadable(candidate.path)
        }
    }

    static func validateRelative(_ path: String) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw EvidenceProductionError.invalidSpec(
                "paths must be normalized and relative to the project root: '\(path)'"
            )
        }
    }
}
