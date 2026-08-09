import Foundation

/// Enhanced configuration system with granular rule control
public struct AdvancedConfiguration: Equatable, Sendable {
    /// Rule-specific configurations
    public var ruleSettings: [String: RuleSpecificConfiguration]
    /// File pattern-based conditional configurations
    public var conditionalSettings: [ConditionalConfiguration]
    /// Global thresholds for numeric rules
    public var thresholds: ThresholdConfiguration
    /// Performance settings
    public var performanceSettings: PerformanceConfiguration
    /// Analysis scope settings
    public var scopeSettings: ScopeConfiguration

    public init(
        ruleSettings: [String: RuleSpecificConfiguration] = [:],
        conditionalSettings: [ConditionalConfiguration] = [],
        thresholds: ThresholdConfiguration = ThresholdConfiguration(),
        performanceSettings: PerformanceConfiguration = PerformanceConfiguration(),
        scopeSettings: ScopeConfiguration = ScopeConfiguration()
    ) {
        self.ruleSettings = ruleSettings
        self.conditionalSettings = conditionalSettings
        self.thresholds = thresholds
        self.performanceSettings = performanceSettings
        self.scopeSettings = scopeSettings
    }
}

// Custom Codable for AdvancedConfiguration to use defaults for missing keys
extension AdvancedConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case ruleSettings, conditionalSettings, thresholds, performanceSettings, scopeSettings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.ruleSettings = try container.decodeIfPresent([String: RuleSpecificConfiguration].self, forKey: .ruleSettings) ?? [:]
        self.conditionalSettings = try container.decodeIfPresent([ConditionalConfiguration].self, forKey: .conditionalSettings) ?? []
        self.thresholds = try container.decodeIfPresent(ThresholdConfiguration.self, forKey: .thresholds) ?? ThresholdConfiguration()
        self.performanceSettings = try container.decodeIfPresent(PerformanceConfiguration.self, forKey: .performanceSettings) ?? PerformanceConfiguration()
        self.scopeSettings = try container.decodeIfPresent(ScopeConfiguration.self, forKey: .scopeSettings) ?? ScopeConfiguration()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ruleSettings, forKey: .ruleSettings)
        try container.encode(conditionalSettings, forKey: .conditionalSettings)
        try container.encode(thresholds, forKey: .thresholds)
        try container.encode(performanceSettings, forKey: .performanceSettings)
        try container.encode(scopeSettings, forKey: .scopeSettings)
    }
}

extension AdvancedConfiguration {
    /// Get configuration for a specific rule
    public func configuration(for ruleId: String) -> RuleSpecificConfiguration? {
        return ruleSettings[ruleId]
    }

    /// Get conditional configurations that apply to a file
    public func conditionalConfigurations(for file: String) -> [ConditionalConfiguration] {
        conditionalSettings.enumerated()
            .filter { $0.element.matches(file: file) }
            .sorted { lhs, rhs in
                if lhs.element.priority != rhs.element.priority {
                    return lhs.element.priority < rhs.element.priority
                }
                return lhs.offset < rhs.offset
            }
            .map { $0.element }
    }

    /// Check if a rule should analyze a specific file
    public func shouldAnalyze(ruleId: String, file: String) -> Bool {
        let ruleConfig = configuration(for: ruleId)
        let conditionals = conditionalConfigurations(for: file)

        // Check if rule is explicitly disabled in conditional config
        for conditional in conditionals {
            if let override = conditional.ruleOverrides[ruleId], !override.enabled {
                return false
            }
        }

        // Fall back to rule-specific config
        return ruleConfig?.enabled ?? true
    }

    /// Get effective configuration for a rule analyzing a specific file
    public func effectiveConfiguration(for ruleId: String, file: String) -> RuleSpecificConfiguration {
        let baseConfig = configuration(for: ruleId) ?? RuleSpecificConfiguration(
            ruleId: ruleId,
            enabledExplicitlySet: false,
            severityExplicitlySet: false
        )
        let conditionals = conditionalConfigurations(for: file)

        var effectiveConfig = baseConfig

        // Apply conditional overrides
        for conditional in conditionals {
            if let override = conditional.ruleOverrides[ruleId] {
                effectiveConfig = effectiveConfig.merged(with: override)
            }
        }

        return effectiveConfig
    }
}

