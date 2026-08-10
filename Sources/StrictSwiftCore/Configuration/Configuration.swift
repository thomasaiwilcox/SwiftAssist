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
    /// Optional SwiftPM scratch/build directory used to recover semantic build metadata.
    /// Relative paths resolve from the analysis project root.
    public let semanticBuildPath: String?
    /// Per-rule semantic mode overrides
    public let perRuleSemanticModes: [String: SemanticMode]?
    /// Per-rule semantic strict overrides
    public let perRuleSemanticStrict: [String: Bool]?
    /// Capabilities that must be present or analysis fails before rules execute.
    public let requiredCapabilities: Set<AnalysisCapability>
    /// Optional schema-2 or schema-3 compiler evidence manifest. Relative paths resolve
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
        semanticBuildPath: String? = nil,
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
        self.semanticBuildPath = semanticBuildPath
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
        case semanticMode, semanticStrict, semanticBuildPath
        case perRuleSemanticModes, perRuleSemanticStrict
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
        self.semanticBuildPath = try container.decodeIfPresent(String.self, forKey: .semanticBuildPath)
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
        try container.encodeIfPresent(semanticBuildPath, forKey: .semanticBuildPath)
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
            semanticBuildPath: semanticBuildPath,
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

        // Shared thresholds are translated only to the exact option owned by
        // this rule. A typed rule-specific value remains the final authority.
        var mergedParameters = advanced.thresholds.ruleParameters(for: ruleId)
        mergedParameters.merge(ruleConfig.parameters) { _, ruleSpecific in ruleSpecific }

        let severity = ruleConfig.hasSeverityOverride
            ? ruleConfig.severity
            : categoryConfig.severity

        // Parameter-only rule settings continue to inherit their category.
        // An explicit rule-level severity still takes precedence.
        return RuleSpecificConfiguration(
            ruleId: ruleId,
            enabled: ruleConfig.enabled && categoryConfig.enabled,
            severity: severity,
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
        var ruleConfig = advanced.configuration(for: ruleId) ?? RuleSpecificConfiguration(
            ruleId: ruleId,
            enabledExplicitlySet: false,
            severityExplicitlySet: false
        )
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
            semanticBuildPath: semanticBuildPath,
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
            filePatterns: existingConfig?.filePatterns ?? FilePatternConfiguration(),
            severityExplicitlySet: existingConfig?.hasSeverityOverride ?? false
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
            semanticBuildPath: semanticBuildPath,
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

/// Configuration errors
public enum ConfigurationError: Error, LocalizedError, Equatable {
    case missingSchemaVersion
    case unsupportedSchemaVersion(Int)
    case invalidMaxJobs
    case documentTooLarge(Int)
    case invalidSemanticBuildPath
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
        case .documentTooLarge(let maximumBytes):
            return "Configuration document exceeds the \(maximumBytes)-byte limit"
        case .invalidSemanticBuildPath:
            return "semanticBuildPath must be a non-empty path when provided"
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

extension ConfigurationValue {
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
            exclude: ["**/.build/**", "**/*.generated.swift"],
            advanced: AdvancedConfiguration(
                ruleSettings: Dictionary(uniqueKeysWithValues: [
                    "fatal-error", "force-unwrap", "force-try", "force-cast",
                    "unsafe-documentation", "unimplemented-code",
                ].map { ruleID in
                    (ruleID, RuleSpecificConfiguration(ruleId: ruleID, severity: .warning))
                }),
                thresholds: ThresholdConfiguration(
                    maxCyclomaticComplexity: 20,
                    maxMethodLength: 100,
                    maxTypeComplexity: 100,
                    maxNestingDepth: 5,
                    maxParameterCount: 8,
                    maxPropertyCount: 20,
                    maxFileLength: 800
                )
            )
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
