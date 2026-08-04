import Foundation
import Yams

public enum ScenarioAvailability: String, Codable, CaseIterable, Sendable {
    case implemented
    case hardeningRequired = "hardening-required"
    case recipeCandidate = "recipe-candidate"
    case evidenceMilestone = "evidence-milestone"
}

public enum ScenarioExecutionLevel: String, Codable, CaseIterable, Sendable {
    case planApply = "plan-apply"
    case planOnly = "plan-only"
    case platform
    case documentationOnly = "documentation-only"
}

public enum ScenarioKind: String, Codable, CaseIterable, Sendable {
    case recipe
    case proposedRecipe = "proposed-recipe"
    case platform
}

public enum ScenarioAdmissionGate: String, Codable, CaseIterable, Hashable, Sendable {
    case strictIntent = "SA-GATE-STRICT-INTENT"
    case ownership = "SA-GATE-OWNERSHIP"
    case recipeVerifier = "SA-GATE-RECIPE-VERIFIER"
    case compilerIdentity = "SA-GATE-COMPILER-IDENTITY"
    case historicalFixtures = "SA-GATE-HISTORICAL-FIXTURES"
    case runtimeMeasurement = "SA-GATE-RUNTIME-MEASUREMENT"
    case cancellation = "SA-GATE-CANCELLATION"
}

public enum ScenarioExpectedOutcomeKind: String, Codable, CaseIterable, Sendable {
    case planStatus = "plan-status"
    case planError = "plan-error"
    case proofStatus = "proof-status"
    case applyError = "apply-error"
    case recoveryStatus = "recovery-status"
}

public struct ScenarioExpectedOutcome: Codable, Hashable, Sendable {
    public let kind: ScenarioExpectedOutcomeKind
    public let value: String

    public init(kind: ScenarioExpectedOutcomeKind, value: String) {
        self.kind = kind
        self.value = value
    }
}

public struct ScenarioVariantDescriptor: Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let expectedOutcome: ScenarioExpectedOutcome

    public init(id: String, title: String, expectedOutcome: ScenarioExpectedOutcome) {
        self.id = id
        self.title = title
        self.expectedOutcome = expectedOutcome
    }
}

public struct EngineeringScenarioDescriptor: Codable, Hashable, Sendable {
    public let id: String
    public let proposalReference: String
    public let title: String
    public let summary: String
    public let availability: ScenarioAvailability
    public let execution: ScenarioExecutionLevel
    public let kind: ScenarioKind
    public let recipe: String?
    public let proposedRecipe: String?
    public let transformationClass: TransformationClass?
    public let changeContract: ChangeContract?
    public let ownership: [SourceOwnershipMode]
    public let allowedAssessments: [TransformationAssessment]
    public let admissionGates: [ScenarioAdmissionGate]
    public let variants: [ScenarioVariantDescriptor]
    public let proves: [String]
    public let limitations: [String]

    public init(
        id: String,
        proposalReference: String,
        title: String,
        summary: String,
        availability: ScenarioAvailability,
        execution: ScenarioExecutionLevel,
        kind: ScenarioKind,
        recipe: String? = nil,
        proposedRecipe: String? = nil,
        transformationClass: TransformationClass? = nil,
        changeContract: ChangeContract? = nil,
        ownership: [SourceOwnershipMode] = [],
        allowedAssessments: [TransformationAssessment] = [],
        admissionGates: [ScenarioAdmissionGate] = [],
        variants: [ScenarioVariantDescriptor] = [],
        proves: [String] = [],
        limitations: [String] = []
    ) {
        self.id = id
        self.proposalReference = proposalReference
        self.title = title
        self.summary = summary
        self.availability = availability
        self.execution = execution
        self.kind = kind
        self.recipe = recipe
        self.proposedRecipe = proposedRecipe
        self.transformationClass = transformationClass
        self.changeContract = changeContract
        self.ownership = ownership.sorted { $0.rawValue < $1.rawValue }
        self.allowedAssessments = allowedAssessments.sorted { $0.rawValue < $1.rawValue }
        self.admissionGates = admissionGates.sorted { $0.rawValue < $1.rawValue }
        self.variants = variants.sorted { $0.id < $1.id }
        self.proves = proves.sorted()
        self.limitations = limitations.sorted()
    }
}

public enum ScenarioCatalogError: Error, LocalizedError, Equatable {
    case invalidCatalog(String)
    case unknownScenario(String)
    case invalidManifest(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCatalog(let detail):
            return "Invalid scenario catalog: \(detail)"
        case .unknownScenario(let id):
            return "Unknown scenario '\(id)'."
        case .invalidManifest(let detail):
            return "Invalid scenario manifest: \(detail)"
        }
    }
}

public struct EngineeringScenarioCatalog: Sendable {
    public let descriptors: [EngineeringScenarioDescriptor]

    public init(
        descriptors: [EngineeringScenarioDescriptor],
        recipeRegistry: TransformationRegistry? = nil
    ) throws {
        self.descriptors = descriptors.sorted { $0.proposalReference < $1.proposalReference }
        try validate(recipeRegistry: recipeRegistry)
    }

