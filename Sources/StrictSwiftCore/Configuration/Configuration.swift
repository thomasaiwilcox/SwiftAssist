import Foundation
import Yams
import SystemPackage

/// Main configuration for StrictSwift analysis
public struct Configuration: Equatable, Sendable {
    public static let currentSchemaVersion = 2
    /// Configuration schema. Files must declare exactly version 2.
    public let schema: Int
    /// Profile being used
    public let profile: Profile
    /// Rule configurations
    public let rules: RulesConfiguration
    /// Baseline configuration
    public let baseline: BaselineConfiguration?
    /// Paths to include
    public let include: [String]
    /// Paths to exclude
    public let exclude: [String]
    /// Maximum number of parallel jobs
    public let maxJobs: Int
    /// Advanced configuration with granular control
    public let advanced: AdvancedConfiguration
    /// Whether to use enhanced graph-based rules (requires cross-file analysis)
    public let useEnhancedRules: Bool
    /// Semantic analysis mode for type resolution
    public let semanticMode: SemanticMode?
    /// Whether to fail if semantic mode can't be satisfied (CI gate)
    public let semanticStrict: Bool?
    /// Per-rule semantic mode overrides
    public let perRuleSemanticModes: [String: SemanticMode]?
    /// Per-rule semantic strict overrides
    public let perRuleSemanticStrict: [String: Bool]?
    /// Capabilities that must be present or analysis fails before rules execute.
    public let requiredCapabilities: Set<AnalysisCapability>
    /// Optional schema-v2 compiler evidence manifest. Relative paths resolve
    /// from the analysis project root.
    public let compilerEvidence: String?
    /// Optional schema-v2 Apple project evidence manifest. Relative paths
    /// resolve from the analysis project root.
    public let projectEvidence: String?
    /// Deterministic multi-file recomposition policy.
    public let recomposition: RecompositionConfiguration

    public init(
        schema: Int = Configuration.currentSchemaVersion,
        profile: Profile = .standard,
        rules: RulesConfiguration = RulesConfiguration.default,
        baseline: BaselineConfiguration? = nil,
        include: [String] = [],
        exclude: [String] = [],
        maxJobs: Int = ProcessInfo.processInfo.processorCount,
        advanced: AdvancedConfiguration = AdvancedConfiguration(),
        useEnhancedRules: Bool = false,
        semanticMode: SemanticMode? = nil,
        semanticStrict: Bool? = nil,
        perRuleSemanticModes: [String: SemanticMode]? = nil,
        perRuleSemanticStrict: [String: Bool]? = nil,
        requiredCapabilities: Set<AnalysisCapability> = [],
        compilerEvidence: String? = nil,
        projectEvidence: String? = nil,
        recomposition: RecompositionConfiguration = RecompositionConfiguration()
    ) {
        self.schema = schema
        self.profile = profile
        self.rules = rules
        self.baseline = baseline
        self.include = include
        self.exclude = exclude
        self.maxJobs = maxJobs
        self.advanced = advanced
        self.useEnhancedRules = useEnhancedRules
        self.semanticMode = semanticMode
        self.semanticStrict = semanticStrict
        self.perRuleSemanticModes = perRuleSemanticModes
        self.perRuleSemanticStrict = perRuleSemanticStrict
        self.requiredCapabilities = requiredCapabilities
        self.compilerEvidence = compilerEvidence
        self.projectEvidence = projectEvidence
        self.recomposition = recomposition
    }
}

// Custom Codable implementation to use defaults for missing keys
extension Configuration: Codable {
    private enum CodingKeys: String, CodingKey {
        case schema, profile, rules, baseline, include, exclude, maxJobs, advanced, useEnhancedRules
        case semanticMode, semanticStrict, perRuleSemanticModes, perRuleSemanticStrict
        case requiredCapabilities, compilerEvidence, projectEvidence, recomposition
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        guard container.contains(.schema) else {
            throw ConfigurationError.missingSchemaVersion
        }
        let schema = try container.decode(Int.self, forKey: .schema)
        guard schema == Self.currentSchemaVersion else {
            throw ConfigurationError.unsupportedSchemaVersion(schema)
        }
        self.schema = schema
        self.profile = try container.decodeIfPresent(Profile.self, forKey: .profile) ?? .standard
        self.rules = try container.decodeIfPresent(RulesConfiguration.self, forKey: .rules) ?? .default
        self.baseline = try container.decodeIfPresent(BaselineConfiguration.self, forKey: .baseline)
        self.include = try container.decodeIfPresent([String].self, forKey: .include) ?? []
        self.exclude = try container.decodeIfPresent([String].self, forKey: .exclude) ?? []
        self.maxJobs = try container.decodeIfPresent(Int.self, forKey: .maxJobs) ?? ProcessInfo.processInfo.processorCount
        self.advanced = try container.decodeIfPresent(AdvancedConfiguration.self, forKey: .advanced) ?? AdvancedConfiguration()
        self.useEnhancedRules = try container.decodeIfPresent(Bool.self, forKey: .useEnhancedRules) ?? false
        self.semanticMode = try container.decodeIfPresent(SemanticMode.self, forKey: .semanticMode)
        self.semanticStrict = try container.decodeIfPresent(Bool.self, forKey: .semanticStrict)
        self.perRuleSemanticModes = try container.decodeIfPresent([String: SemanticMode].self, forKey: .perRuleSemanticModes)
        self.perRuleSemanticStrict = try container.decodeIfPresent([String: Bool].self, forKey: .perRuleSemanticStrict)
        self.requiredCapabilities = try container.decodeIfPresent(Set<AnalysisCapability>.self, forKey: .requiredCapabilities) ?? []
        self.compilerEvidence = try container.decodeIfPresent(String.self, forKey: .compilerEvidence)
        self.projectEvidence = try container.decodeIfPresent(String.self, forKey: .projectEvidence)
        self.recomposition = try container.decodeIfPresent(
            RecompositionConfiguration.self,
            forKey: .recomposition
        ) ?? RecompositionConfiguration()
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(profile, forKey: .profile)
        try container.encode(rules, forKey: .rules)
        try container.encodeIfPresent(baseline, forKey: .baseline)
        try container.encode(include, forKey: .include)
        try container.encode(exclude, forKey: .exclude)
        try container.encode(maxJobs, forKey: .maxJobs)
        try container.encode(advanced, forKey: .advanced)
        try container.encode(useEnhancedRules, forKey: .useEnhancedRules)
        try container.encodeIfPresent(semanticMode, forKey: .semanticMode)
        try container.encodeIfPresent(semanticStrict, forKey: .semanticStrict)
        try container.encodeIfPresent(perRuleSemanticModes, forKey: .perRuleSemanticModes)
        try container.encodeIfPresent(perRuleSemanticStrict, forKey: .perRuleSemanticStrict)
        try container.encode(
            requiredCapabilities.sorted { $0.rawValue < $1.rawValue },
            forKey: .requiredCapabilities
        )
        try container.encodeIfPresent(compilerEvidence, forKey: .compilerEvidence)
        try container.encodeIfPresent(projectEvidence, forKey: .projectEvidence)
        try container.encode(recomposition, forKey: .recomposition)
    }
}

