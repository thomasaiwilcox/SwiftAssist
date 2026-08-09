import SwiftAssistCore

struct LSPThresholdSettings {
    var maxFileLines = 200
    var maxFunctionLines = 50
    var maxCyclomaticComplexity = 10
    var analysisScope: AnalysisScope = .production
    var testPolicy: TestAnalysisPolicy = .relaxed

    mutating func applyNumbers(from values: [String: JSON]) {
        if let value = values["maxFileLines"]?.nonnegativeIntegerValue {
            maxFileLines = value
        }
        if let value = values["maxFunctionLines"]?.nonnegativeIntegerValue {
            maxFunctionLines = value
        }
        if let value = values["maxCyclomaticComplexity"]?.nonnegativeIntegerValue {
            maxCyclomaticComplexity = value
        }
    }

    mutating func applyScope(from values: [String: JSON]) {
        if case .string(let value) = values["analysisScope"],
           let parsed = AnalysisScope(rawValue: value) {
            analysisScope = parsed
        }
        if case .string(let value) = values["testPolicy"],
           let parsed = TestAnalysisPolicy(rawValue: value) {
            testPolicy = parsed
        }
    }
}

struct LSPConfigurationUpdate {
    let configuration: Configuration
    let summary: String
}

enum LSPConfigurationParser {
    static func parse(_ settings: [String: JSON]) -> LSPConfigurationUpdate {
        let profile = profile(from: settings)
        let safety = ruleConfiguration(
            "safety", defaultSeverity: .error, settings: settings
        )
        let concurrency = ruleConfiguration(
            "concurrency", defaultSeverity: .error, settings: settings
        )
        let memory = ruleConfiguration(
            "memory", defaultSeverity: .error, settings: settings
        )
        let architecture = ruleConfiguration(
            "architecture", defaultSeverity: .warning, settings: settings
        )
        let complexity = ruleConfiguration(
            "complexity", defaultSeverity: .warning, settings: settings
        )
        let performance = ruleConfiguration(
            "performance", defaultSeverity: .hint, settings: settings
        )
        let excludePaths = stringArray(
            settings["excludePaths"],
            default: ["**/.build/**", "**/*.generated.swift"]
        )
        let useEnhancedRules = bool(settings["useEnhancedRules"], default: false)
        let thresholds = thresholdSettings(from: settings)
        let configuration = Configuration(
            profile: profile,
            rules: RulesConfiguration(
                memory: memory,
                concurrency: concurrency,
                architecture: architecture,
                safety: safety,
                performance: performance,
                complexity: complexity,
                monolith: architecture,
                dependency: architecture
            ),
            include: [],
            exclude: excludePaths,
            advanced: advancedConfiguration(from: thresholds),
            useEnhancedRules: useEnhancedRules
        )
        return LSPConfigurationUpdate(
            configuration: configuration,
            summary: "profile=\(profile), safety=\(safety.severity), " +
                "useEnhancedRules=\(useEnhancedRules), " +
                "maxFileLines=\(thresholds.maxFileLines), " +
                "maxFunctionLines=\(thresholds.maxFunctionLines), " +
                "maxCyclomaticComplexity=\(thresholds.maxCyclomaticComplexity)"
        )
    }

    private static func profile(from settings: [String: JSON]) -> Profile {
        guard case .string(let value) = settings["profile"] else {
            return .critical
        }
        switch value {
        case "standard": return .standard
        case "apple-app": return .appleApp
        case "server": return .server
        case "library": return .library
        case "critical": return .critical
        default: return .critical
        }
    }

    private static func ruleConfiguration(
        _ category: String,
        defaultSeverity: DiagnosticSeverity,
        settings: [String: JSON]
    ) -> RuleConfiguration {
        guard case .object(let rules) = settings["rules"],
              case .object(let categorySettings) = rules[category] else {
            return RuleConfiguration(severity: defaultSeverity)
        }
        let enabled = bool(categorySettings["enabled"], default: true)
        let severity: DiagnosticSeverity
        if case .string(let value) = categorySettings["severity"] {
            severity = DiagnosticSeverity(rawValue: value) ?? defaultSeverity
        } else {
            severity = defaultSeverity
        }
        return RuleConfiguration(severity: severity, enabled: enabled)
    }

    private static func thresholdSettings(
        from settings: [String: JSON]
    ) -> LSPThresholdSettings {
        var result = LSPThresholdSettings()
        if case .object(let nested) = settings["thresholds"] {
            result.applyNumbers(from: nested)
        }
        result.applyNumbers(from: settings)
        result.applyScope(from: settings)
        return result
    }

    private static func advancedConfiguration(
        from settings: LSPThresholdSettings
    ) -> AdvancedConfiguration {
        AdvancedConfiguration(
            ruleSettings: [:],
            conditionalSettings: [],
            thresholds: ThresholdConfiguration(
                maxCyclomaticComplexity: settings.maxCyclomaticComplexity,
                maxMethodLength: settings.maxFunctionLines,
                maxTypeComplexity: 100,
                maxNestingDepth: 4,
                maxParameterCount: 5,
                maxPropertyCount: 20,
                maxFileLength: settings.maxFileLines
            ),
            performanceSettings: PerformanceConfiguration(),
            scopeSettings: ScopeConfiguration(
                scope: settings.analysisScope,
                testPolicy: settings.testPolicy
            )
        )
    }

    private static func stringArray(_ value: JSON?, default fallback: [String]) -> [String] {
        guard case .array(let values) = value else {
            return fallback
        }
        return values.compactMap {
            guard case .string(let string) = $0 else { return nil }
            return string
        }
    }

    private static func bool(_ value: JSON?, default fallback: Bool) -> Bool {
        guard case .bool(let bool) = value else { return fallback }
        return bool
    }
}
