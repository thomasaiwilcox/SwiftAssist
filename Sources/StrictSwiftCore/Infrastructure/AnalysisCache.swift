import Foundation

/// Fingerprint for identifying a source file's state
public struct FileFingerprint: Codable, Hashable, Sendable {
    /// Absolute path to the file
    public let path: String
    /// FNV-1a hash of the file contents
    public let contentHash: UInt64
    /// File modification date
    public let modificationDate: Date
    /// Size in bytes
    public let size: Int64

    public init(path: String, contentHash: UInt64, modificationDate: Date, size: Int64) {
        self.path = path
        self.contentHash = contentHash
        self.modificationDate = modificationDate
        self.size = size
    }

    /// Create a fingerprint from a file URL
    public init(url: URL) throws {
        self.path = url.path

        // Get file attributes
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        self.modificationDate = attributes[.modificationDate] as? Date ?? .distantPast
        self.size = attributes[.size] as? Int64 ?? 0

        // Compute content hash
        let content = try String(contentsOf: url, encoding: .utf8)
        self.contentHash = Self.fnv1aHash(content)
    }

    /// Create a fingerprint from source content. Synthetic content has no
    /// filesystem modification time, so the default sentinel is deterministic.
    public init(path: String, content: String, modificationDate: Date = .distantPast) {
        self.path = path
        self.contentHash = Self.fnv1aHash(content)
        self.modificationDate = modificationDate
        self.size = Int64(content.utf8.count)
    }

    /// FNV-1a hash algorithm (fast, good distribution)
    public static func fnv1aHash(_ string: String) -> UInt64 {
        let fnvPrime: UInt64 = 1099511628211
        let fnvOffset: UInt64 = 14695981039346656037

        var hash = fnvOffset
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* fnvPrime
        }
        return hash
    }
}

/// Cached analysis result for a single file
public struct CachedFileResult: Codable, Sendable {
    /// Fingerprint of the file when analyzed
    public let fingerprint: FileFingerprint
    /// Violations found in this file
    public let violations: [Violation]
    /// When the analysis was performed
    public let analyzedAt: Date
    /// Version of StrictSwift used for analysis
    public let analyzerVersion: String
    /// Role used when evaluating role-specific rules.
    public let sourceRole: SourceRole?
    public let targetName: String?

    public init(
        fingerprint: FileFingerprint,
        violations: [Violation],
        analyzerVersion: String,
        sourceRole: SourceRole? = nil,
        targetName: String? = nil
    ) {
        self.fingerprint = fingerprint
        self.violations = violations
        self.analyzedAt = Date()
        self.analyzerVersion = analyzerVersion
        self.sourceRole = sourceRole == .test ? .test : nil
        self.targetName = targetName
    }
}

/// Cache metadata for invalidation
public struct CacheMetadata: Codable, Sendable {
    /// Hash of the configuration used
    public let configurationHash: UInt64
    /// Version of the cache format
    public let formatVersion: Int
    /// When the cache was created
    public let createdAt: Date
    /// Analysis-cache compatibility identifier, deliberately independent of
    /// the SwiftAssist product version.
    public let analyzerVersion: String

    public static let currentFormatVersion = 3
    public static let currentCompatibilityVersion = "swiftassist-analysis-cache-v3"

    public init(configurationHash: UInt64) {
        self.configurationHash = configurationHash
        self.formatVersion = Self.currentFormatVersion
        self.createdAt = Date()
        self.analyzerVersion = Self.currentCompatibilityVersion
    }

    /// Check if cache is valid for given configuration
    public func isValid(for configHash: UInt64) -> Bool {
        return formatVersion == Self.currentFormatVersion &&
               analyzerVersion == Self.currentCompatibilityVersion &&
               configurationHash == configHash
    }
}