extension Configuration {
    public static let `default` = Configuration()

    /// Load configuration from file
    public static func load(from url: URL) throws -> Configuration {
        let data = try Data(contentsOf: url)
        try validateSchemaDeclaration(in: data)
        let decoder = YAMLDecoder()
        let configuration = try decoder.decode(Configuration.self, from: data)
        try configuration.validate()
        return configuration
    }

    /// Check the schema before decoding the full document so Yams cannot wrap
    /// these public contract errors in an opaque `DecodingError`.
    private static func validateSchemaDeclaration(in data: Data) throws {
        guard let yaml = String(data: data, encoding: .utf8),
              let document = try Yams.load(yaml: yaml) as? [String: Any] else {
            return
        }
        try rejectUnknownKeys(
            in: document,
            allowed: [
                "schema", "profile", "rules", "baseline", "include", "exclude", "maxJobs",
                "advanced", "useEnhancedRules", "semanticMode", "semanticStrict",
                "perRuleSemanticModes", "perRuleSemanticStrict", "requiredCapabilities",
                "compilerEvidence", "projectEvidence", "recomposition"
            ],
            path: "configuration"
        )
        try validateKnownNestedKeys(in: document)
        guard let schema = document["schema"] else {
            throw ConfigurationError.missingSchemaVersion
        }
        if let integerSchema = schema as? Int,
           integerSchema != currentSchemaVersion {
            throw ConfigurationError.unsupportedSchemaVersion(integerSchema)
        }
    }

    private static func validateKnownNestedKeys(in document: [String: Any]) throws {
        try validateBaselineKeys(in: document)
        try validateRuleKeys(in: document)
        try validateAdvancedKeys(in: document)
        try validateRecompositionKeys(in: document)
    }

    private static func validateBaselineKeys(in document: [String: Any]) throws {
        guard let baseline = document["baseline"] as? [String: Any] else { return }
        try rejectUnknownKeys(
            in: baseline,
            allowed: ["schemaVersion", "created", "expires", "violations"],
            path: "baseline"
        )
        guard let violations = baseline["violations"] as? [[String: Any]] else { return }
        for (index, violation) in violations.enumerated() {
            try rejectUnknownKeys(
                in: violation,
                allowed: ["ruleId", "file", "line", "fingerprint", "stableId", "sourceRole"],
                path: "baseline.violations[\(index)]"
            )
        }
    }

    private static func validateRuleKeys(in document: [String: Any]) throws {
        guard let rules = document["rules"] as? [String: Any] else { return }
        let categories: Set<String> = [
            "memory", "concurrency", "architecture", "safety", "performance",
            "complexity", "monolith", "dependency", "security", "testing", "duplication"
        ]
        try rejectUnknownKeys(in: rules, allowed: categories, path: "rules")
        for (category, value) in rules {
            guard let settings = value as? [String: Any] else { continue }
            try rejectUnknownKeys(
                in: settings,
                allowed: ["severity", "enabled", "options"],
                path: "rules.\(category)"
            )
        }
    }

    private static func validateAdvancedKeys(in document: [String: Any]) throws {
        guard let advanced = document["advanced"] as? [String: Any] else { return }
        try rejectUnknownKeys(
            in: advanced,
            allowed: [
                "ruleSettings", "conditionalSettings", "thresholds",
                "performanceSettings", "scopeSettings"
            ],
            path: "advanced"
        )
        if let ruleSettings = advanced["ruleSettings"] as? [String: Any] {
            try validateRuleSettingMappings(ruleSettings, path: "advanced.ruleSettings")
        }
        try validateConditionalSettings(in: advanced)
        try validateAdvancedSettings(in: advanced)
    }

    private static func validateConditionalSettings(in advanced: [String: Any]) throws {
        guard let conditionals = advanced["conditionalSettings"] as? [[String: Any]] else { return }
        for (index, conditional) in conditionals.enumerated() {
            let path = "advanced.conditionalSettings[\(index)]"
            try rejectUnknownKeys(
                in: conditional,
                allowed: ["name", "condition", "ruleOverrides", "priority"],
                path: path
            )
            if let overrides = conditional["ruleOverrides"] as? [String: Any] {
                try validateRuleSettingMappings(overrides, path: "\(path).ruleOverrides")
            }
        }
    }

    private static func validateAdvancedSettings(in advanced: [String: Any]) throws {
        if let thresholds = advanced["thresholds"] as? [String: Any] {
            try rejectUnknownKeys(
                in: thresholds,
                allowed: [
                    "maxCyclomaticComplexity", "maxMethodLength", "maxTypeComplexity",
                    "maxNestingDepth", "maxParameterCount", "maxPropertyCount", "maxFileLength"
                ],
                path: "advanced.thresholds"
            )
        }
        if let performance = advanced["performanceSettings"] as? [String: Any] {
            try rejectUnknownKeys(
                in: performance,
                allowed: [
                    "enableParallelAnalysis", "maxParallelFiles", "memoryThresholdMB",
                    "enableIncrementalAnalysis", "cacheAnalysisResults", "analysisTimeoutSeconds"
                ],
                path: "advanced.performanceSettings"
            )
        }
        if let scope = advanced["scopeSettings"] as? [String: Any] {
            try validateScopeSettings(scope)
        }
    }

    private static func validateScopeSettings(_ scope: [String: Any]) throws {
        try rejectUnknownKeys(
            in: scope,
            allowed: [
                "scope", "testPolicy", "roleMappings", "analyzeTests",
                "analyzeExtensions", "analyzeGeneratedCode",
                "minFileSizeLines", "maxFileSizeLines", "excludeEmptyFiles", "excludeVendorCode"
            ],
            path: "advanced.scopeSettings"
        )
        if scope["scope"] != nil, scope["analyzeTests"] != nil {
            throw ConfigurationError.invalidRuleConfiguration(
                "advanced.scopeSettings cannot contain both 'scope' and deprecated 'analyzeTests'"
            )
        }
        guard let mappings = scope["roleMappings"] as? [[String: Any]] else { return }
        for (index, mapping) in mappings.enumerated() {
            try rejectUnknownKeys(
                in: mapping,
                allowed: ["role", "paths"],
                path: "advanced.scopeSettings.roleMappings[\(index)]"
            )
        }
    }

