import Foundation
import Yams

public struct ScenarioManifestVariant: Codable, Hashable, Sendable {
    public let id: String
    public let intent: String?
    public let expected: String?
    public let overlay: String?
    public let approvals: [String: String]

    public init(
        id: String,
        intent: String? = nil,
        expected: String? = nil,
        overlay: String? = nil,
        approvals: [String: String] = [:]
    ) {
        self.id = id
        self.intent = intent
        self.expected = expected
        self.overlay = overlay
        self.approvals = approvals
    }
}

public struct ScenarioManifest: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-acceptance-scenario"

    public let schema: Int
    public let format: String
    public let id: String
    public let proposalReference: String
    public let availability: ScenarioAvailability
    public let execution: ScenarioExecutionLevel
    public let kind: ScenarioKind
    public let recipe: String?
    public let proposedRecipe: String?
    public let fixture: String?
    public let variants: [ScenarioManifestVariant]
    public let admissionGates: [ScenarioAdmissionGate]

    public init(
        schema: Int = currentSchema,
        format: String = formatIdentifier,
        id: String,
        proposalReference: String,
        availability: ScenarioAvailability,
        execution: ScenarioExecutionLevel,
        kind: ScenarioKind,
        recipe: String? = nil,
        proposedRecipe: String? = nil,
        fixture: String? = nil,
        variants: [ScenarioManifestVariant] = [],
        admissionGates: [ScenarioAdmissionGate] = []
    ) {
        self.schema = schema
        self.format = format
        self.id = id
        self.proposalReference = proposalReference
        self.availability = availability
        self.execution = execution
        self.kind = kind
        self.recipe = recipe
        self.proposedRecipe = proposedRecipe
        self.fixture = fixture
        self.variants = variants.sorted { $0.id < $1.id }
        self.admissionGates = admissionGates.sorted { $0.rawValue < $1.rawValue }
    }

    public static func load(from url: URL) throws -> ScenarioManifest {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw ScenarioCatalogError.invalidManifest("scenario document exceeds 2 MiB")
        }
        let raw = try YAMLDecoder().decode([String: IntentValue].self, from: data)
        try rejectUnknown(raw, allowed: [
            "schema", "format", "id", "proposalReference", "availability",
            "execution", "kind", "recipe", "proposedRecipe", "fixture", "variants", "admissionGates",
        ], context: "scenario")
        guard raw["schema"] == .integer(currentSchema),
              raw["format"] == .string(formatIdentifier),
              let id = raw["id"]?.string,
              let proposalReference = raw["proposalReference"]?.string,
              let availabilityValue = raw["availability"]?.string,
              let availability = ScenarioAvailability(rawValue: availabilityValue),
              let executionValue = raw["execution"]?.string,
              let execution = ScenarioExecutionLevel(rawValue: executionValue),
              let kindValue = raw["kind"]?.string,
              let kind = ScenarioKind(rawValue: kindValue) else {
            throw ScenarioCatalogError.invalidManifest("required identity and enum fields are missing or invalid")
        }
        let variants = try parseVariants(raw["variants"])
        let gates = try parseGates(raw["admissionGates"])
        let manifest = ScenarioManifest(
            id: id,
            proposalReference: proposalReference,
            availability: availability,
            execution: execution,
            kind: kind,
            recipe: raw["recipe"]?.string,
            proposedRecipe: raw["proposedRecipe"]?.string,
            fixture: raw["fixture"]?.string,
            variants: variants,
            admissionGates: gates
        )
        try manifest.validatePaths(relativeTo: url.deletingLastPathComponent())
        return manifest
    }

    public func validate(against descriptor: EngineeringScenarioDescriptor) throws {
        guard id == descriptor.id,
              proposalReference == descriptor.proposalReference,
              availability == descriptor.availability,
              execution == descriptor.execution,
              kind == descriptor.kind,
              recipe == descriptor.recipe,
              proposedRecipe == descriptor.proposedRecipe,
              admissionGates == descriptor.admissionGates else {
            throw ScenarioCatalogError.invalidManifest("manifest '\(id)' does not match the executable catalog descriptor")
        }
        if kind != .recipe, variants.contains(where: { $0.intent != nil }) {
            throw ScenarioCatalogError.invalidManifest("non-installed scenario '\(id)' cannot contain an executable intent")
        }
        let descriptorVariants = Set(descriptor.variants.map(\.id))
        let manifestVariants = Set(variants.map(\.id))
        guard descriptorVariants == manifestVariants else {
            throw ScenarioCatalogError.invalidManifest("manifest '\(id)' variant set does not match the catalog")
        }
    }

    private func validatePaths(relativeTo root: URL) throws {
        for relative in ([fixture].compactMap { $0 } + variants.flatMap {
            [$0.intent, $0.expected, $0.overlay].compactMap { $0 }
        }) {
            guard !relative.hasPrefix("/"), !relative.contains("\\") else {
                throw ScenarioCatalogError.invalidManifest("scenario paths must be normalized relative paths")
            }
            let components = relative.split(separator: "/", omittingEmptySubsequences: false)
            guard !components.isEmpty,
                  components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                throw ScenarioCatalogError.invalidManifest("scenario path '\(relative)' is unsafe")
            }
            let resolved = root.appendingPathComponent(relative).standardizedFileURL
            guard resolved.path.hasPrefix(root.standardizedFileURL.path + "/") else {
                throw ScenarioCatalogError.invalidManifest("scenario path '\(relative)' escapes its directory")
            }
        }
    }

    private static func parseVariants(_ value: IntentValue?) throws -> [ScenarioManifestVariant] {
        guard let value else { return [] }
        guard let entries = value.array else {
            throw ScenarioCatalogError.invalidManifest("variants must be an array")
        }
        return try entries.map { entry in
            guard let object = entry.object else {
                throw ScenarioCatalogError.invalidManifest("each variant must be an object")
            }
            try rejectUnknown(
                object,
                allowed: ["id", "intent", "expected", "overlay", "approvals"],
                context: "variant"
            )
            guard let id = object["id"]?.string else {
                throw ScenarioCatalogError.invalidManifest("variant.id is required")
            }
            return ScenarioManifestVariant(
                id: id,
                intent: object["intent"]?.string,
                expected: object["expected"]?.string,
                overlay: object["overlay"]?.string,
                approvals: try parseApprovals(object["approvals"])
            )
        }
    }

    private static func parseApprovals(_ value: IntentValue?) throws -> [String: String] {
        guard let value else { return [:] }
        guard let object = value.object,
              object.values.allSatisfy({ $0.string != nil }) else {
            throw ScenarioCatalogError.invalidManifest("variant.approvals must map IDs to string provenance")
        }
        var approvals: [String: String] = [:]
        for key in object.keys.sorted() {
            guard let provenance = object[key]?.string else {
                throw ScenarioCatalogError.invalidManifest("variant.approvals must map IDs to string provenance")
            }
            approvals[key] = provenance
        }
        return approvals
    }

    private static func parseGates(_ value: IntentValue?) throws -> [ScenarioAdmissionGate] {
        guard let value else { return [] }
        guard let entries = value.array else {
            throw ScenarioCatalogError.invalidManifest("admissionGates must be an array")
        }
        return try entries.map { entry in
            guard let raw = entry.string, let gate = ScenarioAdmissionGate(rawValue: raw) else {
                throw ScenarioCatalogError.invalidManifest("admissionGates contains an unknown gate")
            }
            return gate
        }.sorted { $0.rawValue < $1.rawValue }
    }

    private static func rejectUnknown(
        _ object: [String: IntentValue],
        allowed: Set<String>,
        context: String
    ) throws {
        let unknown = Set(object.keys).subtracting(allowed)
        guard unknown.isEmpty else {
            throw ScenarioCatalogError.invalidManifest(
                "unknown \(context) key(s): \(unknown.sorted().joined(separator: ", "))"
            )
        }
    }
}