/// Disk-persisted cache for analysis results
public actor AnalysisCache {
    /// Directory where cache files are stored
    private let cacheDirectory: URL
    /// In-memory cache for fast access
    private var memoryCache: [String: CachedFileResult] = [:]
    /// Cache metadata
    private var metadata: CacheMetadata?
    /// Configuration hash for invalidation
    private let configurationHash: UInt64
    /// Whether cache is enabled
    private let isEnabled: Bool

    /// Stable for the lifetime of this process and different whenever the
    /// linked analyzer implementation changes, even if the product version
    /// and public rule descriptors do not.
    private static let currentProcessImplementationFingerprint: String = {
        guard let executableURL = Bundle.main.executableURL,
              let digest = try? SHA256Digest.hexDigest(contentsOf: executableURL) else {
            StrictSwiftLogger.debug(
                "Could not fingerprint the analyzer executable; persisted cache reuse is disabled for this process"
            )
            return "unavailable:\(UUID().uuidString)"
        }
        return "executable-sha256:\(digest)"
    }()

    /// Default cache directory name
    public static let defaultCacheDirectoryName = ".strictswift-cache"

    /// Initialize cache with configuration
    public init(projectRoot: URL, configuration: Configuration, enabled: Bool = true) {
        self.init(
            projectRoot: projectRoot,
            configuration: configuration,
            enabled: enabled,
            analysisImplementationFingerprint: Self.currentProcessImplementationFingerprint
        )
    }

    init(
        projectRoot: URL,
        configuration: Configuration,
        enabled: Bool = true,
        analysisImplementationFingerprint: String
    ) {
        self.cacheDirectory = projectRoot.appendingPathComponent(Self.defaultCacheDirectoryName)
        self.configurationHash = Self.hashConfiguration(
            configuration,
            projectRoot: projectRoot,
            analysisImplementationFingerprint: analysisImplementationFingerprint
        )
        self.isEnabled = enabled
    }

    /// Initialize cache for a specific directory (for testing)
    public init(cacheDirectory: URL, configurationHash: UInt64, enabled: Bool = true) {
        self.cacheDirectory = cacheDirectory
        self.configurationHash = configurationHash
        self.isEnabled = enabled
    }

    // MARK: - Public API

    /// Load cache from disk
    public func load() async throws {
        guard isEnabled else { return }

        let metadataURL = cacheDirectory.appendingPathComponent("metadata.json")

        guard FileManager.default.fileExists(atPath: metadataURL.path) else {
            // No cache exists yet
            return
        }

        // Load and validate metadata
        let metadataData = try BoundedFileReader.read(
            from: metadataURL,
            maximumBytes: StructuredDocumentLimits.evidenceOrState
        )
        let loadedMetadata = try JSONDecoder().decode(CacheMetadata.self, from: metadataData)

        guard loadedMetadata.isValid(for: configurationHash) else {
            // Configuration changed, invalidate cache
            try await clear()
            return
        }

        self.metadata = loadedMetadata

        // Load cached results
        let resultsURL = cacheDirectory.appendingPathComponent("results.json")
        if FileManager.default.fileExists(atPath: resultsURL.path) {
            let resultsData = try BoundedFileReader.read(
                from: resultsURL,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
            let results = try JSONDecoder().decode([CachedFileResult].self, from: resultsData)

            for result in results {
                memoryCache[result.fingerprint.path] = result
            }
        }
    }

    /// Save cache to disk
    public func save() async throws {
        guard isEnabled else { return }

        // Create cache directory if needed
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        // Save metadata
        let metadata = CacheMetadata(configurationHash: configurationHash)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let metadataData = try encoder.encode(metadata)
        try metadataData.write(to: cacheDirectory.appendingPathComponent("metadata.json"))

        // Save results
        let results = memoryCache.values.sorted { $0.fingerprint.path < $1.fingerprint.path }
        let resultsData = try encoder.encode(results)
        try resultsData.write(to: cacheDirectory.appendingPathComponent("results.json"))

        self.metadata = metadata
    }

    /// Get cached result for a file if valid
    public func getCachedResult(
        for url: URL,
        sourceRole: SourceRole = .production,
        targetName: String? = nil
    ) async -> CachedFileResult? {
        guard isEnabled else { return nil }

        guard let cached = memoryCache[url.path] else {
            return nil
        }

        guard cached.analyzerVersion == CacheMetadata.currentCompatibilityVersion else {
            memoryCache.removeValue(forKey: url.path)
            return nil
        }

        // Validate fingerprint is still current
        do {
            let currentFingerprint = try FileFingerprint(url: url)
            if cached.fingerprint == currentFingerprint,
               (cached.sourceRole ?? .production) == sourceRole {
                guard cached.targetName == targetName else { return nil }
                return cached
            }
        } catch {
            // Best-effort: an unreadable or deleted source is a cache miss; stale data is removed below.
            StrictSwiftLogger.debug("Cache fingerprint check failed for \(url.path): \(error)")
        }

        // Fingerprint doesn't match, remove stale cache
        memoryCache.removeValue(forKey: url.path)
        return nil
    }

    /// Cache analysis result for a file
    public func cacheResult(
        for url: URL,
        violations: [Violation],
        sourceRole: SourceRole = .production,
        targetName: String? = nil
    ) async {
        guard isEnabled else { return }

        do {
            let fingerprint = try FileFingerprint(url: url)
            let result = CachedFileResult(
                fingerprint: fingerprint,
                violations: violations,
                analyzerVersion: CacheMetadata.currentCompatibilityVersion,
                sourceRole: sourceRole,
                targetName: targetName
            )
            memoryCache[url.path] = result
        } catch {
            // Best-effort: caching is optional and analysis remains authoritative without this entry.
            StrictSwiftLogger.debug("Failed to cache result for \(url.path): \(error)")
        }
    }

    /// Clear the cache
    public func clear() async throws {
        memoryCache.removeAll()
        metadata = nil

        if FileManager.default.fileExists(atPath: cacheDirectory.path) {
            try FileManager.default.removeItem(at: cacheDirectory)
        }
    }

    /// Get cache statistics
    public var statistics: CacheStatistics {
        return CacheStatistics(
            cachedFileCount: memoryCache.count,
            cacheDirectory: cacheDirectory,
            isEnabled: isEnabled,
            configurationHash: configurationHash
        )
    }

    // MARK: - Private Helpers

    /// Hash configuration for cache invalidation
    /// IMPORTANT: This hash must include ALL configuration that affects analysis results
    private static func hashConfiguration(
        _ config: Configuration,
        projectRoot: URL? = nil,
        analysisImplementationFingerprint: String
    ) -> UInt64 {
        var hashString = basicConfigurationHash(
            config,
            analysisImplementationFingerprint: analysisImplementationFingerprint
        )
        appendCategoryHashes(config.rules, to: &hashString)
        appendAdvancedHashes(config.advanced, to: &hashString)
        appendBaselineHash(config.baseline, to: &hashString)
        appendSemanticHashes(config, to: &hashString)
        appendEvidenceHash(
            path: config.compilerEvidence,
            kind: "compilerEvidence",
            projectRoot: projectRoot,
            to: &hashString
        )
        appendEvidenceHash(
            path: config.projectEvidence,
            kind: "projectEvidence",
            projectRoot: projectRoot,
            to: &hashString
        )
        if let projectRoot {
            let semanticBuildPath = config.resolvedSemanticBuildPath(projectRoot: projectRoot)
            let capabilities = SemanticCapabilityDetector(
                projectRoot: projectRoot,
                buildPath: semanticBuildPath
            ).detect()
            hashString += ":sourceKit=\(capabilities.sourceKitAvailable)"
            hashString += ":buildArtifacts=\(capabilities.buildArtifactsExist)"
            hashString += ":semanticBuildMetadata=" +
                (capabilities.buildMetadataFingerprint ?? "none")
        }
        return FileFingerprint.fnv1aHash(hashString)
    }

    private static func basicConfigurationHash(
        _ config: Configuration,
        analysisImplementationFingerprint: String
    ) -> String {
        "schema:\(config.schema)"
            + ":implementation:\(analysisImplementationFingerprint)"
            + ":registry:\(RuleEngine.defaultRegistry.fingerprint)"
            + config.profile.rawValue
            + String(config.maxJobs)
            + config.include.joined(separator: "|")
            + config.exclude.joined(separator: "|")
    }

    private static func appendCategoryHashes(_ rules: RulesConfiguration, to hash: inout String) {
        let categories: [(String, RuleConfiguration)] = [
            ("safety", rules.safety),
            ("concurrency", rules.concurrency),
            ("memory", rules.memory),
            ("architecture", rules.architecture),
            ("complexity", rules.complexity),
            ("performance", rules.performance),
            ("monolith", rules.monolith),
            ("dependency", rules.dependency),
            ("security", rules.security),
            ("testing", rules.testing),
        ]
        for (name, ruleConfig) in categories {
            hash += "\(name):\(ruleConfig.enabled):\(ruleConfig.severity.rawValue)"
            for (key, value) in ruleConfig.options.sorted(by: { $0.key < $1.key }) {
                hash += ":\(key)=\(value)"
            }
        }
    }

    private static func appendAdvancedHashes(_ advanced: AdvancedConfiguration, to hash: inout String) {
        let thresholds = advanced.thresholds
        hash += "thresholds:\(thresholds.maxCyclomaticComplexity):\(thresholds.maxMethodLength)"
        hash += ":\(thresholds.maxNestingDepth):\(thresholds.maxParameterCount)"
        hash += ":\(thresholds.maxPropertyCount):\(thresholds.maxFileLength)"
        for (ruleId, settings) in advanced.ruleSettings.sorted(by: { $0.key < $1.key }) {
            appendRuleSettings(settings, ruleId: ruleId, prefix: "", to: &hash)
        }
        for conditional in advanced.conditionalSettings.sorted(by: { $0.name < $1.name }) {
            hash += "cond:\(conditional.name):\(conditional.priority)"
            hash += ":condition=\(hashCondition(conditional.condition))"
            for (ruleId, settings) in conditional.ruleOverrides.sorted(by: { $0.key < $1.key }) {
                appendRuleSettings(settings, ruleId: ruleId, prefix: "cond_", isOverride: true, to: &hash)
            }
        }
        let scope = advanced.scopeSettings
        hash += "scope:\(scope.scope.rawValue):\(scope.testPolicy.rawValue)"
        for mapping in scope.roleMappings {
            hash += ":role=\(mapping.role.rawValue):\(mapping.paths.sorted().joined(separator: ","))"
        }
        hash += ":\(scope.analyzeExtensions):\(scope.analyzeGeneratedCode)"
        hash += ":\(scope.minFileSizeLines):\(scope.maxFileSizeLines):\(scope.excludeEmptyFiles):\(scope.excludeVendorCode)"
        let performance = advanced.performanceSettings
        hash += "perf:\(performance.enableParallelAnalysis):\(performance.enableIncrementalAnalysis)"
        hash += ":\(performance.analysisTimeoutSeconds):\(performance.maxParallelFiles)"
        hash += ":\(performance.memoryThresholdMB):\(performance.cacheAnalysisResults)"
    }

    private static func appendRuleSettings(
        _ settings: RuleSpecificConfiguration,
        ruleId: String,
        prefix: String,
        isOverride: Bool = false,
        to hash: inout String
    ) {
        let label = isOverride ? ":override:" : "rule:"
        hash += "\(label)\(ruleId):\(settings.enabled):\(settings.severity.rawValue)"
        for (key, value) in settings.parameters.sorted(by: { $0.key < $1.key }) {
            hash += ":\(prefix)\(key)=\(value.asString)"
        }
        let patterns = settings.filePatterns
        hash += ":\(prefix)inc=\(patterns.include.joined(separator: ","))"
        hash += ":\(prefix)exc=\(patterns.exclude.joined(separator: ","))"
        hash += ":\(prefix)noTest=\(patterns.excludeTestFiles):\(prefix)noGen=\(patterns.excludeGeneratedFiles)"
    }

    private static func appendBaselineHash(_ baseline: BaselineConfiguration?, to hash: inout String) {
        if let baseline {
            hash += "baseline:v\(baseline.schemaVersion)"
            hash += ":created=\(baseline.created.timeIntervalSince1970)"
            if let expires = baseline.expires {
                hash += ":expires=\(expires.timeIntervalSince1970)"
            }
            hash += ":violations=\(baseline.violations.count)"
            for violation in baseline.violations {
                hash += ":\(violation.ruleId):\(violation.fingerprint):\(violation.stableId ?? "legacy")"
            }
        } else {
            hash += "baseline:none"
        }
    }

    private static func appendSemanticHashes(_ config: Configuration, to hash: inout String) {
        hash += "enhanced:\(config.useEnhancedRules)"
        if let mode = config.semanticMode {
            hash += ":semanticMode=\(mode.rawValue)"
        } else {
            hash += ":semanticMode=none"
        }
        if let strict = config.semanticStrict {
            hash += ":semanticStrict=\(strict)"
        } else {
            hash += ":semanticStrict=none"
        }
        hash += ":semanticBuildPath=\(config.semanticBuildPath ?? "none")"
        if let modes = config.perRuleSemanticModes {
            for (ruleId, mode) in modes.sorted(by: { $0.key < $1.key }) {
                hash += ":ruleMode:\(ruleId)=\(mode.rawValue)"
            }
        }
        if let strictSettings = config.perRuleSemanticStrict {
            for (ruleId, strict) in strictSettings.sorted(by: { $0.key < $1.key }) {
                hash += ":ruleStrict:\(ruleId)=\(strict)"
            }
        }
        let requiredCapabilities = config.requiredCapabilities.map(\.rawValue).sorted().joined(separator: ",")
        hash += ":requiredCapabilities=\(requiredCapabilities)"
    }

    private static func appendEvidenceHash(
        path: String?,
        kind: String,
        projectRoot: URL?,
        to hash: inout String
    ) {
        guard let path else {
            hash += ":\(kind)=none"
            return
        }
        let url = path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : projectRoot?.appendingPathComponent(path) ?? URL(fileURLWithPath: path)
        hash += ":\(kind)Path=\(path)"
        if let digest = try? SHA256Digest.hexDigest(contentsOf: url) {
            hash += ":\(kind)SHA256=\(digest)"
        } else {
            hash += ":\(kind)SHA256=unreadable"
        }
    }

    /// Hash a configuration condition recursively
    private static func hashCondition(_ condition: ConfigurationCondition) -> String {
        switch condition {
        case .pathPattern(let pattern):
            return "path:\(pattern)"
        case .fileName(let name):
            return "file:\(name)"
        case .fileExtension(let ext):
            return "ext:\(ext)"
        case .directory(let dir):
            return "dir:\(dir)"
        case .any(let conditions):
            return "any:[\(conditions.map { hashCondition($0) }.joined(separator: ","))]"
        case .all(let conditions):
            return "all:[\(conditions.map { hashCondition($0) }.joined(separator: ","))]"
        case .not(let condition):
            return "not:\(hashCondition(condition))"
        case .custom(let expr):
            return "custom:\(expr)"
        }
    }
}

/// Statistics about cache state
public struct CacheStatistics: Sendable {
    public let cachedFileCount: Int
    public let cacheDirectory: URL
    public let isEnabled: Bool
    public let configurationHash: UInt64

    public var description: String {
        if isEnabled {
            return "Cache: \(cachedFileCount) files cached at \(cacheDirectory.path)"
        } else {
            return "Cache: disabled"
        }
    }
}