    private static func validateRecompositionKeys(in document: [String: Any]) throws {
        guard let recomposition = document["recomposition"] as? [String: Any] else { return }
        try rejectUnknownKeys(
            in: recomposition,
            allowed: [
                "inference", "minimumFragments", "maximumOutputLines",
                "rewriteLayoutComments", "protectedPaths", "protectedSymbols",
                "families", "verification"
            ],
            path: "recomposition"
        )
        if let families = recomposition["families"] as? [[String: Any]] {
            try validateRecompositionFamilies(families)
        }
        if let verification = recomposition["verification"] as? [String: Any] {
            try validateRecompositionVerification(verification)
        }
    }

    private static func validateRecompositionFamilies(_ families: [[String: Any]]) throws {
        for (index, family) in families.enumerated() {
            try rejectUnknownKeys(
                in: family,
                allowed: ["id", "target", "owner", "destination", "include", "exclude", "policy"],
                path: "recomposition.families[\(index)]"
            )
        }
    }

    private static func validateRecompositionVerification(
        _ verification: [String: Any]
    ) throws {
        try rejectUnknownKeys(
            in: verification,
            allowed: [
                "requireBuild", "requireTests", "requireAPIStability",
                "requireStrictSwift", "allowMissingTests", "commands"
            ],
            path: "recomposition.verification"
        )
        guard let commands = verification["commands"] as? [[String: Any]] else { return }
        for (index, command) in commands.enumerated() {
            try rejectUnknownKeys(
                in: command,
                allowed: [
                    "name", "executable", "arguments",
                    "workingDirectory", "environment", "timeoutSeconds"
                ],
                path: "recomposition.verification.commands[\(index)]"
            )
        }
    }

    private static func validateRuleSettingMappings(
        _ mappings: [String: Any],
        path: String
    ) throws {
        for (ruleID, value) in mappings {
            guard let settings = value as? [String: Any] else { continue }
            try rejectUnknownKeys(
                in: settings,
                allowed: ["ruleId", "enabled", "severity", "parameters", "filePatterns"],
                path: "\(path).\(ruleID)"
            )
            if let filePatterns = settings["filePatterns"] as? [String: Any] {
                try rejectUnknownKeys(
                    in: filePatterns,
                    allowed: ["include", "exclude", "excludeTestFiles", "excludeGeneratedFiles"],
                    path: "\(path).\(ruleID).filePatterns"
                )
            }
        }
    }