/// Configuration specific to individual rules
public struct RuleSpecificConfiguration: Equatable, Sendable {
    public let ruleId: String
    public let enabled: Bool
    public let severity: DiagnosticSeverity
    public var parameters: [String: ConfigurationValue]
    public let filePatterns: FilePatternConfiguration
    private let enabledExplicitlySet: Bool
    private let severityExplicitlySet: Bool

    public init(
        ruleId: String,
        enabled: Bool = true,
        severity: DiagnosticSeverity = .warning,
        parameters: [String: ConfigurationValue] = [:],
        filePatterns: FilePatternConfiguration = FilePatternConfiguration(),
        enabledExplicitlySet: Bool = true,
        severityExplicitlySet: Bool = true
    ) {
        self.ruleId = ruleId
        self.enabled = enabled
        self.severity = severity
        self.parameters = parameters
        self.filePatterns = filePatterns
        self.enabledExplicitlySet = enabledExplicitlySet
        self.severityExplicitlySet = severityExplicitlySet
    }

    /// Whether the rule's enabled state was explicitly declared.
    public var hasEnabledOverride: Bool {
        enabledExplicitlySet
    }

    /// Whether a rule-level severity was declared instead of inherited from its category.
    public var hasSeverityOverride: Bool {
        severityExplicitlySet
    }

    public static func == (
        lhs: RuleSpecificConfiguration,
        rhs: RuleSpecificConfiguration
    ) -> Bool {
        lhs.ruleId == rhs.ruleId &&
            lhs.enabled == rhs.enabled &&
            lhs.severity == rhs.severity &&
            lhs.parameters == rhs.parameters &&
            lhs.filePatterns == rhs.filePatterns
    }
}

// Custom Codable for RuleSpecificConfiguration
// When used in a dictionary like ruleSettings[ruleId], the ruleId comes from the key
extension RuleSpecificConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case ruleId, enabled, severity, parameters, filePatterns
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        // Try to get ruleId from the YAML, or infer from coding path (dictionary key)
        if let ruleId = try container.decodeIfPresent(String.self, forKey: .ruleId) {
            self.ruleId = ruleId
        } else if let lastKey = decoder.codingPath.last?.stringValue {
            // When decoded as a value in a [String: RuleSpecificConfiguration] dictionary,
            // the last coding path component is the dictionary key (rule ID)
            self.ruleId = lastKey
        } else {
            self.ruleId = ""
        }

        let explicitEnabled = try container.decodeIfPresent(Bool.self, forKey: .enabled)
        self.enabled = explicitEnabled ?? true
        self.enabledExplicitlySet = explicitEnabled != nil
        let explicitSeverity = try container.decodeIfPresent(
            DiagnosticSeverity.self,
            forKey: .severity
        )
        self.severity = explicitSeverity ?? .warning
        self.severityExplicitlySet = explicitSeverity != nil
        self.parameters = try container.decodeIfPresent([String: ConfigurationValue].self, forKey: .parameters) ?? [:]
        self.filePatterns = try container.decodeIfPresent(FilePatternConfiguration.self, forKey: .filePatterns) ?? FilePatternConfiguration()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ruleId, forKey: .ruleId)
        if enabledExplicitlySet {
            try container.encode(enabled, forKey: .enabled)
        }
        if severityExplicitlySet {
            try container.encode(severity, forKey: .severity)
        }
        try container.encode(parameters, forKey: .parameters)
        try container.encode(filePatterns, forKey: .filePatterns)
    }

    /// Get typed parameter value
    public func parameter<T: ConfigurationValueRepresentable>(_ key: String, defaultValue: T) -> T {
        guard let value = parameters[key] else { return defaultValue }
        return T(from: value) ?? defaultValue
    }

    /// Merge with another configuration (conditional overrides take precedence)
    public func merged(with other: RuleSpecificConfiguration) -> RuleSpecificConfiguration {
        return RuleSpecificConfiguration(
            ruleId: ruleId,
            enabled: other.hasEnabledOverride ? other.enabled : enabled,
            severity: other.hasSeverityOverride ? other.severity : severity,
            parameters: parameters.merging(other.parameters) { _, new in new },
            filePatterns: filePatterns.merged(with: other.filePatterns),
            enabledExplicitlySet: hasEnabledOverride || other.hasEnabledOverride,
            severityExplicitlySet: hasSeverityOverride || other.hasSeverityOverride
        )
    }
}

