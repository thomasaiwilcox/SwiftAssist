import Foundation
import Yams

extension Configuration {
    /// Load configuration from file
    public static func load(from url: URL) throws -> Configuration {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw ConfigurationError.documentTooLarge(StructuredDocumentLimits.control)
        }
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
                "semanticBuildPath",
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
        let advancedOverrides = try AdvancedConfigurationOverrideKeys.load(from: url)
        return Configuration(
            schema: config.schema,
            profile: selectedProfile,
            rules: mergeWithProfile(config.rules, profile: selectedProfile),
            baseline: config.baseline,
            include: config.include.isEmpty ? selectedProfile.configuration.include : config.include,
            exclude: config.exclude.isEmpty ? selectedProfile.configuration.exclude : config.exclude,
            maxJobs: config.maxJobs > 0 ? config.maxJobs : selectedProfile.configuration.maxJobs,
            advanced: mergeWithProfile(
                config.advanced,
                profile: selectedProfile,
                overrideKeys: advancedOverrides
            ),
            useEnhancedRules: config.useEnhancedRules,
            semanticMode: config.semanticMode,
            semanticStrict: config.semanticStrict,
            semanticBuildPath: config.semanticBuildPath,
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
}

private struct AdvancedConfigurationOverrideKeys {
    let advanced: Set<String>
    let thresholds: Set<String>

    static func load(from url: URL) throws -> Self {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw ConfigurationError.documentTooLarge(StructuredDocumentLimits.control)
        }
        guard let yaml = String(data: data, encoding: .utf8),
              let document = try Yams.load(yaml: yaml) as? [String: Any],
              let advanced = document["advanced"] as? [String: Any] else {
            return Self(advanced: [], thresholds: [])
        }
        let thresholdKeys = (advanced["thresholds"] as? [String: Any])?
            .keys.map { $0 } ?? []
        return Self(
            advanced: Set(advanced.keys),
            thresholds: Set(thresholdKeys)
        )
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
        testing: mergeCategory(yaml: rules.testing, profile: profileRules.testing),
        duplication: mergeCategory(yaml: rules.duplication, profile: profileRules.duplication)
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

private func mergeWithProfile(
    _ advanced: AdvancedConfiguration,
    profile: Profile,
    overrideKeys: AdvancedConfigurationOverrideKeys
) -> AdvancedConfiguration {
    let defaults = profile.configuration.advanced
    var ruleSettings = defaults.ruleSettings
    for (ruleID, override) in advanced.ruleSettings {
        if let inherited = ruleSettings[ruleID] {
            ruleSettings[ruleID] = inherited.merged(with: override)
        } else {
            ruleSettings[ruleID] = override
        }
    }

    let inheritedThresholds = defaults.thresholds
    let configuredThresholds = advanced.thresholds
    func threshold(_ key: String, configured: Int, inherited: Int) -> Int {
        overrideKeys.thresholds.contains(key) ? configured : inherited
    }
    let thresholds = ThresholdConfiguration(
        maxCyclomaticComplexity: threshold(
            "maxCyclomaticComplexity",
            configured: configuredThresholds.maxCyclomaticComplexity,
            inherited: inheritedThresholds.maxCyclomaticComplexity
        ),
        maxMethodLength: threshold(
            "maxMethodLength",
            configured: configuredThresholds.maxMethodLength,
            inherited: inheritedThresholds.maxMethodLength
        ),
        maxTypeComplexity: threshold(
            "maxTypeComplexity",
            configured: configuredThresholds.maxTypeComplexity,
            inherited: inheritedThresholds.maxTypeComplexity
        ),
        maxNestingDepth: threshold(
            "maxNestingDepth",
            configured: configuredThresholds.maxNestingDepth,
            inherited: inheritedThresholds.maxNestingDepth
        ),
        maxParameterCount: threshold(
            "maxParameterCount",
            configured: configuredThresholds.maxParameterCount,
            inherited: inheritedThresholds.maxParameterCount
        ),
        maxPropertyCount: threshold(
            "maxPropertyCount",
            configured: configuredThresholds.maxPropertyCount,
            inherited: inheritedThresholds.maxPropertyCount
        ),
        maxFileLength: threshold(
            "maxFileLength",
            configured: configuredThresholds.maxFileLength,
            inherited: inheritedThresholds.maxFileLength
        )
    )

    return AdvancedConfiguration(
        ruleSettings: ruleSettings,
        conditionalSettings: overrideKeys.advanced.contains("conditionalSettings")
            ? advanced.conditionalSettings
            : defaults.conditionalSettings,
        thresholds: thresholds,
        performanceSettings: overrideKeys.advanced.contains("performanceSettings")
            ? advanced.performanceSettings
            : defaults.performanceSettings,
        scopeSettings: overrideKeys.advanced.contains("scopeSettings")
            ? advanced.scopeSettings
            : defaults.scopeSettings
    )
}