    private static func rejectUnknownKeys(
        in mapping: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let key = mapping.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw ConfigurationError.unknownConfigurationKey("\(path).\(key)")
        }
    }

    /// Load configuration or use explicit profile defaults when no file exists.
    /// Malformed and obsolete files are errors; v2 never silently falls back.
    public static func load(
        from url: URL?,
        profile: Profile = .standard,
        overrideProfile: Bool = false
    ) throws -> Configuration {
        guard let url else {
            return profile.configuration
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ConfigurationError.fileNotFound(url.path)
        }

        let config = try load(from: url)
        let selectedProfile = overrideProfile ? profile : config.profile
        return Configuration(
            schema: config.schema,
            profile: selectedProfile,
            rules: mergeWithProfile(config.rules, profile: selectedProfile),
            baseline: config.baseline,
            include: config.include.isEmpty ? selectedProfile.configuration.include : config.include,
            exclude: config.exclude.isEmpty ? selectedProfile.configuration.exclude : config.exclude,
            maxJobs: config.maxJobs > 0 ? config.maxJobs : selectedProfile.configuration.maxJobs,
            advanced: config.advanced,
            useEnhancedRules: config.useEnhancedRules,
            semanticMode: config.semanticMode,
            semanticStrict: config.semanticStrict,
            perRuleSemanticModes: config.perRuleSemanticModes,
            perRuleSemanticStrict: config.perRuleSemanticStrict,
            requiredCapabilities: config.requiredCapabilities,
            compilerEvidence: config.compilerEvidence,
            projectEvidence: config.projectEvidence,
            recomposition: config.recomposition
        )
    }

    /// Save configuration to file
    public func save(to url: URL) throws {
        try validate()
        let encoder = YAMLEncoder()
        let yaml = try encoder.encode(self)
        try yaml.write(to: url, atomically: true, encoding: .utf8)
    }
    
    /// Auto-discovers SwiftAssist configuration, preferring the v3 namespace
    /// while retaining StrictSwift v2 paths during the compatibility window.
    /// - Parameter directory: The directory to search in
    /// - Returns: URL to the found configuration file, or nil if not found
    public static func discover(in directory: URL) -> URL? {
        let configNames = [
            ".swiftassist.yml",
            ".swiftassist.yaml",
            "swiftassist.yml",
            "swiftassist.yaml",
            ".swiftassist/config.yml",
            ".swiftassist/config.yaml",
            ".strictswift.yml",
            ".strictswift.yaml",
            "strictswift.yml",
            "strictswift.yaml",
            ".strictswift/config.yml",
            ".strictswift/config.yaml"
        ]
        
        for name in configNames {
            let configURL = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: configURL.path) {
                return configURL
            }
        }
        
        return nil
    }
    
    /// Auto-discover and load configuration from a directory
    /// - Parameters:
    ///   - directory: The directory to search in
    ///   - fallbackProfile: Profile to use if no configuration is found
    /// - Returns: Loaded configuration or profile defaults
    public static func discoverAndLoad(
        in directory: URL,
        fallbackProfile: Profile = .standard
    ) throws -> Configuration {
        guard let configURL = discover(in: directory) else {
            StrictSwiftLogger.info("No configuration file found, using \(fallbackProfile) profile")
            return fallbackProfile.configuration
        }
        
        StrictSwiftLogger.info("Found configuration at \(configURL.path)")
        return try load(from: configURL, profile: fallbackProfile)
    }

    /// Validate configuration
    public func validate() throws {
        guard schema == Self.currentSchemaVersion else {
            throw ConfigurationError.unsupportedSchemaVersion(schema)
        }
        guard maxJobs > 0 else {
            throw ConfigurationError.invalidMaxJobs
        }
        try baseline?.validate()

        // Validate include/exclude patterns
        for pattern in include + exclude {
            guard !pattern.isEmpty else {
                throw ConfigurationError.emptyPattern
            }
        }
        if let compilerEvidence,
           compilerEvidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ConfigurationError.invalidCompilerEvidencePath
        }
        if let projectEvidence,
           projectEvidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ConfigurationError.invalidProjectEvidencePath
        }

        // Validate advanced configuration
        try validateAdvancedConfiguration()
        try validateCategoryOptions()
        try validateRuleIdentifiersAndOptions()
        try recomposition.validate()
    }

    private func validateCategoryOptions() throws {
        let categories: [(String, RuleConfiguration)] = [
            ("memory", rules.memory),
            ("concurrency", rules.concurrency),
            ("architecture", rules.architecture),
            ("safety", rules.safety),
            ("performance", rules.performance),
            ("complexity", rules.complexity),
            ("monolith", rules.monolith),
            ("dependency", rules.dependency),
            ("security", rules.security),
            ("testing", rules.testing)
        ]
        if let category = categories.first(where: { !$0.1.options.isEmpty })?.0 {
            throw ConfigurationError.invalidRuleConfiguration(
                "Category-level options under rules.\(category) are unsupported in schema v2; " +
                "declare typed options under advanced.ruleSettings.<rule-id>.parameters."
            )
        }
    }

    private func validateRuleIdentifiersAndOptions() throws {
        let registry = RuleEngine.defaultRegistry
        let conditionalIdentifiers = advanced.conditionalSettings.flatMap { $0.ruleOverrides.keys }
        let configuredRuleIdentifiers = Set(advanced.ruleSettings.keys)
            .union(perRuleSemanticModes?.keys ?? Dictionary<String, SemanticMode>().keys)
            .union(perRuleSemanticStrict?.keys ?? Dictionary<String, Bool>().keys)
            .union(conditionalIdentifiers)

        for identifier in configuredRuleIdentifiers.sorted() {
            guard let descriptor = registry.descriptor(for: identifier) else {
                throw ConfigurationError.unknownRuleIdentifier(identifier)
            }
            if let settings = advanced.ruleSettings[identifier] {
                try validate(settings: settings, for: descriptor)
            }
            for conditional in advanced.conditionalSettings {
                if let settings = conditional.ruleOverrides[identifier] {
                    try validate(settings: settings, for: descriptor)
                }
            }
        }
    }

    private func validate(settings: RuleSpecificConfiguration, for descriptor: RuleDescriptor) throws {
        if !settings.ruleId.isEmpty, settings.ruleId != descriptor.id {
            throw ConfigurationError.invalidRuleConfiguration(
                "Rule setting key '\(descriptor.id)' contains mismatched ruleId '\(settings.ruleId)'."
            )
        }

        let optionsByName = Dictionary(uniqueKeysWithValues: descriptor.options.map { ($0.name, $0) })
        for (name, value) in settings.parameters.sorted(by: { $0.key < $1.key }) {
            guard let option = optionsByName[name] else {
                throw ConfigurationError.invalidRuleOption(ruleId: descriptor.id, option: name)
            }
            try Self.validate(value: value, option: option, ruleId: descriptor.id)
        }
    }

    private static func validate(
        value: ConfigurationValue,
        option: RuleOptionDescriptor,
        ruleId: String
    ) throws {
        try require(value.matches(option.type), ruleId: ruleId, option: option.name, expected: option.type.rawValue)
        if option.type == .stringArray {
            let allNonEmpty = value.stringArray.allSatisfy {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            try require(allNonEmpty, ruleId: ruleId, option: option.name, expected: "an array of non-empty strings")
        }
        try validateSecurityOption(value, option: option.name, ruleId: ruleId)
        try validateMetricOption(value, option: option.name, ruleId: ruleId)
        try validatePolicyOption(value, option: option.name, ruleId: ruleId)
        try validateUnsafeOperationOption(value, option: option.name, ruleId: ruleId)
        try validateAllowedValues(value, option: option, ruleId: ruleId)
    }

    private static func validateSecurityOption(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        guard ruleId == "insecure-crypto", option == "prohibitedCryptoAPIs" else { return }
        try require(
            value.stringArray.allSatisfy(isValidQualifiedAPIName),
            ruleId: ruleId,
            option: option,
            expected: "module-qualified API names"
        )
    }

    private static func validateMetricOption(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        if option == "instabilityThreshold" {
            let threshold: Double
            switch value {
            case .doubleValue(let number): threshold = number
            case .integerValue(let number): threshold = Double(number)
            default: threshold = .nan
            }
            try require(
                (0.0...1.0).contains(threshold),
                ruleId: ruleId,
                option: option,
                expected: "a number from 0.0 through 1.0"
            )
        }
        if option == "minimumStructuralSimilarity" || option == "minimumBehavioralSimilarity" {
            let threshold: Double
            switch value {
            case .doubleValue(let number): threshold = number
            case .integerValue(let number): threshold = Double(number)
            default: threshold = .nan
            }
            try require(
                (0.0...1.0).contains(threshold),
                ruleId: ruleId,
                option: option,
                expected: "a number from 0.0 through 1.0"
            )
        }
        if option == "minimumTokens" || option == "minimumStatements" {
            let minimum: Int
            if case .integerValue(let number) = value {
                minimum = number
            } else {
                minimum = 0
            }
            try require(
                minimum > 0,
                ruleId: ruleId,
                option: option,
                expected: "an integer greater than zero"
            )
        }
        guard option.hasPrefix("max") else { return }
        switch value {
        case .integerValue(let number):
            try require(number > 0, ruleId: ruleId, option: option, expected: "an integer greater than zero")
        case .doubleValue(let number):
            try require(number > 0, ruleId: ruleId, option: option, expected: "a number greater than zero")
        default:
            break
        }
    }

    private static func validatePolicyOption(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        let mappingOptions: Set<String> = [
            "sourceLayerMappings", "moduleLayerMappings", "sourceModuleMappings"
        ]
        if mappingOptions.contains(option) {
            try require(
                value.stringArray.allSatisfy(ConfiguredDependencyPolicy.isValidMapping),
                ruleId: ruleId,
                option: option,
                expected: "entries in the form pattern=name"
            )
        }
        let edgeOptions: Set<String> = ["forbiddenLayerDependencies", "forbiddenModuleDependencies"]
        if edgeOptions.contains(option) {
            try require(
                value.stringArray.allSatisfy(ConfiguredDependencyPolicy.isValidEdge),
                ruleId: ruleId,
                option: option,
                expected: "entries in the form source->destination"
            )
        }
        let exactProjectOptions: Set<String> = [
            "requiredBuildSettings", "requiredEntitlements",
            "requiredInfoPlistValues", "requiredPersistenceFacts"
        ]
        if exactProjectOptions.contains(option) {
            try require(
                value.stringArray.allSatisfy(isValidKeyValueRequirement),
                ruleId: ruleId,
                option: option,
                expected: "entries in the form key=value"
            )
        }
    }

    private static func validateUnsafeOperationOption(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        guard ruleId == "unsafe-documentation", option == "operations" else { return }
        let supported: Set<String> = [
            "force-unwrap", "force-try", "force-cast", "unsafely-unwrapped",
            "unsafe-bit-cast", "unsafe-pointer"
        ]
        try require(
            Set(value.stringArray).isSubset(of: supported),
            ruleId: ruleId,
            option: option,
            expected: supported.sorted().joined(separator: "|")
        )
    }

    private static func validateAllowedValues(
        _ value: ConfigurationValue,
        option: RuleOptionDescriptor,
        ruleId: String
    ) throws {
        guard !option.allowedValues.isEmpty else { return }
        let allowed: Bool
        switch value {
        case .stringArrayValue(let values):
            allowed = values.allSatisfy(option.allowedValues.contains)
        case .arrayValue(let values):
            allowed = values.allSatisfy { option.allowedValues.contains($0.asString) }
        default:
            allowed = option.allowedValues.contains(value.asString)
        }
        try require(
            allowed,
            ruleId: ruleId,
            option: option.name,
            expected: option.allowedValues.joined(separator: "|")
        )
    }

    private static func require(
        _ condition: @autoclosure () -> Bool,
        ruleId: String,
        option: String,
        expected: String
    ) throws {
        guard condition() else {
            throw ConfigurationError.invalidRuleOptionValue(
                ruleId: ruleId,
                option: option,
                expected: expected
            )
        }
    }

    private static func isValidQualifiedAPIName(_ value: String) -> Bool {
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count >= 2 else { return false }
        return components.allSatisfy { component in
            guard let first = component.first, first.isLetter || first == "_" else {
                return false
            }
            return component.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
        }
    }

    private static func isValidKeyValueRequirement(_ value: String) -> Bool {
        guard let separator = value.firstIndex(of: "=") else { return false }
        let key = value[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
        let expected = value[value.index(after: separator)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !key.isEmpty && !expected.isEmpty
    }

    /// Validate advanced configuration settings
    private func validateAdvancedConfiguration() throws {
        let thresholds = advanced.thresholds

        guard thresholds.maxCyclomaticComplexity > 0 else {
            throw ConfigurationError.invalidThreshold("maxCyclomaticComplexity must be > 0")
        }

        guard thresholds.maxMethodLength > 0 else {
            throw ConfigurationError.invalidThreshold("maxMethodLength must be > 0")
        }

        guard thresholds.maxTypeComplexity > 0 else {
            throw ConfigurationError.invalidThreshold("maxTypeComplexity must be > 0")
        }

        guard thresholds.maxNestingDepth > 0 else {
            throw ConfigurationError.invalidThreshold("maxNestingDepth must be > 0")
        }

        guard thresholds.maxParameterCount >= 0 else {
            throw ConfigurationError.invalidThreshold("maxParameterCount must be >= 0")
        }

        guard thresholds.maxPropertyCount >= 0 else {
            throw ConfigurationError.invalidThreshold("maxPropertyCount must be >= 0")
        }

        guard thresholds.maxFileLength > 0 else {
            throw ConfigurationError.invalidThreshold("maxFileLength must be > 0")
        }

        var rolesByPattern: [String: SourceRole] = [:]
        for mapping in advanced.scopeSettings.roleMappings {
            guard !mapping.paths.isEmpty else {
                throw ConfigurationError.invalidRuleConfiguration(
                    "Source role mappings must contain at least one path"
                )
            }
            for pattern in mapping.paths {
                guard !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ConfigurationError.invalidRuleConfiguration(
                        "Source role mapping paths cannot be empty"
                    )
                }
                if let existing = rolesByPattern[pattern], existing != mapping.role {
                    throw ConfigurationError.invalidRuleConfiguration(
                        "Source role mapping '\(pattern)' is assigned to both " +
                        "'\(existing.rawValue)' and '\(mapping.role.rawValue)'"
                    )
                }
                rolesByPattern[pattern] = mapping.role
            }
        }
    }

    /// Return a copy with command-line scope overrides applied.
    public func withAnalysisScope(
        _ scope: AnalysisScope?,
        testPolicy: TestAnalysisPolicy?
    ) -> Configuration {
        guard scope != nil || testPolicy != nil else { return self }
        let existing = advanced.scopeSettings
        let updatedScope = ScopeConfiguration(
            scope: scope ?? existing.scope,
            testPolicy: testPolicy ?? existing.testPolicy,
            roleMappings: existing.roleMappings,
            analyzeExtensions: existing.analyzeExtensions,
            analyzeGeneratedCode: existing.analyzeGeneratedCode,
            minFileSizeLines: existing.minFileSizeLines,
            maxFileSizeLines: existing.maxFileSizeLines,
            excludeEmptyFiles: existing.excludeEmptyFiles,
            excludeVendorCode: existing.excludeVendorCode
        )
        let updatedAdvanced = AdvancedConfiguration(
            ruleSettings: advanced.ruleSettings,
            conditionalSettings: advanced.conditionalSettings,
            thresholds: advanced.thresholds,
            performanceSettings: advanced.performanceSettings,
            scopeSettings: updatedScope
        )
        return Configuration(
            schema: schema,
            profile: profile,
            rules: rules,
            baseline: baseline,
            include: include,
            exclude: exclude,
            maxJobs: maxJobs,
            advanced: updatedAdvanced,
            useEnhancedRules: useEnhancedRules,
            semanticMode: semanticMode,
            semanticStrict: semanticStrict,
            perRuleSemanticModes: perRuleSemanticModes,
            perRuleSemanticStrict: perRuleSemanticStrict,
            requiredCapabilities: requiredCapabilities,
            compilerEvidence: compilerEvidence,
            projectEvidence: projectEvidence,
            recomposition: recomposition
        )
    }

    /// Get effective configuration for a specific rule and file
    public func configuration(for ruleId: String, file: String? = nil) -> RuleSpecificConfiguration {
        let file = file ?? ""

        // Get rule-specific configuration from advanced config
        let ruleConfig = advanced.effectiveConfiguration(for: ruleId, file: file)

        // Get category-level configuration as fallback
        let category = RuleEngine.ruleCategory(for: ruleId)
        let categoryConfig = rules.configuration(for: category)

        // Start with global thresholds as default parameters
        var mergedParameters = ruleConfig.parameters
        let thresholds = advanced.thresholds
        
        // Apply global thresholds as defaults (rule-specific params take precedence)
        if mergedParameters["maxCyclomaticComplexity"] == nil {
            mergedParameters["maxCyclomaticComplexity"] = .integerValue(thresholds.maxCyclomaticComplexity)
        }
        if mergedParameters["maxLines"] == nil && mergedParameters["maxFileLines"] == nil {
            mergedParameters["maxLines"] = .integerValue(thresholds.maxFileLength)
            mergedParameters["maxFileLines"] = .integerValue(thresholds.maxFileLength)
        }
        if mergedParameters["maxFunctionLines"] == nil && mergedParameters["maxMethodLength"] == nil {
            mergedParameters["maxFunctionLines"] = .integerValue(thresholds.maxMethodLength)
            mergedParameters["maxMethodLength"] = .integerValue(thresholds.maxMethodLength)
        }
        if mergedParameters["maxNestingDepth"] == nil {
            mergedParameters["maxNestingDepth"] = .integerValue(thresholds.maxNestingDepth)
        }
        if mergedParameters["maxPropertyCount"] == nil {
            mergedParameters["maxPropertyCount"] = .integerValue(thresholds.maxPropertyCount)
        }
        if mergedParameters["maxParameterCount"] == nil {
            mergedParameters["maxParameterCount"] = .integerValue(thresholds.maxParameterCount)
        }

        // Merge configurations with rule config taking precedence
        // Rule configuration always overrides category configuration for severity
        // This allows users to downgrade rules from error to warning or info
        return RuleSpecificConfiguration(
            ruleId: ruleId,
            enabled: ruleConfig.enabled && categoryConfig.enabled,
            severity: ruleConfig.severity,
            parameters: mergedParameters,
            filePatterns: ruleConfig.filePatterns
        )
    }

    /// Get effective rule configuration for a classified source.
    public func configuration(
        for ruleId: String,
        sourceFile: SourceFile
    ) -> RuleSpecificConfiguration {
        let base = configuration(for: ruleId, file: sourceFile.url.path)
        guard sourceFile.sourceRole == .test else { return base }

        let policy = advanced.scopeSettings.testPolicy
        let explicitlyConfigured = advanced.ruleSettings[ruleId] != nil ||
            advanced.conditionalConfigurations(for: sourceFile.url.path).contains {
                $0.ruleOverrides[ruleId] != nil
            }
        let category = RuleEngine.ruleCategory(for: ruleId)
        let isTestOnlyRule =
            RuleEngine.defaultRegistry.descriptor(for: ruleId)?.applicableSourceRoles == [.test]
        let enabled: Bool
        switch policy {
        case .strict:
            enabled = base.enabled
        case .testRulesOnly:
            enabled = base.enabled && isTestOnlyRule
        case .relaxed:
            let defaultCategories: Set<RuleCategory> = [
                .memory, .concurrency, .safety
            ]
            enabled = base.enabled && (
                isTestOnlyRule ||
                    defaultCategories.contains(category) ||
                    explicitlyConfigured
            )
        }
        let severity: DiagnosticSeverity
        if policy == .relaxed, !explicitlyConfigured, base.severity == .error {
            severity = .warning
        } else {
            severity = base.severity
        }
        return RuleSpecificConfiguration(
            ruleId: base.ruleId,
            enabled: enabled,
            severity: severity,
            parameters: base.parameters,
            filePatterns: base.filePatterns
        )
    }

    /// Check if a rule should analyze a specific file
    public func shouldAnalyze(ruleId: String, sourceFile: SourceFile) -> Bool {
        let ruleConfiguration = configuration(for: ruleId, sourceFile: sourceFile)
        guard ruleConfiguration.enabled,
              ruleConfiguration.filePatterns.shouldInclude(
                file: sourceFile.url.path,
                role: sourceFile.sourceRole
              ) else { return false }

        // Check scope settings
        return advanced.scopeSettings.shouldAnalyze(
            file: sourceFile.url.path,
            role: sourceFile.sourceRole
        )
    }

    /// Compatibility overload for callers that have not yet classified a source.
    public func shouldAnalyze(ruleId: String, file: String) -> Bool {
        // A path alone is not authoritative role metadata. Unknown callers fail
        // closed as production; analyzer entry points classify before parsing and
        // use the SourceFile overload above.
        let role = SourceRole.production
        let ruleConfiguration = configuration(for: ruleId, file: file)
        guard ruleConfiguration.enabled,
              ruleConfiguration.filePatterns.shouldInclude(file: file, role: role) else {
            return false
        }
        return advanced.scopeSettings.shouldAnalyze(file: file, role: role)
    }

      /// Set a parameter for a specific rule
    public mutating func setRuleParameter(_ ruleId: String, _ parameter: String, value: Any) {
        var ruleConfig = advanced.configuration(for: ruleId) ?? RuleSpecificConfiguration(ruleId: ruleId)
        var newParameters = ruleConfig.parameters
        newParameters[parameter] = ConfigurationValue.create(value)

        ruleConfig.parameters = newParameters
        var newRuleSettings = advanced.ruleSettings
        newRuleSettings[ruleId] = ruleConfig

        // Create new advanced configuration with updated rule settings while preserving all other state
        let newAdvanced = AdvancedConfiguration(
            ruleSettings: newRuleSettings,
            conditionalSettings: advanced.conditionalSettings,
            thresholds: advanced.thresholds,
            performanceSettings: advanced.performanceSettings,
            scopeSettings: advanced.scopeSettings
        )

        // Update only the advanced configuration, preserving all other fields
        self = Configuration(
            schema: schema,
            profile: profile,
            rules: rules,
            baseline: baseline,
            include: include,
            exclude: exclude,
            maxJobs: maxJobs,
            advanced: newAdvanced,
            useEnhancedRules: useEnhancedRules,
            semanticMode: semanticMode,
            semanticStrict: semanticStrict,
            perRuleSemanticModes: perRuleSemanticModes,
            perRuleSemanticStrict: perRuleSemanticStrict,
            requiredCapabilities: requiredCapabilities,
            compilerEvidence: compilerEvidence,
            projectEvidence: projectEvidence,
            recomposition: recomposition
        )
    }

    /// Enable or disable a specific rule
    public mutating func enableRule(_ ruleId: String, enabled: Bool) {
        let existingConfig = advanced.configuration(for: ruleId)
        let ruleConfig = RuleSpecificConfiguration(
            ruleId: ruleId,
            enabled: enabled,
            severity: existingConfig?.severity ?? .warning,
            parameters: existingConfig?.parameters ?? [:],
            filePatterns: existingConfig?.filePatterns ?? FilePatternConfiguration()
        )

        var newRuleSettings = advanced.ruleSettings
        newRuleSettings[ruleId] = ruleConfig

        // Create new advanced configuration with updated rule settings while preserving all other state
        let newAdvanced = AdvancedConfiguration(
            ruleSettings: newRuleSettings,
            conditionalSettings: advanced.conditionalSettings,
            thresholds: advanced.thresholds,
            performanceSettings: advanced.performanceSettings,
            scopeSettings: advanced.scopeSettings
        )

        // Update only the advanced configuration, preserving all other fields
        self = Configuration(
            schema: schema,
            profile: profile,
            rules: rules,
            baseline: baseline,
            include: include,
            exclude: exclude,
            maxJobs: maxJobs,
            advanced: newAdvanced,
            useEnhancedRules: useEnhancedRules,
            semanticMode: semanticMode,
            semanticStrict: semanticStrict,
            perRuleSemanticModes: perRuleSemanticModes,
            perRuleSemanticStrict: perRuleSemanticStrict,
            requiredCapabilities: requiredCapabilities,
            compilerEvidence: compilerEvidence,
            projectEvidence: projectEvidence,
            recomposition: recomposition
        )
    }

    /// Create a copy of the configuration with modified rule settings (immutable approach)
    public func withRuleParameter(_ ruleId: String, _ parameter: String, value: Any) -> Configuration {
        var copy = self
        copy.setRuleParameter(ruleId, parameter, value: value)
        return copy
    }

    /// Create a copy of the configuration with modified rule enabled state (immutable approach)
    public func withRuleEnabled(_ ruleId: String, enabled: Bool) -> Configuration {
        var copy = self
        copy.enableRule(ruleId, enabled: enabled)
        return copy
    }

    /// Export configuration as YAML
    public func exportYAML() throws -> String {
        let encoder = YAMLEncoder()
        return try encoder.encode(self)
    }

    /// Create configuration for specific use case
    public static func forUseCase(_ useCase: ConfigurationUseCase) -> Configuration {
        switch useCase {
        case .production:
            return Configuration(
                profile: .critical,
                advanced: .strict
            )
        case .development:
            return Configuration(
                profile: .server,
                advanced: AdvancedConfiguration(
                    scopeSettings: ScopeConfiguration(
                        scope: .all,
                        maxFileSizeLines: 5000
                    )
                )
            )
        case .openSource:
            return Configuration(
                profile: .library,
                advanced: AdvancedConfiguration(
                    thresholds: ThresholdConfiguration(
                        maxCyclomaticComplexity: 15,
                        maxMethodLength: 75
                    )
                )
            )
        case .educational:
            return Configuration(
                profile: .appleApp,
                advanced: .lenient
            )
        }
    }
}

/// Merge rules with profile defaults
/// - If category is disabled in YAML, keep it disabled
/// - If severity was explicitly set in YAML, use YAML severity
/// - Otherwise, use profile's severity (preserving profile defaults)
private func mergeWithProfile(_ rules: RulesConfiguration, profile: Profile) -> RulesConfiguration {
    let profileRules = profile.configuration.rules

    return RulesConfiguration(
        memory: mergeCategory(yaml: rules.memory, profile: profileRules.memory),
        concurrency: mergeCategory(yaml: rules.concurrency, profile: profileRules.concurrency),
        architecture: mergeCategory(yaml: rules.architecture, profile: profileRules.architecture),
        safety: mergeCategory(yaml: rules.safety, profile: profileRules.safety),
        performance: mergeCategory(yaml: rules.performance, profile: profileRules.performance),
        complexity: mergeCategory(yaml: rules.complexity, profile: profileRules.complexity),
        monolith: mergeCategory(yaml: rules.monolith, profile: profileRules.monolith),
        dependency: mergeCategory(yaml: rules.dependency, profile: profileRules.dependency),
        security: mergeCategory(yaml: rules.security, profile: profileRules.security),
        testing: mergeCategory(yaml: rules.testing, profile: profileRules.testing)
    )
}

/// Merge a single category with profile defaults
private func mergeCategory(yaml: RuleConfiguration, profile: RuleConfiguration) -> RuleConfiguration {
    // If user explicitly disabled the category, honor that
    // Preserve their severity/options settings so re-enabling doesn't lose them
    if !yaml.enabled {
        // Use YAML severity if explicitly set, otherwise use profile severity
        let effectiveSeverity = yaml.hasSeverityOverride ? yaml.severity : profile.severity
        
        return RuleConfiguration(
            severity: effectiveSeverity,
            enabled: false,
            options: yaml.options,
            severityExplicitlySet: yaml.hasSeverityOverride,
            optionsExplicitlySet: yaml.hasOptionsOverride
        )
    }
    
    // Use YAML severity if explicitly set, otherwise use profile severity
    let effectiveSeverity = yaml.hasSeverityOverride ? yaml.severity : profile.severity
    
    // Use YAML options if explicitly set (even if empty), otherwise use profile options
    let effectiveOptions = yaml.hasOptionsOverride ? yaml.options : profile.options
    
    return RuleConfiguration(
        severity: effectiveSeverity,
        enabled: true,
        options: effectiveOptions,
        severityExplicitlySet: yaml.hasSeverityOverride,
        optionsExplicitlySet: yaml.hasOptionsOverride
    )
}

/// Configuration errors
public enum ConfigurationError: Error, LocalizedError, Equatable {
    case missingSchemaVersion
    case unsupportedSchemaVersion(Int)
    case invalidMaxJobs
    case invalidCompilerEvidencePath
    case invalidProjectEvidencePath
    case emptyPattern
    case invalidYAML(String)
    case fileNotFound(String)
    case invalidThreshold(String)
    case invalidRuleConfiguration(String)
    case unknownRuleIdentifier(String)
    case invalidRuleOption(ruleId: String, option: String)
    case invalidRuleOptionValue(ruleId: String, option: String, expected: String)
    case unknownConfigurationKey(String)
    case conflictingConfigurations

    public var errorDescription: String? {
        switch self {
        case .missingSchemaVersion:
            return "Configuration schema is required. Add 'schema: 2'; v1 files are not accepted."
        case .unsupportedSchemaVersion(let version):
            return "Unsupported configuration schema \(version). StrictSwift v2 requires 'schema: 2'."
        case .invalidMaxJobs:
            return "maxJobs must be greater than 0"
        case .invalidCompilerEvidencePath:
            return "compilerEvidence must be a non-empty path when provided"
        case .invalidProjectEvidencePath:
            return "projectEvidence must be a non-empty path when provided"
        case .emptyPattern:
            return "Include and exclude patterns cannot be empty"
        case .invalidYAML(let message):
            return "Invalid YAML: \(message)"
        case .fileNotFound(let path):
            return "Configuration file not found: \(path)"
        case .invalidThreshold(let message):
            return "Invalid threshold: \(message)"
        case .invalidRuleConfiguration(let message):
            return "Invalid rule configuration: \(message)"
        case .unknownRuleIdentifier(let identifier):
            return "Unknown v2 rule ID '\(identifier)'. See Documentation/RuleMigration-v2.md."
        case .invalidRuleOption(let ruleId, let option):
            return "Invalid option '\(option)' for rule '\(ruleId)'."
        case .invalidRuleOptionValue(let ruleId, let option, let expected):
            return "Invalid value for option '\(option)' on rule '\(ruleId)'; expected \(expected)."
        case .unknownConfigurationKey(let key):
            return "Unknown schema-v2 configuration key '\(key)'. Check the spelling or remove it."
        case .conflictingConfigurations:
            return "Conflicting configuration settings detected"
        }
    }
}

private extension ConfigurationValue {
    var stringArray: [String] {
        switch self {
        case .stringArrayValue(let values):
            return values
        case .arrayValue(let values):
            return values.compactMap { value in
                if case .stringValue(let string) = value { return string }
                return nil
            }
        default:
            return []
        }
    }

    func matches(_ type: RuleOptionValueType) -> Bool {
        switch (self, type) {
        case (.stringValue(_), .string), (.integerValue(_), .integer), (.booleanValue(_), .boolean):
            return true
        case (.doubleValue(_), .double), (.integerValue(_), .double):
            return true
        case (.stringArrayValue(_), .stringArray):
            return true
        case (.arrayValue(let values), .stringArray):
            return values.allSatisfy { value in
                if case .stringValue = value { return true }
                return false
            }
        default:
            return false
        }
    }
}

// MARK: - Profile Defaults

extension Configuration {
    /// Load critical profile defaults
    public static func loadCritical() -> Configuration {
        Configuration(
            profile: .critical,
            rules: RulesConfiguration(
                memory: RuleConfiguration(severity: .error),
                concurrency: RuleConfiguration(severity: .error),
                architecture: RuleConfiguration(severity: .error),
                safety: RuleConfiguration(severity: .error),
                performance: RuleConfiguration(severity: .warning),
                complexity: RuleConfiguration(severity: .error),
                monolith: RuleConfiguration(severity: .error),
                dependency: RuleConfiguration(severity: .error),
                security: RuleConfiguration(severity: .error),
                testing: RuleConfiguration(severity: .warning),
                duplication: RuleConfiguration(severity: .warning)
            ),
            include: ["Sources/", "Tests/"],
            exclude: ["**/.build/**", "**/*.generated.swift"]
        )
    }

    /// Source compatibility for early adopters. This does not accept a v1 file
    /// or profile name; persisted configurations must still declare schema 2.
    @available(*, deprecated, renamed: "loadCritical()")
    public static func loadCriticalCore() -> Configuration {
        loadCritical()
    }

    /// Load server profile defaults
    public static func loadServer() -> Configuration {
        Configuration(
            profile: .server,
            rules: RulesConfiguration(
                memory: RuleConfiguration(severity: .warning),
                concurrency: RuleConfiguration(severity: .error),
                architecture: RuleConfiguration(severity: .warning),
                safety: RuleConfiguration(severity: .error),
                performance: RuleConfiguration(severity: .info),
                complexity: RuleConfiguration(severity: .warning),
                monolith: RuleConfiguration(severity: .warning),
                dependency: RuleConfiguration(severity: .error),
                security: RuleConfiguration(severity: .error),
                testing: RuleConfiguration(severity: .warning),
                duplication: RuleConfiguration(severity: .warning)
            ),
            include: ["Sources/", "Tests/"],
            exclude: ["**/.build/**", "**/*.generated.swift"]
        )
    }

    /// Load library profile defaults
    public static func loadLibrary() -> Configuration {
        Configuration(
            profile: .library,
            rules: RulesConfiguration(
                memory: RuleConfiguration(severity: .error),
                concurrency: RuleConfiguration(severity: .error),
                architecture: RuleConfiguration(severity: .warning),
                safety: RuleConfiguration(severity: .error),
                performance: RuleConfiguration(severity: .info),
                complexity: RuleConfiguration(severity: .warning),
                monolith: RuleConfiguration(severity: .info),
                dependency: RuleConfiguration(severity: .warning),
                security: RuleConfiguration(severity: .error),
                testing: RuleConfiguration(severity: .warning),
                duplication: RuleConfiguration(severity: .warning)
            ),
            include: ["Sources/", "Tests/"],
            exclude: ["**/.build/**", "**/*.generated.swift"]
        )
    }

    /// Load apple-app profile defaults
    public static func loadAppleApp() -> Configuration {
        Configuration(
            profile: .appleApp,
            rules: RulesConfiguration(
                memory: RuleConfiguration(severity: .info),
                concurrency: RuleConfiguration(severity: .warning),
                architecture: RuleConfiguration(severity: .info),
                safety: RuleConfiguration(severity: .warning),
                performance: RuleConfiguration(severity: .info),
                complexity: RuleConfiguration(severity: .info),
                monolith: RuleConfiguration(severity: .info),
                dependency: RuleConfiguration(severity: .warning),
                security: RuleConfiguration(severity: .warning),
                testing: RuleConfiguration(severity: .info),
                duplication: RuleConfiguration(severity: .info)
            ),
            include: ["Sources/", "Tests/"],
            exclude: ["**/.build/**", "**/*.generated.swift"]
        )
    }

    /// Load balanced standard profile defaults.
    public static func loadStandard() -> Configuration {
        Configuration(
            profile: .standard,
            rules: RulesConfiguration(
                memory: RuleConfiguration(severity: .warning),
                concurrency: RuleConfiguration(severity: .warning),
                architecture: RuleConfiguration(severity: .warning),
                safety: RuleConfiguration(severity: .error),
                performance: RuleConfiguration(severity: .info),
                complexity: RuleConfiguration(severity: .warning),
                monolith: RuleConfiguration(severity: .info),
                dependency: RuleConfiguration(severity: .warning),
                security: RuleConfiguration(severity: .error),
                testing: RuleConfiguration(severity: .warning),
                duplication: RuleConfiguration(severity: .warning)
            ),
            include: ["Sources/", "Tests/"],
            exclude: ["**/.build/**", "**/*.generated.swift"]
        )
    }
}

// MARK: - Semantic Configurable Conformance

extension Configuration: SemanticConfigurable {}