/// File pattern configuration for rules
public struct FilePatternConfiguration: Equatable, Sendable {
    public let include: [String]
    public let exclude: [String]
    public let excludeTestFiles: Bool
    public let excludeGeneratedFiles: Bool

    public init(
        include: [String] = [],
        exclude: [String] = [],
        excludeTestFiles: Bool = false,
        excludeGeneratedFiles: Bool = true
    ) {
        self.include = include
        self.exclude = exclude
        self.excludeTestFiles = excludeTestFiles
        self.excludeGeneratedFiles = excludeGeneratedFiles
    }

    public func merged(with other: FilePatternConfiguration) -> FilePatternConfiguration {
        return FilePatternConfiguration(
            include: include + other.include,
            exclude: exclude + other.exclude,
            excludeTestFiles: other.excludeTestFiles || excludeTestFiles,
            excludeGeneratedFiles: other.excludeGeneratedFiles || excludeGeneratedFiles
        )
    }

    public func shouldInclude(file: String, role: SourceRole? = nil) -> Bool {
        let path = URL(fileURLWithPath: file).path

        // A path by itself is not role metadata. Classified callers pass the
        // centralized role; compatibility callers fail closed as production.
        if excludeTestFiles && (role ?? .production) == .test {
            return false
        }

        // Check if it's a generated file
        if excludeGeneratedFiles && (
            path.contains(".generated") ||
            path.contains("+") ||
            path.hasSuffix(".pb.swift") ||
            path.hasSuffix(".api.swift")
        ) {
            return false
        }

        // Check explicit excludes
        for pattern in exclude {
            if path.contains(pattern) {
                return false
            }
        }

        // If no includes specified, include everything else
        if include.isEmpty {
            return true
        }

        // Check explicit includes
        for pattern in include {
            if path.contains(pattern) {
                return true
            }
        }

        return false
    }
}

extension FilePatternConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case include, exclude, excludeTestFiles, excludeGeneratedFiles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            include: try container.decodeIfPresent([String].self, forKey: .include) ?? [],
            exclude: try container.decodeIfPresent([String].self, forKey: .exclude) ?? [],
            excludeTestFiles: try container.decodeIfPresent(
                Bool.self,
                forKey: .excludeTestFiles
            ) ?? false,
            excludeGeneratedFiles: try container.decodeIfPresent(
                Bool.self,
                forKey: .excludeGeneratedFiles
            ) ?? true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(include, forKey: .include)
        try container.encode(exclude, forKey: .exclude)
        try container.encode(excludeTestFiles, forKey: .excludeTestFiles)
        try container.encode(excludeGeneratedFiles, forKey: .excludeGeneratedFiles)
    }
}

/// Conditional configuration based on file patterns
public struct ConditionalConfiguration: Equatable, Sendable {
    public let name: String
    public let condition: ConfigurationCondition
    public let ruleOverrides: [String: RuleSpecificConfiguration]
    public let priority: Int

    public init(
        name: String,
        condition: ConfigurationCondition,
        ruleOverrides: [String: RuleSpecificConfiguration] = [:],
        priority: Int = 0
    ) {
        self.name = name
        self.condition = condition
        self.ruleOverrides = ruleOverrides
        self.priority = priority
    }

    public func matches(file: String) -> Bool {
        return condition.matches(file: file)
    }
}

