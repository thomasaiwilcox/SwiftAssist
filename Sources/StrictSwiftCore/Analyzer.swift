import Foundation
import SystemPackage

// strictswift:ignore-file circular-dependency -- Configuration↔Profile is intentional

/// Thread-safe holder for cached RuleEngine
private actor RuleEngineCache {
    private var engine: RuleEngine?

    func getOrCreate() throws -> RuleEngine {
        if let engine = engine {
            return engine
        }
        let newEngine = try RuleEngine()
        engine = newEngine
        return newEngine
    }
}

private struct PreparedAnalysis {
    let sourceFiles: [SourceFile]
    let includedFiles: [SourceFile]
    let context: AnalysisContext
    let ruleEngine: RuleEngine
}

private struct CachePartition {
    var violations: [Violation] = []
    var filesToAnalyze: [SourceFile] = []
}

/// Main analyzer that orchestrates StrictSwift analysis
public final class Analyzer: Sendable {
    private let configuration: Configuration
    private let cache: AnalysisCache?
    private let projectRoot: URL
    private let authoritativeSourceRole: SourceRole?
    private let targetName: String?
    private let ruleEngineCache = RuleEngineCache()

    public init(
        configuration: Configuration,
        projectRoot: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        sourceRole: SourceRole? = nil,
        targetName: String? = nil
    ) {
        self.configuration = configuration
        self.cache = nil
        self.projectRoot = projectRoot.standardizedFileURL
        self.authoritativeSourceRole = sourceRole
        self.targetName = targetName
    }

    /// Initialize with optional caching for incremental analysis
    public init(
        configuration: Configuration,
        cache: AnalysisCache?,
        projectRoot: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        sourceRole: SourceRole? = nil,
        targetName: String? = nil
    ) {
        self.configuration = configuration
        self.cache = cache
        self.projectRoot = projectRoot.standardizedFileURL
        self.authoritativeSourceRole = sourceRole
        self.targetName = targetName
    }

    /// Analyze the given paths for violations
    public func analyze(paths: [String]) async throws -> [Violation] {
        try await analyzeDetailed(paths: paths).violations
    }

    /// Analyze paths and return findings plus capability and abstention metadata.
    public func analyzeDetailed(paths: [String]) async throws -> AnalyzerResult {
        try configuration.validate()
        let snapshot = try await loadWorkspace(paths: paths)
        return try await analyzeDetailed(snapshot: snapshot)
    }

    /// Runs analysis against an already parsed immutable workspace. Change
    /// review uses this entry point to guarantee that inventory and findings
    /// refer to exactly the same candidate bytes.
    public func analyzeDetailed(snapshot: WorkspaceSnapshot) async throws -> AnalyzerResult {
        try configuration.validate()
        let scope = configuration.advanced.scopeSettings.scope
        let roles: [SourceRole] = scope == .all
            ? [.production, .test]
            : [scope == .tests ? .test : .production]
        var groups: [SourceRole: RoleAnalysisResult] = [:]
        var warnings: Set<String> = []
        for role in roles {
            let result = try await analyzeDetailed(snapshot: snapshot, role: role)
            groups[role] = RoleAnalysisResult(
                role: role,
                violations: result.violations,
                capabilities: result.capabilities,
                skippedRules: result.skippedRules,
                sourceCount: result.sourceCount,
                semanticStatus: result.semanticStatus
            )
            warnings.formUnion(result.classificationWarnings)
        }
        return AnalyzerResult(
            violations: deduplicatedAndSorted(
                roles.flatMap { groups[$0]?.violations ?? [] }
            ),
            capabilities: groups.values.reduce(into: Set<AnalysisCapability>()) {
                $0.formUnion($1.capabilities)
            },
            skippedRules: Array(Set(groups.values.flatMap(\.skippedRules))).sorted {
                if $0.ruleId != $1.ruleId { return $0.ruleId < $1.ruleId }
                return $0.reason < $1.reason
            },
            analysisScope: scope,
            groups: groups,
            classificationWarnings: warnings.sorted(),
            sourceCount: groups.values.reduce(0) { $0 + $1.sourceCount },
            semanticStatus: SemanticExecutionStatus.conservative(
                roles.compactMap { groups[$0]?.semanticStatus }
            ),
            semanticStatuses: groups.mapValues(\.semanticStatus)
        )
    }