public struct ScenarioCatalogManifest: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-acceptance-scenario-catalog"

    public let schema: Int
    public let format: String
    public let proposal: String
    public let scenarios: [String]

    public init(
        schema: Int = currentSchema,
        format: String = formatIdentifier,
        proposal: String,
        scenarios: [String]
    ) {
        self.schema = schema
        self.format = format
        self.proposal = proposal
        self.scenarios = scenarios
    }

    public static func load(from url: URL) throws -> ScenarioCatalogManifest {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw ScenarioCatalogError.invalidCatalog("catalog document exceeds 2 MiB")
        }
        let raw = try YAMLDecoder().decode(
            [String: IntentValue].self,
            from: data
        )
        let allowed: Set<String> = ["schema", "format", "proposal", "scenarios"]
        let unknown = Set(raw.keys).subtracting(allowed)
        guard unknown.isEmpty else {
            throw ScenarioCatalogError.invalidManifest(
                "unknown catalog key(s): \(unknown.sorted().joined(separator: ", "))"
            )
        }
        guard raw["schema"] == .integer(currentSchema),
              raw["format"] == .string(formatIdentifier),
              let proposal = raw["proposal"]?.string,
              let entries = raw["scenarios"]?.array,
              entries.allSatisfy({ $0.string != nil }) else {
            throw ScenarioCatalogError.invalidManifest("catalog identity, proposal, and scenario paths are required")
        }
        let scenarios = entries.compactMap(\.string)
        guard !scenarios.isEmpty, Set(scenarios).count == scenarios.count else {
            throw ScenarioCatalogError.invalidManifest("catalog scenario paths must be non-empty and unique")
        }
        for relative in [proposal] + scenarios {
            try validatePortableRelativePath(relative)
        }
        return ScenarioCatalogManifest(proposal: proposal, scenarios: scenarios)
    }

    public func loadAndValidateScenarios(
        catalogURL: URL,
        against catalog: EngineeringScenarioCatalog
    ) throws -> [ScenarioManifest] {
        let root = catalogURL.deletingLastPathComponent().standardizedFileURL
        let manifests = try scenarios.map { relative -> ScenarioManifest in
            let url = root.appendingPathComponent(relative).standardizedFileURL
            guard url.path.hasPrefix(root.path + "/"),
                  FileManager.default.fileExists(atPath: url.path) else {
                throw ScenarioCatalogError.invalidManifest("scenario '\(relative)' is missing or escapes the catalog")
            }
            let manifest = try ScenarioManifest.load(from: url)
            guard let descriptor = catalog.descriptor(for: manifest.proposalReference) else {
                throw ScenarioCatalogError.invalidManifest("manifest '\(manifest.id)' has no catalog descriptor")
            }
            try manifest.validate(against: descriptor)
            return manifest
        }
        guard Set(manifests.map(\.proposalReference)) == Set(catalog.descriptors.map(\.proposalReference)) else {
            throw ScenarioCatalogError.invalidManifest("manifest set does not exactly cover the executable scenario catalog")
        }
        return manifests.sorted { $0.proposalReference < $1.proposalReference }
    }

    private static func validatePortableRelativePath(_ value: String) throws {
        guard !value.hasPrefix("/"), !value.contains("\\") else {
            throw ScenarioCatalogError.invalidManifest("catalog paths must be portable relative paths")
        }
        let components = value.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ScenarioCatalogError.invalidManifest("catalog path '\(value)' is unsafe")
        }
    }
}