extension ConditionalConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, condition, ruleOverrides, priority
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            condition: try container.decode(ConfigurationCondition.self, forKey: .condition),
            ruleOverrides: try container.decodeIfPresent(
                [String: RuleSpecificConfiguration].self,
                forKey: .ruleOverrides
            ) ?? [:],
            priority: try container.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(condition, forKey: .condition)
        try container.encode(ruleOverrides, forKey: .ruleOverrides)
        try container.encode(priority, forKey: .priority)
    }
}

/// Conditions for applying configuration
public indirect enum ConfigurationCondition: Codable, Equatable, Sendable {
    case pathPattern(String)
    case fileName(String)
    case fileExtension(String)
    case directory(String)
    case any([ConfigurationCondition])
    case all([ConfigurationCondition])
    case not(ConfigurationCondition)
    case custom(String) // Custom expression

    public func matches(file: String) -> Bool {
        let url = URL(fileURLWithPath: file)

        switch self {
        case .pathPattern(let pattern):
            return file.contains(pattern) || url.path.contains(pattern)
        case .fileName(let name):
            return url.lastPathComponent == name
        case .fileExtension(let ext):
            return url.pathExtension == ext
        case .directory(let dir):
            return file.contains(dir)
        case .any(let conditions):
            return conditions.contains { $0.matches(file: file) }
        case .all(let conditions):
            return conditions.allSatisfy { $0.matches(file: file) }
        case .not(let condition):
            return !condition.matches(file: file)
        case .custom:
            // For now, return false for custom conditions
            // In the future, this could support expression evaluation
            return false
        }
    }
}

/// Shared defaults routed only to their exact owning rule options.
public struct ThresholdConfiguration: Equatable, Sendable {
    public let maxCyclomaticComplexity: Int
    public let maxMethodLength: Int
    /// Compatibility-only schema-v2 field. The former aggregate had no stable
    /// definition; configure the typed `god-class` metrics instead.
    public let maxTypeComplexity: Int
    public let maxNestingDepth: Int
    public let maxParameterCount: Int
    public let maxPropertyCount: Int
    public let maxFileLength: Int

    public init(
        maxCyclomaticComplexity: Int = 10,
        maxMethodLength: Int = 50,
        maxTypeComplexity: Int = 100,
        maxNestingDepth: Int = 5,
        maxParameterCount: Int = 5,
        maxPropertyCount: Int = 20,
        maxFileLength: Int = 400
    ) {
        self.maxCyclomaticComplexity = maxCyclomaticComplexity
        self.maxMethodLength = maxMethodLength
        self.maxTypeComplexity = maxTypeComplexity
        self.maxNestingDepth = maxNestingDepth
        self.maxParameterCount = maxParameterCount
        self.maxPropertyCount = maxPropertyCount
        self.maxFileLength = maxFileLength
    }

    func ruleParameters(for ruleID: String) -> [String: ConfigurationValue] {
        switch ruleID {
        case "cyclomatic-complexity":
            return ["maxComplexity": .integerValue(maxCyclomaticComplexity)]
        case "file-length":
            return ["maxFileLength": .integerValue(maxFileLength)]
        case "function-length":
            return ["maxFunctionLength": .integerValue(maxMethodLength)]
        case "god-class":
            return ["maxProperties": .integerValue(maxPropertyCount)]
        case "nesting-depth":
            return ["maxNestingDepth": .integerValue(maxNestingDepth)]
        case "parameter-count":
            return ["maxParameterCount": .integerValue(maxParameterCount)]
        default:
            return [:]
        }
    }
}