    private func analyzeDetailed(
        snapshot: WorkspaceSnapshot,
        role: SourceRole
    ) async throws -> AnalyzerResult {
        let prepared = try await prepareAnalysis(snapshot: snapshot, role: role)
        let violations = await prepared.ruleEngine.analyze(
            prepared.includedFiles,
            in: prepared.context,
            configuration: configuration
        )

        // Apply baseline filtering if configured
        let finalViolations: [Violation]
        if let baseline = configuration.baseline {
            finalViolations = filterWithBaseline(violations, baseline: baseline, projectRoot: projectRoot)
        } else {
            finalViolations = violations
        }
        let semanticStatus = try await semanticCoordinator.finalize(context: prepared.context)

        return AnalyzerResult(
            violations: finalViolations,
            capabilities: prepared.context.capabilities,
            skippedRules: prepared.context.skippedRules,
            analysisScope: role == .test ? .tests : .production,
            groups: [:],
            classificationWarnings: classificationWarnings(for: prepared.sourceFiles),
            sourceCount: prepared.includedFiles.count,
            semanticStatus: semanticStatus,
            semanticStatuses: [role: semanticStatus]
        )
    }

    /// Analyze with incremental caching support
    /// Returns violations and statistics about cache hits/misses
    public func analyzeIncremental(paths: [String]) async throws -> IncrementalAnalysisResult {
        try configuration.validate()
        let snapshot = try await loadWorkspace(paths: paths)
        let scope = configuration.advanced.scopeSettings.scope
        let roles: [SourceRole] = scope == .all
            ? [.production, .test]
            : [scope == .tests ? .test : .production]
        var roleResults: [SourceRole: RoleAnalysisResult] = [:]
        var warnings: Set<String> = []
        var cachedCount = 0
        var analyzedCount = 0
        for role in roles {
            let result = try await analyzeIncremental(snapshot: snapshot, role: role)
            cachedCount += result.cachedFileCount
            analyzedCount += result.analyzedFileCount
            warnings.formUnion(result.classificationWarnings)
            roleResults[role] = RoleAnalysisResult(
                role: role,
                violations: result.violations,
                capabilities: result.capabilities,
                skippedRules: result.skippedRules,
                sourceCount: result.totalFileCount,
                semanticStatus: result.semanticStatus
            )
        }
        let total = cachedCount + analyzedCount
        return IncrementalAnalysisResult(
            violations: deduplicatedAndSorted(
                roles.flatMap { roleResults[$0]?.violations ?? [] }
            ),
            cachedFileCount: cachedCount,
            analyzedFileCount: analyzedCount,
            cacheHitRate: total == 0 ? 0 : Double(cachedCount) / Double(total),
            capabilities: roleResults.values.reduce(into: Set<AnalysisCapability>()) {
                $0.formUnion($1.capabilities)
            },
            skippedRules: Array(Set(roleResults.values.flatMap(\.skippedRules))).sorted {
                if $0.ruleId != $1.ruleId { return $0.ruleId < $1.ruleId }
                return $0.reason < $1.reason
            },
            analysisScope: scope,
            groups: roleResults,
            classificationWarnings: warnings.sorted(),
            semanticStatus: SemanticExecutionStatus.conservative(
                roles.compactMap { roleResults[$0]?.semanticStatus }
            ),
            semanticStatuses: roleResults.mapValues(\.semanticStatus)
        )
    }

