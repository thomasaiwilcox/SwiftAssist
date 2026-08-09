import Foundation

/// The strength of evidence behind a finding.
public enum EvidenceTier: String, Codable, CaseIterable, Sendable {
    /// The matched condition is mechanically proven by the declared provenance.
    case deterministic
    /// The matched condition is a review lead and must never gate CI.
    case advisory
}

/// The strongest analysis layer used to produce a finding.
public enum FindingProvenance: String, Codable, CaseIterable, Sendable {
    case syntax
    case semantic
    case compiler
    case compilerOwnership = "compiler-ownership"
    case runtimeMemory = "runtime-memory"
    case index
    case projectGraph = "project-graph"
}

/// Analysis facilities a rule may require before it can run honestly.
public enum AnalysisCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case syntax
    case semantic
    case compiler
    case compilerOwnership = "compiler-ownership"
    case runtimeMemory = "runtime-memory"
    case index
    case projectGraph = "project-graph"
    case projectEvidence = "project-evidence"
}

/// The value type accepted by a rule option.
public enum RuleOptionValueType: String, Codable, Sendable {
    case string
    case integer
    case double
    case boolean
    case stringArray = "string-array"
}

/// A configuration option declared by a rule.
public struct RuleOptionDescriptor: Codable, Hashable, Sendable {
    public let name: String
    public let type: RuleOptionValueType
    public let defaultValue: ConfigurationValue?
    public let allowedValues: [String]

    public init(
        name: String,
        type: RuleOptionValueType,
        defaultValue: ConfigurationValue? = nil,
        allowedValues: [String] = []
    ) {
        self.name = name
        self.type = type
        self.defaultValue = defaultValue
        self.allowedValues = allowedValues
    }
}

/// Whether a rule may provide a source edit.
public enum RuleFixPolicy: String, Codable, Sendable {
    case none
    case equivalentOnly = "equivalent-only"
    case reviewOnly = "review-only"
}

/// Immutable public metadata for one rule.
public struct RuleDescriptor: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let category: RuleCategory
    public let evidence: EvidenceTier
    public let provenance: FindingProvenance
    public let requiredCapabilities: Set<AnalysisCapability>
    public let defaultSeverity: DiagnosticSeverity
    public let enabledByDefault: Bool
    public let options: [RuleOptionDescriptor]
    public let fixPolicy: RuleFixPolicy
    public let applicableSourceRoles: Set<SourceRole>

    public init(
        id: String,
        name: String,
        description: String,
        category: RuleCategory,
        evidence: EvidenceTier,
        provenance: FindingProvenance,
        requiredCapabilities: Set<AnalysisCapability>,
        defaultSeverity: DiagnosticSeverity,
        enabledByDefault: Bool,
        options: [RuleOptionDescriptor] = [],
        fixPolicy: RuleFixPolicy = .none,
        applicableSourceRoles: Set<SourceRole> = Set(SourceRole.allCases)
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.category = category
        self.evidence = evidence
        self.provenance = provenance
        self.requiredCapabilities = requiredCapabilities
        self.defaultSeverity = defaultSeverity
        self.enabledByDefault = enabledByDefault
        self.options = options
        self.fixPolicy = fixPolicy
        self.applicableSourceRoles = applicableSourceRoles
    }

    public var gateable: Bool {
        evidence == .deterministic
    }
}

public extension RuleDescriptor {
    private enum CodingKeys: String, CodingKey {
        case id, name, description, category, evidence, provenance, requiredCapabilities
        case defaultSeverity, enabledByDefault, options, fixPolicy
        case applicableSourceRoles
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(String.self, forKey: .id),
            name: container.decode(String.self, forKey: .name),
            description: container.decode(String.self, forKey: .description),
            category: container.decode(RuleCategory.self, forKey: .category),
            evidence: container.decode(EvidenceTier.self, forKey: .evidence),
            provenance: container.decode(FindingProvenance.self, forKey: .provenance),
            requiredCapabilities: Set(
                container.decode([AnalysisCapability].self, forKey: .requiredCapabilities)
            ),
            defaultSeverity: container.decode(DiagnosticSeverity.self, forKey: .defaultSeverity),
            enabledByDefault: container.decode(Bool.self, forKey: .enabledByDefault),
            options: container.decode([RuleOptionDescriptor].self, forKey: .options),
            fixPolicy: container.decode(RuleFixPolicy.self, forKey: .fixPolicy),
            applicableSourceRoles: Set(
                container.decodeIfPresent(
                    [SourceRole].self,
                    forKey: .applicableSourceRoles
                ) ?? SourceRole.allCases
            )
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(description, forKey: .description)
        try container.encode(category, forKey: .category)
        try container.encode(evidence, forKey: .evidence)
        try container.encode(provenance, forKey: .provenance)
        try container.encode(requiredCapabilities.sorted { $0.rawValue < $1.rawValue }, forKey: .requiredCapabilities)
        try container.encode(defaultSeverity, forKey: .defaultSeverity)
        try container.encode(enabledByDefault, forKey: .enabledByDefault)
        try container.encode(options.sorted { $0.name < $1.name }, forKey: .options)
        try container.encode(fixPolicy, forKey: .fixPolicy)
        try container.encode(
            applicableSourceRoles.sorted { $0.rawValue < $1.rawValue },
            forKey: .applicableSourceRoles
        )
    }
}

/// Why a rule abstained from an analysis run.
public struct SkippedRule: Codable, Hashable, Sendable {
    public let ruleId: String
    public let missingCapabilities: Set<AnalysisCapability>
    public let reason: String