extension ThresholdConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case maxCyclomaticComplexity, maxMethodLength, maxTypeComplexity
        case maxNestingDepth, maxParameterCount, maxPropertyCount, maxFileLength
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maxCyclomaticComplexity: try container.decodeIfPresent(
                Int.self,
                forKey: .maxCyclomaticComplexity
            ) ?? 10,
            maxMethodLength: try container.decodeIfPresent(
                Int.self,
                forKey: .maxMethodLength
            ) ?? 50,
            maxTypeComplexity: try container.decodeIfPresent(
                Int.self,
                forKey: .maxTypeComplexity
            ) ?? 100,
            maxNestingDepth: try container.decodeIfPresent(
                Int.self,
                forKey: .maxNestingDepth
            ) ?? 5,
            maxParameterCount: try container.decodeIfPresent(
                Int.self,
                forKey: .maxParameterCount
            ) ?? 5,
            maxPropertyCount: try container.decodeIfPresent(
                Int.self,
                forKey: .maxPropertyCount
            ) ?? 20,
            maxFileLength: try container.decodeIfPresent(
                Int.self,
                forKey: .maxFileLength
            ) ?? 400
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(maxCyclomaticComplexity, forKey: .maxCyclomaticComplexity)
        try container.encode(maxMethodLength, forKey: .maxMethodLength)
        try container.encode(maxTypeComplexity, forKey: .maxTypeComplexity)
        try container.encode(maxNestingDepth, forKey: .maxNestingDepth)
        try container.encode(maxParameterCount, forKey: .maxParameterCount)
        try container.encode(maxPropertyCount, forKey: .maxPropertyCount)
        try container.encode(maxFileLength, forKey: .maxFileLength)
    }
}

/// Performance-related configuration
public struct PerformanceConfiguration: Codable, Equatable, Sendable {
    public let enableParallelAnalysis: Bool
    public let maxParallelFiles: Int
    public let memoryThresholdMB: Int
    public let enableIncrementalAnalysis: Bool
    public let cacheAnalysisResults: Bool
    public let analysisTimeoutSeconds: Int

    public init(
        enableParallelAnalysis: Bool = true,
        maxParallelFiles: Int = 0, // 0 means auto-detect
        memoryThresholdMB: Int = 1024,
        enableIncrementalAnalysis: Bool = false,
        cacheAnalysisResults: Bool = true,
        analysisTimeoutSeconds: Int = 60
    ) {
        self.enableParallelAnalysis = enableParallelAnalysis
        self.maxParallelFiles = maxParallelFiles > 0 ? maxParallelFiles : ProcessInfo.processInfo.processorCount
        self.memoryThresholdMB = memoryThresholdMB
        self.enableIncrementalAnalysis = enableIncrementalAnalysis
        self.cacheAnalysisResults = cacheAnalysisResults
        self.analysisTimeoutSeconds = analysisTimeoutSeconds
    }
}

/// Analysis scope configuration
public struct ScopeConfiguration: Equatable, Sendable {
    public let scope: AnalysisScope
    public let testPolicy: TestAnalysisPolicy
    public let roleMappings: [SourceRoleMapping]
    public let analyzeExtensions: Bool
    public let analyzeGeneratedCode: Bool
    public let minFileSizeLines: Int
    public let maxFileSizeLines: Int
    public let excludeEmptyFiles: Bool
    public let excludeVendorCode: Bool

    public init(
        scope: AnalysisScope = .production,
        testPolicy: TestAnalysisPolicy = .relaxed,
        roleMappings: [SourceRoleMapping] = [],
        analyzeTests: Bool? = nil,
        analyzeExtensions: Bool = true,
        analyzeGeneratedCode: Bool = false,
        minFileSizeLines: Int = 1,
        maxFileSizeLines: Int = 10000,
        excludeEmptyFiles: Bool = true,
        excludeVendorCode: Bool = true
    ) {
        self.scope = analyzeTests.map { $0 ? .all : .production } ?? scope
        self.testPolicy = testPolicy
        self.roleMappings = roleMappings
        self.analyzeExtensions = analyzeExtensions
        self.analyzeGeneratedCode = analyzeGeneratedCode
        self.minFileSizeLines = minFileSizeLines
        self.maxFileSizeLines = maxFileSizeLines
        self.excludeEmptyFiles = excludeEmptyFiles
        self.excludeVendorCode = excludeVendorCode
    }

    @available(*, deprecated, message: "Use scope instead")
    public var analyzeTests: Bool {
        scope != .production
    }
}