    private func analyzeIncremental(
        snapshot: WorkspaceSnapshot,
        role: SourceRole
    ) async throws -> IncrementalAnalysisResult {
        guard let cache = cache else {
            // Fall back to regular analysis if no cache
            let result = try await analyzeDetailed(snapshot: snapshot, role: role)
            return IncrementalAnalysisResult(
                violations: result.violations,
                cachedFileCount: 0,
                analyzedFileCount: result.sourceCount,
                cacheHitRate: 0.0,
                capabilities: result.capabilities,
                skippedRules: result.skippedRules,
                analysisScope: role == .test ? .tests : .production,
                groups: result.groups,
                classificationWarnings: result.classificationWarnings,
                semanticStatus: result.semanticStatus,
                semanticStatuses: result.semanticStatuses
            )
        }

        // Load cache from disk
        try await cache.load()

        let prepared = try await prepareAnalysis(snapshot: snapshot, role: role)
        var partition = await partitionCache(
            for: prepared.includedFiles,
            cache: cache
        )
        var newViolations = try await analyzeAndCache(
            partition.filesToAnalyze,
            context: prepared.context,
            cache: cache
        )

        // Cross-file rules are not stored in per-file cache entries. Re-run
        // only that small rule subset against the full project so a fully
        // cached run cannot silently lose project-graph findings.
        let crossFileViolations = try await analyzeCrossFileRules(
            files: prepared.includedFiles,
            context: prepared.context
        )
        let crossFileRuleIds = crossFileRuleIdentifiers
        partition.violations.removeAll { crossFileRuleIds.contains($0.ruleId) }
        newViolations.append(contentsOf: crossFileViolations)

        let allViolations = deduplicatedAndSorted(partition.violations + newViolations)

        // Apply baseline filtering if configured
        let finalViolations: [Violation]
        if let baseline = configuration.baseline {
            finalViolations = filterWithBaseline(allViolations, baseline: baseline, projectRoot: projectRoot)
        } else {
            finalViolations = allViolations
        }

        // Persist cache
        try await cache.save()

        // Log semantic resolution statistics
        await semanticCoordinator.logStatistics(context: prepared.context)
        let semanticStatus = try await semanticCoordinator.finalize(context: prepared.context)

        let totalFiles = prepared.includedFiles.count
        let cachedFiles = totalFiles - partition.filesToAnalyze.count
        let hitRate = totalFiles > 0 ? Double(cachedFiles) / Double(totalFiles) : 0.0

        return IncrementalAnalysisResult(
            violations: finalViolations,
            cachedFileCount: cachedFiles,
            analyzedFileCount: partition.filesToAnalyze.count,
            cacheHitRate: hitRate,
            capabilities: prepared.context.capabilities,
            skippedRules: prepared.context.skippedRules,
            analysisScope: role == .test ? .tests : .production,
            classificationWarnings: classificationWarnings(for: prepared.includedFiles),
            semanticStatus: semanticStatus,
            semanticStatuses: [role: semanticStatus]
        )
    }

    private var semanticCoordinator: SemanticAnalysisCoordinator {
        SemanticAnalysisCoordinator(configuration: configuration)
    }

    private func prepareAnalysis(
        snapshot: WorkspaceSnapshot,
        role: SourceRole
    ) async throws -> PreparedAnalysis {
        let sourceFiles = snapshot.sourceFiles.filter { $0.sourceRole == role }
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        let includedFiles = sourceFiles.filter { context.isIncluded($0.path) }
        includedFiles.forEach(context.addSourceFile)
        if role == .test {
            snapshot.sourceFiles
                .filter { $0.sourceRole != .test }
                .forEach(context.addAssertionEvidenceSourceFile)
        }

        try await semanticCoordinator.initialize(context: context)
        let ruleEngine = try await ruleEngineCache.getOrCreate()
        try await initializeCompilerEvidence(
            context: context,
            sourceFiles: includedFiles,
            ruleEngine: ruleEngine
        )
        try await initializeProjectEvidence(
            context: context,
            sourceFiles: includedFiles,
            ruleEngine: ruleEngine
        )
        try validateRequiredCapabilities(in: context)
        await ruleEngine.recordCapabilityAbstentions(
            for: includedFiles,
            in: context,
            configuration: configuration
        )
        return PreparedAnalysis(
            sourceFiles: sourceFiles,
            includedFiles: includedFiles,
            context: context,
            ruleEngine: ruleEngine
        )
    }

    private func partitionCache(
        for files: [SourceFile],
        cache: AnalysisCache
    ) async -> CachePartition {
        let includedPaths = Set(files.map { $0.url.path })
        var partition = CachePartition()
        for file in files {
            if let cached = await cache.getCachedResult(
                for: file.url,
                sourceRole: file.sourceRole,
                targetName: file.targetName
            ) {
                partition.violations.append(contentsOf: cached.violations.filter {
                    includedPaths.contains($0.location.file.path)
                })
            } else {
                partition.filesToAnalyze.append(file)
            }
        }
        return partition
    }

