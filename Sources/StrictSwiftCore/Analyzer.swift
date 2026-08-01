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
        let scope = configuration.advanced.scopeSettings.scope
        let roles: [SourceRole] = scope == .all
            ? [.production, .test]
            : [scope == .tests ? .test : .production]
        var groups: [SourceRole: RoleAnalysisResult] = [:]
        var warnings: Set<String> = []
        for role in roles {
            let result = try await analyzeDetailed(paths: paths, role: role)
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

    private func analyzeDetailed(paths: [String], role: SourceRole) async throws -> AnalyzerResult {
        // Programmatic callers receive the same schema-v2 contract enforcement
        // as YAML callers; an invalid configuration never reaches file IO.
        try configuration.validate()

        // Find all Swift files
        let selection = try selectSwiftFiles(in: paths, role: role)

        // Parse source files
        let sourceFiles = try await parseFiles(selection.files)

        // Analyze with rule engine
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)

        // Filter files based on include/exclude patterns BEFORE adding to context
        // This ensures cross-file rules (DeadCodeRule, graph-enhanced rules) only see included files
        let filteredFiles = sourceFiles.filter { file in
            context.isIncluded(file.path)
        }

        // Only add filtered files to context - this populates allSourceFiles and globalGraph
        for file in filteredFiles {
            context.addSourceFile(file)
        }
        
        // Initialize semantic and compiler-backed evidence if configured.
        try await initializeSemanticAnalysis(context: context)

        // Run analysis - use cached RuleEngine for performance
        let ruleEngine = try await ruleEngineCache.getOrCreate()
        try await initializeCompilerEvidence(
            context: context,
            sourceFiles: filteredFiles,
            ruleEngine: ruleEngine
        )
        try await initializeProjectEvidence(
            context: context,
            sourceFiles: filteredFiles,
            ruleEngine: ruleEngine
        )
        try validateRequiredCapabilities(in: context)
        await ruleEngine.recordCapabilityAbstentions(
            for: filteredFiles,
            in: context,
            configuration: configuration
        )
        let violations = await ruleEngine.analyze(filteredFiles, in: context, configuration: configuration)

        // Apply baseline filtering if configured
        let finalViolations: [Violation]
        if let baseline = configuration.baseline {
            finalViolations = filterWithBaseline(violations, baseline: baseline, projectRoot: projectRoot)
        } else {
            finalViolations = violations
        }
        let semanticStatus = try await finalizeSemanticAnalysis(context: context)

        return AnalyzerResult(
            violations: finalViolations,
            capabilities: context.capabilities,
            skippedRules: context.skippedRules,
            analysisScope: role == .test ? .tests : .production,
            groups: [:],
            classificationWarnings: selection.warnings,
            sourceCount: filteredFiles.count,
            semanticStatus: semanticStatus,
            semanticStatuses: [role: semanticStatus]
        )
    }
    
    /// Analyze with incremental caching support
    /// Returns violations and statistics about cache hits/misses
    public func analyzeIncremental(paths: [String]) async throws -> IncrementalAnalysisResult {
        let scope = configuration.advanced.scopeSettings.scope
        let roles: [SourceRole] = scope == .all
            ? [.production, .test]
            : [scope == .tests ? .test : .production]
        var roleResults: [SourceRole: RoleAnalysisResult] = [:]
        var warnings: Set<String> = []
        var cachedCount = 0
        var analyzedCount = 0
        for role in roles {
            let result = try await analyzeIncremental(paths: paths, role: role)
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
        paths: [String],
        role: SourceRole
    ) async throws -> IncrementalAnalysisResult {
        try configuration.validate()

        guard let cache = cache else {
            // Fall back to regular analysis if no cache
            let result = try await analyzeDetailed(paths: paths, role: role)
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
        
        // Find all Swift files
        let selection = try selectSwiftFiles(in: paths, role: role)
        
        // Parse source files
        let sourceFiles = try await parseFiles(selection.files)
        
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        
        // Filter files based on include/exclude patterns BEFORE adding to context
        // This ensures cross-file rules (DeadCodeRule, graph-enhanced rules) only see included files
        let filteredFiles = sourceFiles.filter { file in
            context.isIncluded(file.path)
        }
        
        // Only add filtered files to context - this populates allSourceFiles and globalGraph
        for file in filteredFiles {
            context.addSourceFile(file)
        }
        
        // Initialize semantic analysis if configured
        // This must happen before rule analysis so context.semanticResolver is available
        try await initializeSemanticAnalysis(context: context)

        let ruleEngine = try await ruleEngineCache.getOrCreate()
        try await initializeCompilerEvidence(
            context: context,
            sourceFiles: filteredFiles,
            ruleEngine: ruleEngine
        )
        try await initializeProjectEvidence(
            context: context,
            sourceFiles: filteredFiles,
            ruleEngine: ruleEngine
        )
        try validateRequiredCapabilities(in: context)
        await ruleEngine.recordCapabilityAbstentions(
            for: filteredFiles,
            in: context,
            configuration: configuration
        )
        
        // Separate files into cached and uncached
        var cachedViolations: [Violation] = []
        var filesToAnalyze: [SourceFile] = []
        
        // Build set of included file paths for filtering cached violations
        let includedPaths = Set(filteredFiles.map { $0.url.path })
        
        for file in filteredFiles {
            if let cached = await cache.getCachedResult(
                for: file.url,
                sourceRole: file.sourceRole,
                targetName: file.targetName
            ) {
                // Only include cached violations for files that are still included
                // This handles the case where include/exclude patterns changed
                let validViolations = cached.violations.filter { violation in
                    includedPaths.contains(violation.location.file.path)
                }
                cachedViolations.append(contentsOf: validViolations)
            } else {
                filesToAnalyze.append(file)
            }
        }
        
        // Analyze uncached files
        var newViolations: [Violation] = []
        if !filesToAnalyze.isEmpty {
            let fileLocalRules = RuleEngine.defaultRules.filter {
                !crossFileRuleIdentifiers.contains($0.id)
            }
            let fileLocalEngine = try RuleEngine(rules: fileLocalRules)
            newViolations = await fileLocalEngine.analyze(
                filesToAnalyze,
                in: context,
                configuration: configuration
            )
            
            // Cache the results per file
            for file in filesToAnalyze {
                let fileViolations = newViolations.filter { $0.location.file.path == file.url.path }
                await cache.cacheResult(
                    for: file.url,
                    violations: fileViolations,
                    sourceRole: file.sourceRole,
                    targetName: file.targetName
                )
            }
        }
        
        // Cross-file rules are not stored in per-file cache entries. Re-run
        // only that small rule subset against the full project so a fully
        // cached run cannot silently lose project-graph findings.
        let crossFileViolations = try await analyzeCrossFileRules(
            files: filteredFiles,
            context: context
        )
        let crossFileRuleIds = crossFileRuleIdentifiers
        cachedViolations.removeAll { crossFileRuleIds.contains($0.ruleId) }
        newViolations.append(contentsOf: crossFileViolations)
        
        let allViolations = deduplicatedAndSorted(cachedViolations + newViolations)
        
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
        await logSemanticStats(context: context)
        let semanticStatus = try await finalizeSemanticAnalysis(context: context)
        
        let totalFiles = filteredFiles.count
        let cachedFiles = totalFiles - filesToAnalyze.count
        let hitRate = totalFiles > 0 ? Double(cachedFiles) / Double(totalFiles) : 0.0
        
        return IncrementalAnalysisResult(
            violations: finalViolations,
            cachedFileCount: cachedFiles,
            analyzedFileCount: filesToAnalyze.count,
            cacheHitRate: hitRate,
            capabilities: context.capabilities,
            skippedRules: context.skippedRules,
            analysisScope: role == .test ? .tests : .production,
            classificationWarnings: selection.warnings,
            semanticStatus: semanticStatus,
            semanticStatuses: [role: semanticStatus]
        )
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

    /// Find all Swift files in the given paths
    private func findSwiftFiles(in paths: [String]) throws -> [URL] {
        var allFiles: [URL] = []

        for path in paths {
            let url = URL(fileURLWithPath: path)
            var isDirectory: ObjCBool = false

            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
                if isDirectory.boolValue {
                    // Recursively find Swift files
                    allFiles.append(contentsOf: try findSwiftFilesInDirectory(url))
                } else if url.pathExtension == "swift" {
                    allFiles.append(url)
                }
            }
        }

        return allFiles.removingDuplicates()
    }

    private struct ClassifiedSource: Sendable {
        let url: URL
        let classification: SourceClassification
    }

    private struct SourceSelection: Sendable {
        let files: [ClassifiedSource]
        let warnings: [String]
    }

    private func selectSwiftFiles(in paths: [String], role: SourceRole) throws -> SourceSelection {
        let urls = try findSwiftFiles(in: paths)
        let classifier = SourceRoleClassifier(
            projectRoot: projectRoot,
            mappings: configuration.advanced.scopeSettings.roleMappings,
            authoritativeRole: authoritativeSourceRole,
            targetName: targetName
        )
        let pathContext = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        var files: [ClassifiedSource] = []
        var warnings: Set<String> = []
        for url in urls {
            guard pathContext.isIncluded(url.path) else { continue }
            let classification = try classifier.classify(url)
            if classification.source == .assumedProduction {
                warnings.insert(
                    "Assumed production role for unclassified source '\(url.path)'."
                )
            }
            guard classification.role == role else { continue }
            files.append(ClassifiedSource(url: url, classification: classification))
        }
        return SourceSelection(
            files: files.sorted { $0.url.path < $1.url.path },
            warnings: warnings.sorted()
        )
    }

    /// Find all Swift files in a directory recursively
    private func findSwiftFilesInDirectory(_ directory: URL) throws -> [URL] {
        var files: [URL] = []

        let resourceKeys: [URLResourceKey] = [.isDirectoryKey, .nameKey]
        guard let directoryEnumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: resourceKeys
        ) else {
            return files
        }

        for case let fileURL as URL in directoryEnumerator {
            let resourceValues = try fileURL.resourceValues(forKeys: Set(resourceKeys))

            if resourceValues.isDirectory == true {
                // Skip .build and other hidden directories
                let name = resourceValues.name ?? ""
                if name.hasPrefix(".") || name == "build" || name == "DerivedData" {
                    directoryEnumerator.skipDescendants()
                }
            } else if fileURL.pathExtension == "swift" {
                files.append(fileURL)
            }
        }

        return files
    }

    /// Parse Swift files into SourceFile objects
    private func parseFiles(_ sources: [ClassifiedSource]) async throws -> [SourceFile] {
        return try await withThrowingTaskGroup(of: SourceFile.self, returning: [SourceFile].self) { group in
            let orderedSources = sources.sorted { $0.url.path < $1.url.path }
            let maximumConcurrency = max(1, configuration.maxJobs)
            var files: [SourceFile] = []
            var nextIndex = 0

            while nextIndex < orderedSources.count && nextIndex < maximumConcurrency {
                let source = orderedSources[nextIndex]
                group.addTask {
                    return try SourceFile(
                        url: source.url,
                        classification: source.classification
                    )
                }
                nextIndex += 1
            }

            while let file = try await group.next() {
                files.append(file)
                if nextIndex < orderedSources.count {
                    let source = orderedSources[nextIndex]
                    group.addTask {
                        return try SourceFile(
                            url: source.url,
                            classification: source.classification
                        )
                    }
                    nextIndex += 1
                }
            }

            return files.sorted { $0.url.path < $1.url.path }
        }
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

        // Create set of baseline fingerprints for fast lookup
        let baselineFingerprints = Set(baseline.violations)

        // Filter out violations that are in the baseline
        return violations.filter { violation in
            let fingerprint = ViolationFingerprint(violation: violation, projectRoot: projectRoot)
            return !baselineFingerprints.contains(fingerprint)
        }
    }

    private func deduplicatedAndSorted(_ violations: [Violation]) -> [Violation] {
        var seen = Set<String>()
        return violations
            .sorted { lhs, rhs in
                let left = (lhs.location.file.path, lhs.location.line, lhs.location.column, lhs.ruleId, lhs.message)
                let right = (rhs.location.file.path, rhs.location.line, rhs.location.column, rhs.ruleId, rhs.message)
                if left.0 != right.0 { return left.0 < right.0 }
                if left.1 != right.1 { return left.1 < right.1 }
                if left.2 != right.2 { return left.2 < right.2 }
                if left.3 != right.3 { return left.3 < right.3 }
                return left.4 < right.4
            }
            .filter { violation in
                let key = "\(violation.ruleId)|\(violation.location.file.path)|\(violation.location.line)|\(violation.location.column)|\(violation.message)"
                return seen.insert(key).inserted
            }
    }
    
    // MARK: - Semantic Analysis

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
            compilerRuleIds: compilerRuleIds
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
    
    /// Initialize semantic analysis based on configuration
    private func initializeSemanticAnalysis(context: AnalysisContext) async throws {
        let projectRoot = context.projectRoot
        
        // Detect semantic capabilities
        let detector = SemanticCapabilityDetector(projectRoot: projectRoot)
        let capabilities = detector.detect()
        
        // Resolve semantic mode from layered configuration
        let resolver = SemanticModeResolver(capabilities: capabilities, projectRoot: projectRoot)
        let yamlConfig = SemanticModeYAMLConfig.from(configuration)
        
        // Parse CLI mode - already in configuration
        let resolved = resolver.resolve(
            cliMode: configuration.semanticMode,
            cliStrict: configuration.semanticStrict ?? false,
            yamlConfig: yamlConfig
        )
        
        // IMPORTANT: Compute the maximum mode required across ALL rules.
        // Even if global mode is .off, per-rule overrides may request .hybrid or .full.
        // The resolver must be created with a mode capable of satisfying the maximum need.
        // This also checks per-rule strict requirements and throws if any cannot be satisfied.
        let effectiveModeForResolver = try computeMaxRequiredMode(
            globalResolved: resolved,
            yamlConfig: yamlConfig,
            capabilities: capabilities
        )
        
        // Log resolution for debugging
        resolved.logResolution()
        if effectiveModeForResolver != resolved.effectiveMode {
            StrictSwiftLogger.info(
                "Semantic resolver created with '\(effectiveModeForResolver.displayName)' mode " +
                "(elevated from '\(resolved.effectiveMode.displayName)' due to per-rule overrides)"
            )
        }
        
        // Check strict mode requirements
        if let error = resolved.checkStrictRequirements() {
            throw SemanticAnalysisError.strictModeUnsatisfied(error)
        }
        
        // Create semantic resolver if ANY mode requires semantic analysis (global or per-rule)
        // The resolver is created with the maximum required mode so it can satisfy all rules
        let needsSemantic = effectiveModeForResolver != .off && effectiveModeForResolver != .auto
        
        if needsSemantic {
            // Create a resolved config with the elevated mode for the resolver
            let resolverConfig = SemanticModeResolver.ResolvedConfiguration(
                effectiveMode: effectiveModeForResolver,
                isStrict: resolved.isStrict,
                modeSource: resolved.modeSource,
                degradation: resolved.degradation,
                checkedSources: resolved.checkedSources,
                requestedMode: resolved.requestedMode
            )

            let semanticResolver: SemanticTypeResolver
            do {
                let isAuto = resolved.requestedMode == .auto ||
                    resolved.modeSource == .autoDetected
                semanticResolver = try await SemanticTypeResolver.create(
                    config: resolverConfig,
                    capabilities: capabilities,
                    projectRoot: projectRoot,
                    sourceFiles: context.allSourceFiles,
                    totalBudget: isAuto ? 1.0 : nil
                )
            } catch {
                let reason = "SourceKit preflight failed: \(String(describing: error))"
                let semanticRequired = !configuration.requiredCapabilities
                    .intersection([.semantic, .index])
                    .isEmpty
                let hasStrictRule = yamlConfig?.perRuleStrict.values.contains(true) == true
                if resolved.isStrict || hasStrictRule || semanticRequired {
                    throw SemanticAnalysisError.strictModeUnsatisfied(reason)
                }

                StrictSwiftLogger.warning(
                    "Semantic mode degraded from '\(resolved.requestedMode.rawValue)' " +
                    "to 'off': \(reason)"
                )
                let degraded = SemanticModeResolver.ResolvedConfiguration(
                    effectiveMode: .off,
                    isStrict: false,
                    modeSource: resolved.modeSource,
                    degradation: .init(
                        requestedMode: resolved.requestedMode,
                        actualMode: .off,
                        reason: reason
                    ),
                    checkedSources: resolved.checkedSources,
                    requestedMode: resolved.requestedMode
                )
                let status = SemanticExecutionStatus(
                    requestedMode: resolved.requestedMode,
                    effectiveMode: .off,
                    configurationSource: resolved.modeSource.rawValue,
                    degradationReason: reason
                )
                context.setSemanticResolver(
                    SemanticTypeResolver(
                        mode: .off,
                        sourceKitClient: nil,
                        projectRoot: projectRoot
                    ),
                    config: degraded,
                    executionStatus: status
                )
                return
            }

            if let degradation = resolved.degradation {
                StrictSwiftLogger.warning(
                    "Semantic mode degraded from '\(degradation.requestedMode.rawValue)' " +
                    "to '\(degradation.actualMode.rawValue)': \(degradation.reason)"
                )
            }
            let executionStatus = SemanticExecutionStatus(
                requestedMode: resolved.requestedMode,
                effectiveMode: effectiveModeForResolver,
                configurationSource: resolved.modeSource.rawValue,
                degradationReason: resolved.degradation?.reason
            )
            
            context.setSemanticResolver(
                semanticResolver,
                config: resolved,  // Store the original global resolved config for reporting
                modeResolver: resolver,
                yamlConfig: yamlConfig,
                executionStatus: executionStatus
            )
            context.addCapabilities([.semantic])
            if effectiveModeForResolver == .full {
                context.addCapabilities([.index])
            }
            
            // Enhance global graph with semantic info if resolver supports full mode
            if effectiveModeForResolver == .full {
                let graph = context.globalGraph()
                let files = context.allSourceFiles
                let result = await graph.enhanceWithSemantics(using: semanticResolver, for: files)
                
                // Get resolver stats after enhancement
                let stats = await semanticResolver.getStatistics()
                
                StrictSwiftLogger.info(
                    "Semantic enhancement [\(effectiveModeForResolver.displayName)]: " +
                    "\(result.newlyResolved) resolved via SourceKit, " +
                    "\(result.edgesAdded) edges added, " +
                    "\(stats.sourceKitQueries) queries made"
                )
            } else if effectiveModeForResolver == .hybrid {
                // In hybrid mode, log that we're ready for on-demand queries
                StrictSwiftLogger.info(
                    "Semantic analysis [Hybrid]: SourceKit enabled for ambiguous references"
                )
            }
        } else {
            if let degradation = resolved.degradation {
                StrictSwiftLogger.warning(
                    "Semantic mode degraded from '\(degradation.requestedMode.rawValue)' " +
                    "to '\(degradation.actualMode.rawValue)': \(degradation.reason)"
                )
            }
            let executionStatus = SemanticExecutionStatus(
                requestedMode: resolved.requestedMode,
                effectiveMode: .off,
                configurationSource: resolved.modeSource.rawValue,
                degradationReason: resolved.degradation?.reason
            )
            // Set resolved config even in off mode for consistency
            context.setSemanticResolver(
                SemanticTypeResolver(mode: .off, sourceKitClient: nil, projectRoot: projectRoot),
                config: resolved,
                modeResolver: resolver,
                yamlConfig: yamlConfig,
                executionStatus: executionStatus
            )
        }
    }

    /// Capture runtime circuit-breaker or budget degradation after rule
    /// execution. Required semantic runs cannot silently finish syntactically.
    private func finalizeSemanticAnalysis(
        context: AnalysisContext
    ) async throws -> SemanticExecutionStatus {
        var status = context.semanticExecutionStatus
        if let resolver = context.semanticResolver,
           let reason = await resolver.runtimeStatusReason(),
           status.effectiveMode != .off {
            let strict = context.semanticModeResolved?.isStrict == true
            status = SemanticExecutionStatus(
                requestedMode: status.requestedMode,
                effectiveMode: .off,
                configurationSource: status.configurationSource,
                degradationReason: reason
            )
            context.updateSemanticExecutionStatus(status)
            context.removeCapabilities([.semantic, .index])
            StrictSwiftLogger.warning(
                "Semantic analysis degraded to 'off' during execution: \(reason)"
            )
            if strict {
                throw SemanticAnalysisError.strictModeUnsatisfied(reason)
            }
        }

        let requiredSemantic = configuration.requiredCapabilities
            .intersection([.semantic, .index])
        if !requiredSemantic.isEmpty && status.effectiveMode == .off {
            throw AnalysisCapabilityError.requiredCapabilitiesUnavailable(requiredSemantic)
        }
        return status
    }
    
    /// Compute the maximum semantic mode required across global config and all per-rule overrides.
    /// This ensures the SemanticTypeResolver is created with sufficient capability to satisfy
    /// any rule that requests a higher mode via per-rule configuration.
    /// - Returns: The effective mode for the resolver, after applying capability constraints
    /// - Throws: SemanticAnalysisError if a per-rule strict override cannot be satisfied
    private func computeMaxRequiredMode(
        globalResolved: SemanticModeResolver.ResolvedConfiguration,
        yamlConfig: SemanticModeYAMLConfig?,
        capabilities: SemanticCapabilities
    ) throws -> SemanticMode {
        var maxMode = globalResolved.effectiveMode
        
        // Check all per-rule mode overrides
        if let perRuleModes = yamlConfig?.perRuleModes {
            for (_, mode) in perRuleModes {
                maxMode = higherSemanticMode(maxMode, mode)
            }
        }
        
        // Calculate what mode we can actually provide after capability constraints
        var effectiveMode = maxMode
        
        if maxMode.requiresSourceKit && !capabilities.sourceKitAvailable {
            // Degrade to off (no SourceKit available)
            effectiveMode = .off
        } else if maxMode == .full && !capabilities.buildArtifactsExist {
            // Full mode requires build artifacts; degrade to hybrid if possible
            if capabilities.sourceKitAvailable {
                effectiveMode = .hybrid
            } else {
                effectiveMode = .off
            }
        } else if maxMode == .auto {
            effectiveMode = capabilities.bestAvailableMode
        }
        
        // CRITICAL: Check if any per-rule STRICT overrides cannot be satisfied
        // This is what makes perRuleSemanticStrict actually work
        try checkPerRuleStrictRequirements(
            globalResolved: globalResolved,
            yamlConfig: yamlConfig,
            effectiveMode: effectiveMode,
            capabilities: capabilities
        )
        
        return effectiveMode
    }
    
    /// Check if any per-rule strict requirements cannot be satisfied.
    /// Throws an error if a rule has semantic-strict enabled but its requested mode can't be provided.
    ///
    /// IMPORTANT: When a rule has `perRuleSemanticStrict: true` but no explicit `perRuleSemanticModes`,
    /// we must use the ORIGINAL requested mode (before capability degradation), not the degraded effective mode.
    /// This ensures that a config like:
    /// ```yaml
    /// semanticMode: full
    /// perRuleSemanticStrict:
    ///   dead-code: true
    /// ```
    /// will properly fail if SourceKit is unavailable, rather than silently degrading.
    private func checkPerRuleStrictRequirements(
        globalResolved: SemanticModeResolver.ResolvedConfiguration,
        yamlConfig: SemanticModeYAMLConfig?,
        effectiveMode: SemanticMode,
        capabilities: SemanticCapabilities
    ) throws {
        guard let yamlConfig = yamlConfig else { return }
        
        // Determine the original requested mode (before any capability degradation).
        // Priority: degradation.requestedMode (if degraded) > projectMode from YAML > CLI mode that resolved
        let originalRequestedMode: SemanticMode = {
            // If degradation occurred, use what was originally requested
            if let degradation = globalResolved.degradation {
                return degradation.requestedMode
            }
            // Otherwise use project mode from YAML if set
            if let projectMode = yamlConfig.projectMode {
                return projectMode
            }
            // Fall back to the effective mode (no degradation occurred)
            return globalResolved.effectiveMode
        }()
        
        // For each rule with strict=true, verify its mode can be satisfied
        for (ruleId, isStrict) in yamlConfig.perRuleStrict where isStrict {
            // Get the mode requested for this rule:
            // - If per-rule mode is explicitly set, use that
            // - Otherwise, inherit the original global requested mode (NOT the degraded effectiveMode)
            let requestedMode = yamlConfig.perRuleModes[ruleId] ?? originalRequestedMode
            
            // Check if the requested mode can be satisfied given current capabilities
            let canSatisfy = canSatisfyMode(requestedMode, effectiveMode: effectiveMode, capabilities: capabilities)
            
            if !canSatisfy {
                let reason: String
                if requestedMode == .full && !capabilities.buildArtifactsExist {
                    reason = "Full semantic mode requires build artifacts (run 'swift build' first)"
                } else if requestedMode.requiresSourceKit && !capabilities.sourceKitAvailable {
                    reason = "Mode '\(requestedMode.rawValue)' requires SourceKit which is not available"
                } else {
                    reason = "Cannot satisfy semantic mode '\(requestedMode.rawValue)' for rule '\(ruleId)'"
                }
                
                throw SemanticAnalysisError.strictModeUnsatisfied(
                    "Per-rule strict requirement failed for '\(ruleId)': \(reason). " +
                    "Either satisfy the requirement or remove 'perRuleSemanticStrict.\(ruleId): true' from configuration."
                )
            }
        }
    }
    
    /// Check if a requested mode can be satisfied given the effective mode and capabilities
    private func canSatisfyMode(
        _ requested: SemanticMode,
        effectiveMode: SemanticMode,
        capabilities: SemanticCapabilities
    ) -> Bool {
        switch requested {
        case .off, .auto:
            // These can always be satisfied
            return true
        case .hybrid:
            // Hybrid needs SourceKit and effective mode >= hybrid
            return capabilities.sourceKitAvailable && 
                   (effectiveMode == .hybrid || effectiveMode == .full)
        case .full:
            // Full needs SourceKit + build artifacts and effective mode == full
            return capabilities.sourceKitAvailable && 
                   capabilities.buildArtifactsExist && 
                   effectiveMode == .full
        }
    }
    
    /// Returns the "higher" of two semantic modes based on capability requirements.
    /// full > hybrid > off (auto resolves to best available)
    private func higherSemanticMode(_ a: SemanticMode, _ b: SemanticMode) -> SemanticMode {
        func modeRank(_ mode: SemanticMode) -> Int {
            switch mode {
            case .off: return 0
            case .auto: return 1  // auto could resolve to anything, treat as hybrid-ish
            case .hybrid: return 2
            case .full: return 3
            }
        }
        return modeRank(a) >= modeRank(b) ? a : b
    }
    
    /// Log semantic resolution statistics
    private func logSemanticStats(context: AnalysisContext) async {
        guard let resolver = context.semanticResolver,
              let modeConfig = context.semanticModeResolved else {
            return
        }
        
        let stats = await resolver.getStatistics()
        
        // Only log if any semantic work was done
        if stats.totalReferences > 0 || stats.sourceKitQueries > 0 {
            let mode = modeConfig.effectiveMode
            let sourceKitUsed = stats.resolvedFromSourceKit > 0 || stats.sourceKitQueries > 0
            
            StrictSwiftLogger.info(
                "Semantic analysis [\(mode.displayName)]: " +
                "\(stats.totalReferences) refs, " +
                "\(stats.resolvedFromSourceKit) via SourceKit, " +
                "\(stats.resolvedFromAnnotation) from syntax, " +
                "\(stats.sourceKitQueries) queries"
            )
            
            if sourceKitUsed {
                StrictSwiftLogger.debug(
                    "SourceKit usage: \(stats.sourceKitQueries) queries, " +
                    "\(stats.cacheHits) cache hits (\(String(format: "%.1f", stats.cacheHitRate * 100))%)"
                )
            }
        }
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