    public func descriptor(for identifier: String) -> EngineeringScenarioDescriptor? {
        descriptors.first { $0.id == identifier || $0.proposalReference == identifier }
    }

    public var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256Digest.hexDigest((try? encoder.encode(descriptors)) ?? Data())
    }

    public var markdownReference: String {
        var lines = [
            "# SwiftAssist Engineering Scenario Catalog",
            "",
            "Generated from the executable read-only scenario catalog. Do not edit by hand.",
            "",
            "The recipe registry remains the authority for executable transformations. A proposed recipe in this catalog is not installed.",
            "",
            "| Reference | Scenario | Availability | Execution | Backing |",
            "| --- | --- | --- | --- | --- |",
        ]
        lines.append(contentsOf: descriptors.map { descriptor in
            let backing = descriptor.recipe ?? descriptor.proposedRecipe ?? "platform"
            return "| `\(descriptor.proposalReference)` | \(descriptor.title) | `\(descriptor.availability.rawValue)` | `\(descriptor.execution.rawValue)` | `\(backing)` |"
        })
        for descriptor in descriptors {
            lines += [
                "", "## `\(descriptor.proposalReference)` — \(descriptor.title)", "",
                descriptor.summary, "",
                "- Catalog ID: `\(descriptor.id)`",
                "- Availability: `\(descriptor.availability.rawValue)`",
                "- Execution: `\(descriptor.execution.rawValue)`",
                "- Backing: `\(descriptor.recipe ?? descriptor.proposedRecipe ?? "platform")`",
            ]
            if let transformationClass = descriptor.transformationClass {
                lines.append("- Class: `\(transformationClass.rawValue)`")
            }
            if let changeContract = descriptor.changeContract {
                lines.append("- Change contract: `\(changeContract.rawValue)`")
            }
            if !descriptor.admissionGates.isEmpty {
                lines.append("- Admission gates: " + descriptor.admissionGates.map { "`\($0.rawValue)`" }.joined(separator: ", "))
            }
            if !descriptor.variants.isEmpty {
                lines += ["", "Variants:", ""]
                lines.append(contentsOf: descriptor.variants.map {
                    "- `\($0.id)`: \($0.title) (`\($0.expectedOutcome.kind.rawValue):\($0.expectedOutcome.value)`)"
                })
            }
            if !descriptor.proves.isEmpty {
                lines += ["", "Proves:", ""]
                lines.append(contentsOf: descriptor.proves.map { "- \($0)" })
            }
            if !descriptor.limitations.isEmpty {
                lines += ["", "Limitations:", ""]
                lines.append(contentsOf: descriptor.limitations.map { "- \($0)" })
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func validate(recipeRegistry: TransformationRegistry?) throws {
        guard !descriptors.isEmpty else {
            throw ScenarioCatalogError.invalidCatalog("at least one descriptor is required")
        }
        guard Set(descriptors.map(\.id)).count == descriptors.count else {
            throw ScenarioCatalogError.invalidCatalog("scenario IDs must be unique")
        }
        guard Set(descriptors.map(\.proposalReference)).count == descriptors.count else {
            throw ScenarioCatalogError.invalidCatalog("proposal references must be unique")
        }
        for descriptor in descriptors {
            try Self.validateIdentity(of: descriptor)
            try Self.validateAssessmentPolicy(of: descriptor)
            try Self.validateBacking(of: descriptor, recipeRegistry: recipeRegistry)
        }
    }

    private static func validateIdentity(of descriptor: EngineeringScenarioDescriptor) throws {
        guard isKebabCase(descriptor.id) else {
            throw ScenarioCatalogError.invalidCatalog("'\(descriptor.id)' must be lowercase kebab-case")
        }
        guard isProposalReference(descriptor.proposalReference) else {
            throw ScenarioCatalogError.invalidCatalog("'\(descriptor.proposalReference)' is not a stable scenario reference")
        }
        guard Set(descriptor.variants.map(\.id)).count == descriptor.variants.count,
              descriptor.variants.allSatisfy({ isKebabCase($0.id) }) else {
            throw ScenarioCatalogError.invalidCatalog("variant IDs for '\(descriptor.id)' must be unique kebab-case")
        }
    }

    private static func validateAssessmentPolicy(of descriptor: EngineeringScenarioDescriptor) throws {
        if descriptor.transformationClass == .semanticJudgement,
           descriptor.allowedAssessments.contains(.automatic) {
            throw ScenarioCatalogError.invalidCatalog("T3 scenario '\(descriptor.id)' cannot allow automatic assessment")
        }
    }

    private static func validateBacking(
        of descriptor: EngineeringScenarioDescriptor,
        recipeRegistry: TransformationRegistry?
    ) throws {
        switch descriptor.kind {
        case .recipe:
            try validateInstalledRecipe(descriptor, recipeRegistry: recipeRegistry)
        case .proposedRecipe:
            try validateProposedRecipe(descriptor, recipeRegistry: recipeRegistry)
        case .platform:
            try validatePlatform(descriptor)
        }
    }

    private static func validateInstalledRecipe(
        _ descriptor: EngineeringScenarioDescriptor,
        recipeRegistry: TransformationRegistry?
    ) throws {
        guard let recipe = descriptor.recipe, descriptor.proposedRecipe == nil,
              isVersionedRecipeIdentifier(recipe) else {
            throw ScenarioCatalogError.invalidCatalog(
                "installed recipe scenario '\(descriptor.id)' requires only an exact recipe@version"
            )
        }
        guard descriptor.availability != .recipeCandidate,
              descriptor.execution == .planApply || descriptor.execution == .planOnly else {
            throw ScenarioCatalogError.invalidCatalog(
                "installed recipe scenario '\(descriptor.id)' has inconsistent availability or execution"
            )
        }
        if let recipeRegistry, recipeRegistry.descriptor(for: recipe) == nil {
            throw ScenarioCatalogError.invalidCatalog("recipe '\(recipe)' is not installed")
        }
    }

    private static func validateProposedRecipe(
        _ descriptor: EngineeringScenarioDescriptor,
        recipeRegistry: TransformationRegistry?
    ) throws {
        guard descriptor.recipe == nil, let proposed = descriptor.proposedRecipe,
              isVersionedRecipeIdentifier(proposed) else {
            throw ScenarioCatalogError.invalidCatalog(
                "proposed scenario '\(descriptor.id)' requires only an exact proposedRecipe@version"
            )
        }
        guard descriptor.availability == .recipeCandidate || descriptor.availability == .evidenceMilestone else {
            throw ScenarioCatalogError.invalidCatalog(
                "proposed recipe '\(descriptor.id)' cannot be implemented or hardening-required"
            )
        }
        guard descriptor.execution == .documentationOnly else {
            throw ScenarioCatalogError.invalidCatalog("proposed recipe '\(descriptor.id)' must remain documentation-only")
        }
        if let recipeRegistry, recipeRegistry.descriptor(for: proposed) != nil {
            throw ScenarioCatalogError.invalidCatalog("proposed recipe '\(proposed)' is already installed")
        }
    }

    private static func validatePlatform(_ descriptor: EngineeringScenarioDescriptor) throws {
        guard descriptor.recipe == nil, descriptor.proposedRecipe == nil,
              descriptor.execution == .platform,
              descriptor.availability == .implemented || descriptor.availability == .hardeningRequired else {
            throw ScenarioCatalogError.invalidCatalog(
                "platform scenario '\(descriptor.id)' requires implemented platform backing without a recipe"
            )
        }
    }

    private static func isKebabCase(_ value: String) -> Bool {
        guard !value.isEmpty, value.first?.isLowercase == true,
              value.last?.isLetter == true || value.last?.isNumber == true,
              !value.contains("--") else { return false }
        return value.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }
    }

    private static func isProposalReference(_ value: String) -> Bool {
        let prefix: String
        if value.hasPrefix("SA-SCENARIO-") {
            prefix = "SA-SCENARIO-"
        } else if value.hasPrefix("SA-MEM-") {
            prefix = "SA-MEM-"
        } else {
            return false
        }
        guard value.count == prefix.count + 2,
              let number = Int(value.suffix(2)) else { return false }
        return (1...99).contains(number)
    }

    private static func isVersionedRecipeIdentifier(_ value: String) -> Bool {
        let components = value.split(separator: "@", omittingEmptySubsequences: false)
        guard components.count == 2,
              isKebabCase(String(components[0])),
              let version = Int(components[1]), version > 0 else {
            return false
        }
        return components[1] == Substring(String(version))
    }

    public static let builtIn = EngineeringScenarioCatalog(
        knownValidDescriptors: BuiltInEngineeringScenarios.descriptors,
        recipeRegistry: .builtIn
    )

    private init(
        knownValidDescriptors descriptors: [EngineeringScenarioDescriptor],
        recipeRegistry: TransformationRegistry
    ) {
        self.descriptors = descriptors.sorted { $0.proposalReference < $1.proposalReference }
        precondition((try? validate(recipeRegistry: recipeRegistry)) != nil)
    }
}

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
        let data = try Data(contentsOf: url)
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
        let raw = try YAMLDecoder().decode(
            [String: IntentValue].self,
            from: Data(contentsOf: url)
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

private enum BuiltInEngineeringScenarios {
    private static func outcome(_ kind: ScenarioExpectedOutcomeKind, _ value: String) -> ScenarioExpectedOutcome {
        ScenarioExpectedOutcome(kind: kind, value: value)
    }

    private static func variant(
        _ id: String,
        _ title: String,
        _ kind: ScenarioExpectedOutcomeKind,
        _ value: String
    ) -> ScenarioVariantDescriptor {
        ScenarioVariantDescriptor(id: id, title: title, expectedOutcome: outcome(kind, value))
    }

    private static let reviewAssessments: [TransformationAssessment] = [.review, .decisionsRequired, .blocked, .protected]

    static let descriptors: [EngineeringScenarioDescriptor] = [
        EngineeringScenarioDescriptor(
            id: "add-stored-property", proposalReference: "SA-SCENARIO-01",
            title: "Propagate a defaulted stored property",
            summary: "Adds one explicit defaulted property to an exact nominal and declared representation family without claiming migration or mapper synthesis.",
            availability: .implemented, execution: .planApply, kind: .recipe,
            recipe: "add-stored-property@1", transformationClass: .explicitPolicy,
            changeContract: .additive, ownership: [.inPlace],
            allowedAssessments: [.automatic, .review, .decisionsRequired, .protected, .blocked],
            admissionGates: [.strictIntent],
            variants: [
                variant("incompatible-existing-property", "Reject a same-name property with an incompatible declaration", .planStatus, "blocked"),
                variant("lossless-success", "Apply registry-backed lossless propagation", .proofStatus, "passed"),
                variant("missing-default", "Request the existing-value decision", .planStatus, "decisions-required"),
                variant("protected-target", "Refuse a protected representation", .planStatus, "protected"),
            ],
            proves: ["Exact declared nominals receive the defaulted property", "Shadow build, tests, additive preservation, and idempotence pass"],
            limitations: ["Does not rewrite initializers, CodingKeys, adapters, or persistence migrations"]
        ),
        EngineeringScenarioDescriptor(
            id: "add-enum-case", proposalReference: "SA-SCENARIO-02",
            title: "Add an enum case and expose switch consequences",
            summary: "Changes only an exact enum declaration while preserving syntax-derived switch uncertainty as decisions or manual extension points.",
            availability: .implemented, execution: .planApply, kind: .recipe,
            recipe: "add-enum-case@1", transformationClass: .explicitPolicy,
            changeContract: .additive, ownership: [.inPlace],
            allowedAssessments: [.automatic, .review, .decisionsRequired, .blocked, .protected],
            admissionGates: [.strictIntent],
            variants: [
                variant("already-present", "Treat an existing case as an idempotent no-op", .planStatus, "automatic"),
                variant("build-consequence", "Prevent publication when an exhaustive switch no longer builds", .proofStatus, "failed"),
                variant("explicit-block", "Honor an explicit refusal of unproven switch completeness", .planStatus, "blocked"),
                variant("missing-switch-policy", "Request a decision for unproven switch completeness", .planStatus, "decisions-required"),
                variant("review-success", "Apply the bounded declaration addition", .proofStatus, "passed"),
            ],
            proves: ["The declaration addition is exact", "Uncompilable consequences are not published"],
            limitations: ["Default-less switch identity is workspace-wide and syntax-derived"]
        ),
        EngineeringScenarioDescriptor(
            id: "recompose-source-family", proposalReference: "SA-SCENARIO-03",
            title: "Recompose an admitted source family",
            summary: "Routes configured cohesion families through the generic equivalent transformation and publication runtime.",
            availability: .implemented, execution: .planApply, kind: .recipe,
            recipe: "recompose-source-family@1", transformationClass: .equivalent,
            changeContract: .equivalent, ownership: [.inPlace],
            allowedAssessments: [.automatic, .review, .blocked, .protected],
            admissionGates: [.strictIntent],
            variants: [
                variant("automatic-family", "Apply an admitted cohesive recomposition", .proofStatus, "passed"),
                variant("conditional-ambiguity", "Abstain from conditional-compilation ambiguity", .planStatus, "blocked"),
                variant("review-family", "Require an explicit layout approval", .planStatus, "review"),
            ],
            proves: ["Declared physical operations preserve the syntax-derived declaration and public surfaces"],
            limitations: ["Does not establish a universal preference for fewer files"]
        ),
        EngineeringScenarioDescriptor(
            id: "derive-test-double", proposalReference: "SA-SCENARIO-04",
            title: "Derive a bounded async protocol test double",
            summary: "Generates an actor-isolated managed test double for supported async non-generic function requirements.",
            availability: .implemented, execution: .planApply, kind: .recipe,
            recipe: "derive-test-double@1", transformationClass: .constrainedSynthesis,
            changeContract: .managedGeneration, ownership: [.managed],
            allowedAssessments: [.automatic, .review, .blocked],
            admissionGates: [.strictIntent, .ownership],
            variants: [
                variant("drift-regeneration", "Regenerate manually drifted managed output", .planStatus, "review"),
                variant("outside-test-root", "Refuse managed output outside a test source root", .planStatus, "blocked"),
                variant("overload-collision", "Reject handler-name collisions", .planStatus, "blocked"),
                variant("supported-protocol", "Generate and consume the actor test double", .proofStatus, "passed"),
                variant("unowned-output", "Refuse an existing output without exact provenance", .planStatus, "blocked"),
                variant("unsupported-requirement", "Block unsupported protocol shapes", .planStatus, "blocked"),
            ],
            proves: ["Managed bytes derive deterministically from the admitted protocol surface"],
            limitations: ["Does not generate call capture, mutable handlers, or a reset API"]
        ),
        EngineeringScenarioDescriptor(
            id: "actor-backed-repository", proposalReference: "SA-SCENARIO-05",
            title: "Generate an actor-backed in-memory repository",
            summary: "Creates the current opinionated protocol-plus-actor in-memory repository under explicit ownership and architecture approval.",
            availability: .implemented, execution: .planApply, kind: .recipe,
            recipe: "actor-backed-repository@1", transformationClass: .constrainedSynthesis,
            changeContract: .additive, ownership: [.managed, .oneShot],
            allowedAssessments: [.automatic, .review, .blocked],
            admissionGates: [.strictIntent, .ownership],
            variants: [
                variant("budget-block", "Reject a repository exceeding the configured type/protocol budget", .planStatus, "blocked"),
                variant("managed-drift", "Regenerate exact managed repository bytes", .planStatus, "review"),
                variant("managed-success", "Generate and test the in-memory repository", .proofStatus, "passed"),
                variant("one-shot", "Generate a developer-owned persistence scaffold", .proofStatus, "passed"),
            ],
            proves: ["The bounded generated actor compiles and passes its concurrency consumer tests"],
            limitations: ["The current recipe always introduces a single-conformer protocol", "Does not prove persistence durability or dictionary ordering"]
        ),
        EngineeringScenarioDescriptor(
            id: "state-machine", proposalReference: "SA-SCENARIO-06",
            title: "Generate a deterministic state machine",
            summary: "Generates a managed legal-transition table after validating names, endpoints, pair uniqueness, and reachability.",
            availability: .implemented, execution: .planApply, kind: .recipe,
            recipe: "state-machine@1", transformationClass: .constrainedSynthesis,
            changeContract: .managedGeneration, ownership: [.managed],
            allowedAssessments: [.automatic, .review, .blocked],
            admissionGates: [.strictIntent, .ownership],
            variants: [
                variant("drift-regeneration", "Regenerate drifted managed source", .planStatus, "review"),
                variant("duplicate-transition", "Reject a duplicate state/event pair", .planError, "invalid-intent"),
                variant("reachable-success", "Generate and test all declared transitions", .proofStatus, "passed"),
                variant("unreachable-state", "Block an unreachable declared state", .planStatus, "blocked"),
            ],
            proves: ["Generated transition code corresponds to the explicit validated table"],
            limitations: ["Does not choose product states, events, transitions, or side effects"]
        ),
        proposed(
            number: 7, id: "propagate-dependency", recipe: "propagate-dependency@1",
            title: "Propagate a dependency through declared roots", class: .explicitPolicy,
            contract: .refactor, ownership: [.inPlace],
            gates: [.strictIntent, .compilerIdentity, .recipeVerifier],
            summary: "Propagates an explicitly named dependency through exact composition and forwarding sites without inventing a dependency-injection architecture."
        ),
        proposed(
            number: 8, id: "derive-representation-adapter", recipe: "derive-representation-adapter@1",
            title: "Derive an explicit representation adapter", class: .constrainedSynthesis,
            contract: .managedGeneration, ownership: [.managed, .oneShot],
            gates: [.strictIntent, .ownership, .recipeVerifier, .historicalFixtures],
            summary: "Generates a field-complete adapter from explicit direct, renamed, transformed, defaulted, omitted, and lossy mapping policy."
        ),
        proposed(
            number: 9, id: "migrate-callback-to-async", recipe: "migrate-callback-to-async@1",
            title: "Migrate a callback API to async and throws", class: .semanticJudgement,
            contract: .refactor, ownership: [.inPlace], availability: .evidenceMilestone,
            gates: [.strictIntent, .compilerIdentity, .recipeVerifier, .cancellation],
            summary: "Records continuation, cancellation, isolation, compatibility, and error-mapping decisions before any callback migration can write source."
        ),
        EngineeringScenarioDescriptor(
            id: "establish-task-ownership", proposalReference: "SA-SCENARIO-10",
            title: "Establish explicit task ownership",
            summary: "Verifies explicitly supplied task ownership, cancellation, clearing, replacement, result/error, inheritance, detached-execution, and capture decisions without inventing lifecycle semantics.",
            availability: .implemented, execution: .planApply, kind: .recipe,
            recipe: "establish-task-ownership@2", transformationClass: .constrainedSynthesis,
            changeContract: .refactor, ownership: [.inPlace],
            allowedAssessments: [.review, .decisionsRequired, .blocked, .protected],
            admissionGates: [.strictIntent, .compilerIdentity, .recipeVerifier, .cancellation],
            variants: [
                variant("capture-mismatch", "Refuse a source capture that contradicts the supplied ownership decision", .planStatus, "blocked"),
                variant("decision-packet", "Return every missing task-lifecycle decision", .planStatus, "decisions-required"),
                variant("lifecycle-success", "Apply only the supplied cancellation and clearing policy", .proofStatus, "passed"),
            ],
            proves: ["Capture strength remains an explicit decision", "Declared task lifecycle statements pass the recipe-specific verifier"],
            limitations: ["Does not redesign task hierarchy or infer whether work should keep its owner alive"]
        ),
        proposed(
            number: 11, id: "harden-actor-reentrancy", recipe: "harden-actor-reentrancy@1",
            title: "Harden actor reentrancy", class: .semanticJudgement,
            contract: .refactor, ownership: [.inPlace], availability: .evidenceMilestone,
            gates: [.strictIntent, .compilerIdentity, .recipeVerifier],
            summary: "Exposes explicit consistency strategies for actor state crossing suspension points without selecting one automatically."
        ),
        proposed(
            number: 12, id: "propagate-concurrency-contract", recipe: "propagate-concurrency-contract@1",
            title: "Propagate Sendable and isolation contracts", class: .semanticJudgement,
            contract: .refactor, ownership: [.inPlace], availability: .evidenceMilestone,
            gates: [.strictIntent, .compilerIdentity, .recipeVerifier],
            summary: "Propagates an approved compiler-backed concurrency boundary while requiring separate approval for every unchecked conformance."
        ),
        proposed(
            number: 13, id: "correct-swiftui-state-ownership", recipe: "correct-swiftui-state-ownership@1",
            title: "Correct SwiftUI state ownership", class: .semanticJudgement,
            contract: .refactor, ownership: [.inPlace], availability: .evidenceMilestone,
            gates: [.strictIntent, .compilerIdentity, .recipeVerifier],
            summary: "Captures source-of-truth, creation-site, lifetime, identity, and mutation-right decisions before changing property wrappers."
        ),
        proposed(
            number: 14, id: "scaffold-swiftui-feature", recipe: "scaffold-swiftui-feature@1",
            title: "Scaffold a cohesive SwiftUI feature slice", class: .constrainedSynthesis,
            contract: .additive, ownership: [.managed, .oneShot],
            gates: [.strictIntent, .ownership, .compilerIdentity],
            summary: "Creates a budgeted SwiftUI slice around explicit state, actions, existing domain behavior, previews, and focused tests."
        ),
        proposed(
            number: 15, id: "evolve-persistence-schema", recipe: "evolve-persistence-schema@1",
            title: "Evolve a persistence schema", class: .semanticJudgement,
            contract: .migration, ownership: [.inPlace], availability: .evidenceMilestone,
            gates: [.strictIntent, .compilerIdentity, .recipeVerifier, .historicalFixtures],
            summary: "Requires old stores, explicit schema policy, isolated migration, round trips, and CloudKit constraints before publication."
        ),
        proposed(
            number: 16, id: "evolve-codable-model", recipe: "evolve-codable-model@1",
            title: "Evolve a Codable model compatibly", class: .explicitPolicy,
            contract: .migration, ownership: [.inPlace],
            gates: [.strictIntent, .recipeVerifier, .historicalFixtures],
            summary: "Admits only explicitly bounded coding-key, default, unknown-value, old-payload, and round-trip policy."
        ),
        proposed(
            number: 17, id: "add-app-intent", recipe: "add-app-intent@1",
            title: "Add an App Intent that reuses domain behavior", class: .constrainedSynthesis,
            contract: .additive, ownership: [.managed, .oneShot, .inPlace],
            gates: [.strictIntent, .ownership, .compilerIdentity, .recipeVerifier],
            summary: "Adds a bounded App Intent surface that delegates to an existing domain command and validates target/availability evidence."
        ),
        proposed(
            number: 18, id: "add-navigation-destination", recipe: "add-navigation-destination@1",
            title: "Add a typed destination and deep link", class: .explicitPolicy,
            contract: .additive, ownership: [.inPlace],
            gates: [.strictIntent, .compilerIdentity, .recipeVerifier],
            summary: "Propagates an explicit route, payload, URL pattern, parser, router, platform presentation, and restoration policy."
        ),
        proposed(
            number: 19, id: "optimize-measured-hot-path", recipe: "optimize-measured-hot-path@1",
            title: "Optimize a measured hot path", class: .semanticJudgement,
            contract: .refactor, ownership: [.inPlace], availability: .evidenceMilestone,
            gates: [.strictIntent, .recipeVerifier, .runtimeMeasurement],
            summary: "Requires a bound workload, behavioral equivalence, and runtime improvement gate before any measured optimization claim."
        ),
        EngineeringScenarioDescriptor(
            id: "coordinate-saved-plans", proposalReference: "SA-SCENARIO-20",
            title: "Coordinate saved plans and suite planning",
            summary: "Exercises same-repository path/symbol conflict detection, read-only suite planning, stale-plan rejection, dirty-workspace preservation, and single-repository recovery.",
            availability: .implemented, execution: .platform, kind: .platform,
            allowedAssessments: [.automatic, .review, .decisionsRequired, .blocked, .protected],
            variants: [
                variant("dirty-baseline", "Preserve dirty and untracked source through shadow verification", .proofStatus, "passed"),
                variant("overlapping-path", "Report same-repository path overlap", .planStatus, "blocked"),
                variant("overlapping-symbol", "Report affected-symbol overlap", .planStatus, "blocked"),
                variant("recovery", "Restore a fault-injected single-repository transaction", .recoveryStatus, "recovered"),
                variant("stale-after-apply", "Reject the second plan after the first changes the workspace", .applyError, "stale-workspace"),
                variant("suite-plan", "Plan two repositories without applying either", .planStatus, "review"),
            ],
            proves: ["Saved plans with one project-root identity expose path and symbol overlap", "Each repository retains independent verification and publication"],
            limitations: ["No locking, scheduling, global symbol identity, or atomic cross-repository apply"]
        ),
        EngineeringScenarioDescriptor(
            id: "scaffold-declarative-recipe", proposalReference: "SA-SCENARIO-21",
            title: "Scaffold an incomplete declarative recipe package",
            summary: "Creates a hash-bound, explicitly incomplete custom-recipe and scenario skeleton only through transform plan/apply.",
            availability: .implemented, execution: .planOnly, kind: .recipe,
            recipe: "scaffold-declarative-recipe@1", transformationClass: .explicitPolicy,
            changeContract: .additive, ownership: [.inPlace],
            allowedAssessments: [.review, .blocked, .protected, .decisionsRequired],
            admissionGates: [.strictIntent, .ownership, .recipeVerifier],
            variants: [
                variant("unsigned-candidate", "Refuse scaffolding without an exact signed candidate approval", .planStatus, "decisions-required"),
            ],
            proves: ["Scaffold planning refuses unsigned candidate meaning", "Any later source publication remains inside the generic transformation boundary"],
            limitations: ["Does not infer recipe operations, approve a candidate, admit a recipe, or publish registry authority"]
        ),
    ] + memoryDescriptors

    private static let memoryDescriptors: [EngineeringScenarioDescriptor] = [
        memory(1, "memory-stored-closure-retention", "Stored closure retention chain",
               "Binds exact owner, storage, closure, and capture edges while refusing a leak claim without runtime roots.",
               ["Exact static retention edges", "No cycle when the closure is externally owned", "Semantic-identity abstention"]),
        memory(2, "memory-explicit-task-ownership", "Explicit task ownership",
               "Exercises the v2 task owner, creation, cancellation, clearing, replacement, result, capture, and inheritance contract.",
               ["Strong and weak capture policies remain explicit", "Incomplete decisions cannot emit operations", "Required result consumers are retained"],
               gates: [.strictIntent, .recipeVerifier, .cancellation]),
        memory(3, "memory-combine-cancellable-cycle", "Combine cancellable cycle",
               "Binds owner, cancellable storage, sink context, capture, and source-visible cancellation without assuming framework roots.",
               ["Exact owner-stored subscription path", "External storage refusal", "No blanket weak-self fix"]),
        memory(4, "memory-observer-lifecycle", "Observer lifecycle",
               "Records registration, token ownership, repeated registration, and removal coverage with framework limitations.",
               ["Token and selector variants are distinct", "Repeated registration is visible", "Unknown framework ownership remains advisory"]),
        memory(5, "memory-unique-transaction-resource", "Unique transaction resource",
               "Requires repository-declared terminal operations before a noncopyable transaction can become a transformation candidate.",
               ["Commit, rollback, error, and destruction decisions", "Copyable-resource refusal", "No inferred uniqueness"],
               gates: [.strictIntent, .compilerIdentity]),
        memory(6, "memory-borrowing-consuming-chain", "Borrowing and consuming forwarding chain",
               "Represents explicit parameter ownership and requires complete call sites plus matched compiler evidence before propagation.",
               ["Borrow and consume edges", "Public API protection", "Explicit-copy consequences"],
               gates: [.compilerIdentity, .recipeVerifier]),
        memory(7, "memory-cow-alias-mutate", "Copy-on-write alias then mutate",
               "Finds bounded alias-then-mutate flow without warning on unique mutation or claiming a runtime detach.",
               ["Alias identity and later mutation", "Unique-mutation negative fixture", "Compiler/runtime evidence remains separate"]),
        memory(8, "memory-exact-collection-capacity", "Exact collection capacity",
               "Exposes a mechanically visible bound while keeping eager reservation and retained capacity as explicit policy.",
               ["Exact insertion anchor", "Expression-injection refusal", "No unmeasured allocation claim"],
               gates: [.strictIntent, .recipeVerifier, .runtimeMeasurement]),
        memory(9, "memory-reusable-working-buffer", "Reusable working buffer",
               "Requires isolated ownership, reset semantics, concurrency policy, and retained-capacity bounds before buffer reuse.",
               ["State-reset contract", "Concurrency refusal", "Peak-capacity policy"],
               gates: [.runtimeMeasurement, .recipeVerifier]),
        memory(10, "memory-pointer-count-span", "Pointer-count to Span",
               "Requires exact backing lifetime, nonescape, bounds semantics, and consumer toolchain capability.",
               ["Lifetime-view representation", "Unsupported-toolchain refusal", "Unsafe-surface delta"],
               gates: [.compilerIdentity, .recipeVerifier]),
        memory(11, "memory-fixed-buffer-inline-array", "Fixed-size buffer to InlineArray",
               "Requires a compile-time count invariant and refuses runtime-variable buffer shapes.",
               ["Fixed-count decision", "Initialization semantics", "Runtime-size refusal"],
               gates: [.compilerIdentity, .recipeVerifier]),
        memory(12, "memory-strict-memory-safety-target", "Strict memory safety target",
               "Validates an exact target setting and accepted unsafe boundaries from fresh project and compiler evidence.",
               ["Exact target configuration", "Partial/stale evidence refusal", "Undeclared unsafe-site gate"],
               gates: [.compilerIdentity, .strictIntent]),
        memory(13, "memory-compiler-arc-regression", "Compiler ARC regression",
               "Compares normalized ARC sites only across byte-comparable toolchain and invocation identities.",
               ["Matched budget pass/fail", "Toolchain mismatch refusal", "Normalized site identity"],
               gates: [.compilerIdentity]),
        memory(14, "memory-runtime-peak-regression", "Runtime peak-memory regression",
               "Compares raw samples only for an exact build, fixture, environment, statistic, and repository-declared tolerance.",
               ["Minimum sample enforcement", "Environment mismatch refusal", "No default tolerance"],
               gates: [.runtimeMeasurement]),
        memory(15, "memory-intentional-strong-capture", "Intentional strong capture",
               "Proves abstention where work intentionally keeps an owner alive or no owner-storage cycle exists.",
               ["Required-work policy", "Acyclic strong-capture negative fixture", "Weak-self recommendation suppression"]),
        memory(16, "memory-unsafe-boundary-isolation", "Unsafe boundary isolation",
               "Requires safe preconditions, strict-memory-safety evidence, and no growth in public unsafe surface.",
               ["Unsafe scope inventory", "Safe contract", "No new public unsafe surface"],
               gates: [.compilerIdentity, .recipeVerifier]),
        memory(17, "memory-cache-bound-pressure", "Cache bound and memory pressure",
               "Requires explicit count or cost limits, eviction behavior, memory-pressure reaction, and correctness after eviction.",
               ["Bound policy", "Eviction correctness", "Missing-product-policy refusal"],
               gates: [.runtimeMeasurement, .recipeVerifier]),
        memory(18, "memory-autorelease-batch", "Autorelease batch boundary",
               "Requires observed Objective-C autorelease accumulation and exact surviving-object semantics.",
               ["Runtime accumulation evidence", "Scoped pool", "Pure-Swift generic recommendation refusal"],
               gates: [.runtimeMeasurement, .recipeVerifier]),
        memory(19, "memory-public-ownership-api", "Public ownership API change",
               "Challenges ownership-modifier and noncopyable public API changes against exact consumer fixtures.",
               ["Public surface delta", "Consumer build challenge", "No automatic publication"],
               gates: [.compilerIdentity, .historicalFixtures, .recipeVerifier]),
        memory(20, "memory-swiftassist-graph-dogfood", "SwiftAssist ownership-graph dogfood",
               "Proves indexed, batched graph construction and async access against a large fixture without claiming neutral measurements as wins.",
               ["Result equivalence", "No semaphore bridge", "Compiler/runtime measurements disclose neutral outcomes"],
               gates: [.runtimeMeasurement]),
    ]

    private static func memory(
        _ number: Int,
        _ id: String,
        _ title: String,
        _ summary: String,
        _ proves: [String],
        gates: [ScenarioAdmissionGate] = []
    ) -> EngineeringScenarioDescriptor {
        EngineeringScenarioDescriptor(
            id: id,
            proposalReference: String(format: "SA-MEM-%02d", number),
            title: title,
            summary: summary,
            availability: .implemented,
            execution: .platform,
            kind: .platform,
            allowedAssessments: [.review, .decisionsRequired, .blocked],
            admissionGates: gates,
            variants: [
                variant("negative", "Exercise the nearest non-finding or non-regression case", .planStatus, "advisory"),
                variant("positive", "Exercise the exact supported evidence contract", .proofStatus, "passed"),
                variant("refusal", "Refuse stale, ambiguous, unsupported, or incomplete evidence", .planStatus, "unassessable"),
            ],
            proves: proves,
            limitations: [
                "Platform scenario authority is exercised by focused tests; it grants no source mutation authority."
            ]
        )
    }

    private static func proposed(
        number: Int,
        id: String,
        recipe: String,
        title: String,
        class transformationClass: TransformationClass,
        contract: ChangeContract,
        ownership: [SourceOwnershipMode],
        availability: ScenarioAvailability = .recipeCandidate,
        gates: [ScenarioAdmissionGate],
        summary: String
    ) -> EngineeringScenarioDescriptor {
        EngineeringScenarioDescriptor(
            id: id,
            proposalReference: String(format: "SA-SCENARIO-%02d", number),
            title: title,
            summary: summary,
            availability: availability == .recipeCandidate ? .implemented : availability,
            execution: availability == .recipeCandidate ? .planApply : .planOnly,
            kind: .recipe,
            recipe: recipe,
            transformationClass: transformationClass,
            changeContract: contract,
            ownership: ownership,
            allowedAssessments: reviewAssessments,
            admissionGates: gates,
            variants: availability == .recipeCandidate
                ? [
                    variant("abstention", "Refuse an unsupported or incomplete bounded shape", .planStatus, "decisions-required"),
                    variant("success", "Plan and verify the admitted bounded shape", .proofStatus, "passed"),
                ]
                : [
                    variant("complete-packet", "Block mutation after all decisions until the evidence gate exists", .planStatus, "blocked"),
                    variant("decision-packet", "Return the missing typed semantic decisions", .planStatus, "decisions-required"),
                ],
            proves: availability == .recipeCandidate
                ? ["The admitted bounded recipe plans deterministically and passes its recipe-specific verifier"]
                : ["The typed evidence packet is executable while source mutation remains impossible"],
            limitations: availability == .recipeCandidate
                ? ["Only the explicitly admitted v1 shape is supported"]
                : ["This evidence-milestone recipe never emits source operations"]
        )
    }
}