    private func analyzeAndCache(
        _ files: [SourceFile],
        context: AnalysisContext,
        cache: AnalysisCache
    ) async throws -> [Violation] {
        guard !files.isEmpty else { return [] }
        let fileLocalRules = RuleEngine.defaultRules.filter {
            !crossFileRuleIdentifiers.contains($0.id)
        }
        let engine = try RuleEngine(rules: fileLocalRules)
        let violations = await engine.analyze(files, in: context, configuration: configuration)
        for file in files {
            await cache.cacheResult(
                for: file.url,
                violations: violations.filter { $0.location.file.path == file.url.path },
                sourceRole: file.sourceRole,
                targetName: file.targetName
            )
        }
        return violations
    }

    /// Rules that require cross-file analysis and can't be cached per-file
    /// NOTE: These must match the actual rule IDs (hyphenated format for dead-code)
    private var crossFileRuleIdentifiers: Set<String> {
        return [
            "circular-dependency",
            "layered-dependencies",
            "module-boundary",
            "dead-code",
            "god-class",
            "coupling-metrics",
            "code-duplication",
            "non-sendable-capture",
            // Compiler evidence is external run state and is never persisted in
            // per-file syntax cache entries. Re-evaluate it on every run.
            "actor-isolation",
            "data-race",
            "exclusive-access",
            "main-thread-ui",
            "mutable-static",
            "global-state",
            "main-actor-blocking",
            "critical-section-await",
            "deprecated-api",
            "api-availability",
            "app-extension-api",
            "apple-target-capability",
            "apple-privacy-metadata",
            "apple-bundle-resource",
            "apple-build-configuration",
            "apple-persistence-configuration"
        ]
    }

    /// Analyze only cross-file rules that require full project context
    private func analyzeCrossFileRules(
        files: [SourceFile],
        context: AnalysisContext
    ) async throws -> [Violation] {
        let crossFileRules = RuleEngine.defaultRules.filter {
            crossFileRuleIdentifiers.contains($0.id)
        }
        let crossFileEngine = try RuleEngine(rules: crossFileRules)
        return await crossFileEngine.analyze(files, in: context, configuration: configuration)
    }

    private func loadWorkspace(paths: [String]) async throws -> WorkspaceSnapshot {
        let urls = paths.map {
            URL(fileURLWithPath: $0, relativeTo: projectRoot).standardizedFileURL
        }
        let workspaceRoot = analysisWorkspaceRoot(for: urls)
        return try await WorkspaceLoader().load(
            paths: urls,
            projectRoot: workspaceRoot,
            configuration: configuration,
            authoritativeTarget: targetName,
            authoritativeRole: authoritativeSourceRole
        )
    }

    private func analysisWorkspaceRoot(for urls: [URL]) -> URL {
        let rootPath = projectRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let resolved = urls.map { $0.resolvingSymlinksInPath().standardizedFileURL }
        if resolved.allSatisfy({ $0.path == rootPath || $0.path.hasPrefix(rootPath + "/") }) {
            return projectRoot
        }
        let roots = resolved.map { url -> URL in
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
                ? url
                : url.deletingLastPathComponent()
        }
        guard var components = roots.first?.pathComponents else { return projectRoot }
        for root in roots.dropFirst() {
            let candidate = root.pathComponents
            components = Array(zip(components, candidate).prefix { $0 == $1 }.map(\.0))
        }
        return URL(fileURLWithPath: NSString.path(withComponents: components), isDirectory: true)
    }

    private func classificationWarnings(for sourceFiles: [SourceFile]) -> [String] {
        sourceFiles.compactMap { file in
            guard file.classification.source == .assumedProduction else { return nil }
            return "Assumed production role for unclassified source '\(file.path)'."
        }.sorted()
    }

    /// Filter violations using baseline
    private func filterWithBaseline(
        _ violations: [Violation],
        baseline: BaselineConfiguration,
        projectRoot: URL
    ) -> [Violation] {
        // Check if baseline has expired
        if baseline.isExpired {
            let expiryDescription = baseline.expires?.description ?? "unknown date"
            StrictSwiftLogger.warning("Baseline expired on \(expiryDescription)")
            return violations
        }

        let baselineIndex = ViolationBaselineIndex(baseline)

        // Filter out violations that are in the baseline
        return violations.filter { violation in
            !baselineIndex.contains(violation, projectRoot: projectRoot)
        }
    }