extension ScopeConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case scope, testPolicy, roleMappings, analyzeTests, analyzeExtensions
        case analyzeGeneratedCode, minFileSizeLines, maxFileSizeLines
        case excludeEmptyFiles, excludeVendorCode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.scope), container.contains(.analyzeTests) {
            throw DecodingError.dataCorruptedError(
                forKey: .scope,
                in: container,
                debugDescription: "scope and deprecated analyzeTests cannot both be supplied"
            )
        }
        let decodedScope: AnalysisScope
        if container.contains(.scope) {
            decodedScope = try container.decode(AnalysisScope.self, forKey: .scope)
        } else if container.contains(.analyzeTests) {
            decodedScope = try container.decode(Bool.self, forKey: .analyzeTests) ? .all : .production
        } else {
            decodedScope = .production
        }
        self.init(
            scope: decodedScope,
            testPolicy: try container.decodeIfPresent(TestAnalysisPolicy.self, forKey: .testPolicy) ?? .relaxed,
            roleMappings: try container.decodeIfPresent([SourceRoleMapping].self, forKey: .roleMappings) ?? [],
            analyzeExtensions: try container.decodeIfPresent(Bool.self, forKey: .analyzeExtensions) ?? true,
            analyzeGeneratedCode: try container.decodeIfPresent(Bool.self, forKey: .analyzeGeneratedCode) ?? false,
            minFileSizeLines: try container.decodeIfPresent(Int.self, forKey: .minFileSizeLines) ?? 1,
            maxFileSizeLines: try container.decodeIfPresent(Int.self, forKey: .maxFileSizeLines) ?? 10_000,
            excludeEmptyFiles: try container.decodeIfPresent(Bool.self, forKey: .excludeEmptyFiles) ?? true,
            excludeVendorCode: try container.decodeIfPresent(Bool.self, forKey: .excludeVendorCode) ?? true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(scope, forKey: .scope)
        try container.encode(testPolicy, forKey: .testPolicy)
        try container.encode(roleMappings, forKey: .roleMappings)
        try container.encode(analyzeExtensions, forKey: .analyzeExtensions)
        try container.encode(analyzeGeneratedCode, forKey: .analyzeGeneratedCode)
        try container.encode(minFileSizeLines, forKey: .minFileSizeLines)
        try container.encode(maxFileSizeLines, forKey: .maxFileSizeLines)
        try container.encode(excludeEmptyFiles, forKey: .excludeEmptyFiles)
        try container.encode(excludeVendorCode, forKey: .excludeVendorCode)
    }
}

// MARK: - Convenience Extensions

extension AdvancedConfiguration {
    /// Create configuration for common scenarios
    public static let strict = AdvancedConfiguration(
        thresholds: ThresholdConfiguration(
            maxCyclomaticComplexity: 5,
            maxMethodLength: 30,
            maxTypeComplexity: 50,
            maxNestingDepth: 3,
            maxParameterCount: 4,
            maxPropertyCount: 15,
            maxFileLength: 300
        ),
        performanceSettings: PerformanceConfiguration(
            enableParallelAnalysis: true,
            maxParallelFiles: 8,
            memoryThresholdMB: 2048,
            enableIncrementalAnalysis: true
        ),
        scopeSettings: ScopeConfiguration(
            scope: .production,
            analyzeGeneratedCode: false,
            maxFileSizeLines: 5000
        )
    )

    public static let lenient = AdvancedConfiguration(
        thresholds: ThresholdConfiguration(
            maxCyclomaticComplexity: 20,
            maxMethodLength: 100,
            maxTypeComplexity: 200,
            maxNestingDepth: 6,
            maxParameterCount: 8,
            maxPropertyCount: 30,
            maxFileLength: 1000
        ),
        performanceSettings: PerformanceConfiguration(
            enableParallelAnalysis: false,
            memoryThresholdMB: 512,
            enableIncrementalAnalysis: false
        ),
        scopeSettings: ScopeConfiguration(
            analyzeTests: false,
            analyzeGeneratedCode: true
        )
    )
}