    public init(ruleId: String, missingCapabilities: Set<AnalysisCapability>, reason: String) {
        self.ruleId = ruleId
        self.missingCapabilities = missingCapabilities
        self.reason = reason
    }
}

public extension SkippedRule {
    private enum CodingKeys: String, CodingKey {
        case ruleId, missingCapabilities, reason
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            ruleId: container.decode(String.self, forKey: .ruleId),
            missingCapabilities: Set(
                container.decode([AnalysisCapability].self, forKey: .missingCapabilities)
            ),
            reason: container.decode(String.self, forKey: .reason)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ruleId, forKey: .ruleId)
        try container.encode(
            missingCapabilities.sorted { $0.rawValue < $1.rawValue },
            forKey: .missingCapabilities
        )
        try container.encode(reason, forKey: .reason)
    }
}

public enum RuleRegistryError: Error, LocalizedError, Equatable {
    case invalidIdentifier(String)
    case duplicateIdentifier(String)
    case duplicateRuleType(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidIdentifier(id):
            return "Rule ID '\(id)' must use lowercase kebab-case."
        case let .duplicateIdentifier(id):
            return "Rule ID '\(id)' is registered more than once."
        case let .duplicateRuleType(type):
            return "Rule type '\(type)' is registered more than once."
        }
    }
}

enum RuleDescriptorValidationError: Error, LocalizedError, Equatable {
    case identifierMismatch(ruleId: String, descriptorId: String)
    case duplicateOption(ruleId: String, option: String)
    case invalidOptionDefault(ruleId: String, option: String, expected: RuleOptionValueType)

    var errorDescription: String? {
        switch self {
        case .identifierMismatch(let ruleId, let descriptorId):
            "Rule '\(ruleId)' publishes descriptor ID '\(descriptorId)'."
        case .duplicateOption(let ruleId, let option):
            "Rule '\(ruleId)' publishes option '\(option)' more than once."
        case .invalidOptionDefault(let ruleId, let option, let expected):
            "Rule '\(ruleId)' option '\(option)' has a default that is not \(expected.rawValue)."
        }
    }
}

/// Validated, immutable rule registry used by the engine and documentation.
public struct RuleRegistry: Sendable {
    public let rules: [Rule]
    public let descriptors: [RuleDescriptor]
    private let descriptorsByIdentifier: [String: RuleDescriptor]

    public init(rules: [Rule]) throws {
        var identifiers = Set<String>()
        var typeNames = Set<String>()
        var descriptors: [RuleDescriptor] = []

        for rule in rules {
            let typeName = String(reflecting: type(of: rule))
            guard typeNames.insert(typeName).inserted else {
                throw RuleRegistryError.duplicateRuleType(typeName)
            }

            guard Self.isKebabCase(rule.id) else {
                throw RuleRegistryError.invalidIdentifier(rule.id)
            }
            guard identifiers.insert(rule.id).inserted else {
                throw RuleRegistryError.duplicateIdentifier(rule.id)
            }

            let descriptor = rule.descriptor
            guard descriptor.id == rule.id else {
                throw RuleDescriptorValidationError.identifierMismatch(
                    ruleId: rule.id,
                    descriptorId: descriptor.id
                )
            }
            var optionNames = Set<String>()
            for option in descriptor.options {
                guard optionNames.insert(option.name).inserted else {
                    throw RuleDescriptorValidationError.duplicateOption(
                        ruleId: rule.id,
                        option: option.name
                    )
                }
                if let defaultValue = option.defaultValue,
                   !defaultValue.matches(option.type) {
                    throw RuleDescriptorValidationError.invalidOptionDefault(
                        ruleId: rule.id,
                        option: option.name,
                        expected: option.type
                    )
                }
            }
            descriptors.append(descriptor)
        }

        self.rules = rules
        self.descriptors = descriptors.sorted { $0.id < $1.id }
        descriptorsByIdentifier = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.id, $0) })
    }

    public func descriptor(for identifier: String) -> RuleDescriptor? {
        descriptorsByIdentifier[identifier]
    }

    public var fingerprint: String {
        descriptors.map { descriptor in
            let capabilities = descriptor.requiredCapabilities.map(\.rawValue).sorted().joined(separator: ",")
            let options = descriptor.options
                .sorted { $0.name < $1.name }
                .map { option in
                    "\(option.name)=\(option.type.rawValue)=\(option.defaultValue?.asString ?? "")=\(option.allowedValues.sorted().joined(separator: ","))"
                }
                .joined(separator: ";")
            return [
                descriptor.id,
                descriptor.name,
                descriptor.description,
                descriptor.category.rawValue,
                descriptor.evidence.rawValue,
                descriptor.provenance.rawValue,
                capabilities,
                descriptor.defaultSeverity.rawValue,
                String(descriptor.enabledByDefault),
                descriptor.fixPolicy.rawValue,
                descriptor.applicableSourceRoles.map(\.rawValue).sorted().joined(separator: ","),
                options
            ].joined(separator: ":")
        }.joined(separator: "|")
    }

    private static func isKebabCase(_ identifier: String) -> Bool {
        guard !identifier.isEmpty,
              identifier.first?.isLowercase == true,
              let last = identifier.last,
              last.isLetter || last.isNumber
        else {
            return false
        }
        return identifier.allSatisfy { character in
            character.isLowercase || character.isNumber || character == "-"
        } && !identifier.contains("--")
    }
}