    private func deduplicatedAndSorted(_ violations: [Violation]) -> [Violation] {
        ViolationOrdering.deduplicated(violations)
    }

    // MARK: - Evidence Initialization

    private func validateRequiredCapabilities(in context: AnalysisContext) throws {
        let missing = configuration.requiredCapabilities.subtracting(context.capabilities)
        guard missing.isEmpty else {
            throw AnalysisCapabilityError.requiredCapabilitiesUnavailable(missing)
        }
    }

    private func initializeCompilerEvidence(
        context: AnalysisContext,
        sourceFiles: [SourceFile],
        ruleEngine: RuleEngine
    ) async throws {
        guard let configuredPath = configuration.compilerEvidence else { return }
        let evidenceURL = configuredPath.hasPrefix("/")
            ? URL(fileURLWithPath: configuredPath)
            : context.projectRoot.appendingPathComponent(configuredPath)
        let compilerRuleIds = Set(
            await ruleEngine.descriptors()
                .filter { $0.provenance == .compiler }
                .map(\.id)
        )
        let store = try CompilerEvidenceStore.load(
            from: evidenceURL,
            projectRoot: context.projectRoot,
            sourceFiles: sourceFiles,
            compilerRuleIds: compilerRuleIds,
            semanticBuildPath: configuration.semanticBuildPath.map { path in
                path.hasPrefix("/")
                    ? URL(fileURLWithPath: path)
                    : context.projectRoot.appendingPathComponent(path)
            }
        )
        context.setCompilerEvidence(store)

        var requiredRuleSources = await ruleEngine.applicableSourcesByRule(
            withProvenance: .compiler,
            sourceFiles: sourceFiles,
            configuration: configuration
        )
        if configuration.requiredCapabilities.contains(.compiler), requiredRuleSources.isEmpty {
            requiredRuleSources = Dictionary(uniqueKeysWithValues: compilerRuleIds.map {
                ($0, sourceFiles)
            })
        }
        context.promoteCompilerCapabilityIfFullyCovered(
            ruleSources: requiredRuleSources
        )
    }

    private func initializeProjectEvidence(
        context: AnalysisContext,
        sourceFiles: [SourceFile],
        ruleEngine: RuleEngine
    ) async throws {
        guard let configuredPath = configuration.projectEvidence else { return }
        let evidenceURL = configuredPath.hasPrefix("/")
            ? URL(fileURLWithPath: configuredPath)
            : context.projectRoot.appendingPathComponent(configuredPath)
        let projectRuleIds = Set(
            await ruleEngine.descriptors()
                .filter { $0.requiredCapabilities.contains(.projectEvidence) }
                .map(\.id)
        )
        let store = try ProjectEvidenceStore.load(
            from: evidenceURL,
            projectRoot: context.projectRoot,
            sourceFiles: sourceFiles,
            projectEvidenceRuleIds: projectRuleIds
        )
        context.setProjectEvidence(store)

        let projectGraphSources = await ruleEngine.applicableSourcesByRule(
            withProvenance: .projectGraph,
            sourceFiles: sourceFiles,
            configuration: configuration
        )
        var requiredRuleSources = projectGraphSources.filter {
            projectRuleIds.contains($0.key)
        }
        if configuration.requiredCapabilities.contains(.projectEvidence), requiredRuleSources.isEmpty {
            requiredRuleSources = Dictionary(uniqueKeysWithValues: projectRuleIds.map {
                ($0, sourceFiles)
            })
        }
        context.promoteProjectEvidenceCapabilityIfFullyCovered(
            ruleSources: requiredRuleSources
        )
    }

}

/// Errors related to semantic analysis
public enum SemanticAnalysisError: Error, LocalizedError {
    case strictModeUnsatisfied(String)

    public var errorDescription: String? {
        switch self {
        case .strictModeUnsatisfied(let message):
            return "Semantic analysis requirement not met: \(message)"
        }
    }
}

public enum AnalysisCapabilityError: Error, LocalizedError {
    case requiredCapabilitiesUnavailable(Set<AnalysisCapability>)

    public var errorDescription: String? {
        switch self {
        case .requiredCapabilitiesUnavailable(let capabilities):
            return "Required analysis capabilities unavailable: \(capabilities.map(\.rawValue).sorted().joined(separator: ", "))."
        }
    }
}

/// Result of incremental analysis with cache statistics
public struct IncrementalAnalysisResult: Sendable {
    /// All violations found
    public let violations: [Violation]
    /// Number of files retrieved from cache
    public let cachedFileCount: Int
    /// Number of files that were analyzed fresh
    public let analyzedFileCount: Int
    /// Cache hit rate (0.0 - 1.0)
    public let cacheHitRate: Double
    public let capabilities: Set<AnalysisCapability>
    public let skippedRules: [SkippedRule]
    public let analysisScope: AnalysisScope
    public let groups: [SourceRole: RoleAnalysisResult]
    public let classificationWarnings: [String]
    public let semanticStatus: SemanticExecutionStatus
    public let semanticStatuses: [SourceRole: SemanticExecutionStatus]

    public init(
        violations: [Violation],
        cachedFileCount: Int,
        analyzedFileCount: Int,
        cacheHitRate: Double,
        capabilities: Set<AnalysisCapability> = [.syntax, .projectGraph],
        skippedRules: [SkippedRule] = [],
        analysisScope: AnalysisScope = .production,
        groups: [SourceRole: RoleAnalysisResult] = [:],
        classificationWarnings: [String] = [],
        semanticStatus: SemanticExecutionStatus = .init(
            requestedMode: .off,
            effectiveMode: .off,
            configurationSource: "Default"
        ),
        semanticStatuses: [SourceRole: SemanticExecutionStatus] = [:]
    ) {
        self.violations = violations
        self.cachedFileCount = cachedFileCount
        self.analyzedFileCount = analyzedFileCount
        self.cacheHitRate = cacheHitRate
        self.capabilities = capabilities
        self.skippedRules = skippedRules
        self.analysisScope = analysisScope
        self.groups = groups
        self.classificationWarnings = classificationWarnings
        self.semanticStatus = semanticStatus
        self.semanticStatuses = semanticStatuses
    }

    public var totalFileCount: Int {
        cachedFileCount + analyzedFileCount
    }
}

public struct RoleAnalysisResult: Sendable {
    public let role: SourceRole
    public let violations: [Violation]
    public let capabilities: Set<AnalysisCapability>
    public let skippedRules: [SkippedRule]
    public let sourceCount: Int
    public let semanticStatus: SemanticExecutionStatus

    public init(
        role: SourceRole,
        violations: [Violation],
        capabilities: Set<AnalysisCapability>,
        skippedRules: [SkippedRule],
        sourceCount: Int,
        semanticStatus: SemanticExecutionStatus = .init(
            requestedMode: .off,
            effectiveMode: .off,
            configurationSource: "Default"
        )
    ) {
        self.role = role
        self.violations = violations
        self.capabilities = capabilities
        self.skippedRules = skippedRules
        self.sourceCount = sourceCount
        self.semanticStatus = semanticStatus
    }
}

public struct AnalyzerResult: Sendable {
    public let violations: [Violation]
    public let capabilities: Set<AnalysisCapability>
    public let skippedRules: [SkippedRule]
    public let analysisScope: AnalysisScope
    public let groups: [SourceRole: RoleAnalysisResult]
    public let classificationWarnings: [String]
    public let sourceCount: Int
    public let semanticStatus: SemanticExecutionStatus
    public let semanticStatuses: [SourceRole: SemanticExecutionStatus]

    public init(
        violations: [Violation],
        capabilities: Set<AnalysisCapability>,
        skippedRules: [SkippedRule],
        analysisScope: AnalysisScope = .production,
        groups: [SourceRole: RoleAnalysisResult] = [:],
        classificationWarnings: [String] = [],
        sourceCount: Int = 0,
        semanticStatus: SemanticExecutionStatus = .init(
            requestedMode: .off,
            effectiveMode: .off,
            configurationSource: "Default"
        ),
        semanticStatuses: [SourceRole: SemanticExecutionStatus] = [:]
    ) {
        self.violations = violations
        self.capabilities = capabilities
        self.skippedRules = skippedRules
        self.analysisScope = analysisScope
        self.groups = groups
        self.classificationWarnings = classificationWarnings
        self.sourceCount = sourceCount
        self.semanticStatus = semanticStatus
        self.semanticStatuses = semanticStatuses
    }
}

/// Extension for removing duplicates
private extension Array where Element: Hashable {
    func removingDuplicates() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
