import Foundation
import SwiftSyntax

/// Base protocol for all analysis rules
public protocol Rule: Sendable {
    /// Unique identifier for this rule
    var id: String { get }

    /// Human-readable name
    var name: String { get }

    /// Description of what this rule checks
    var description: String { get }

    /// Category of this rule
    var category: RuleCategory { get }

    /// Default severity for violations
    var defaultSeverity: DiagnosticSeverity { get }

    /// Whether this rule is enabled by default
    var enabledByDefault: Bool { get }

    /// Immutable v2 metadata used for gating, capability checks, and documentation.
    var descriptor: RuleDescriptor { get }

    /// Analyze a source file for violations
    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation]

    /// Check if a file should be analyzed by this rule
    func shouldAnalyze(_ sourceFile: SourceFile) -> Bool
}

/// Extension providing default implementation
public extension Rule {
    var defaultSeverity: DiagnosticSeverity { .warning }
    var enabledByDefault: Bool { true }
    var descriptor: RuleDescriptor { RuleCatalog.descriptor(for: self) }

    func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        // By default, analyze all .swift files
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Context information for analysis
/// SAFETY: @unchecked Sendable is safe because all mutable state (_sourceFiles, _globalGraph) is protected
/// by NSLock for thread-safe access. Consider migrating to actor in future versions.
public final class AnalysisContext: @unchecked Sendable {
    /// Configuration for the analysis
    public let configuration: Configuration
    /// Project root directory
    public let projectRoot: URL
    /// All source files being analyzed
    private var _sourceFiles: [URL: SourceFile] = [:]
    /// Lexicographically first source file, maintained incrementally so
    /// project-scoped rules can elect one owner without sorting the project
    /// once per file.
    private var _canonicalSourceFile: SourceFile?
    private let lock = NSLock()
    
    /// Lazily-built global reference graph for cross-file analysis
    /// Only built when first accessed by a graph-requiring rule
    private var _globalGraph: GlobalReferenceGraph?
    private let graphLock = NSLock()
    
    /// Semantic analysis configuration
    private var _semanticResolver: SemanticTypeResolver?
    private var _semanticModeResolved: SemanticModeResolver.ResolvedConfiguration?
    private var _semanticModeResolver: SemanticModeResolver?
    private var _semanticYAMLConfig: SemanticModeYAMLConfig?
    private var _semanticExecutionStatus = SemanticExecutionStatus(
        requestedMode: .off,
        effectiveMode: .off,
        configurationSource: "Default"
    )
    private let semanticLock = NSLock()
    
    /// Track reported cycles to avoid duplicate violations across files
    /// Key is a set of type names (order-independent) representing the cycle
    private var _reportedCycles: Set<Set<String>> = []
    private let cycleLock = NSLock()
    
    /// Annotation scope tracker for custom annotations
    /// Lazily built when first accessed
    private var _annotationTracker: AnnotationScopeTracker?
    private let annotationLock = NSLock()

    /// Capabilities available to this analysis run.
    private var _capabilities: Set<AnalysisCapability> = [.syntax, .projectGraph]
    /// Rules that deliberately abstained because their evidence requirements were unavailable.
    private var _skippedRules: [String: SkippedRule] = [:]
    private var _compilerEvidence: CompilerEvidenceStore?
    private var _projectEvidence: ProjectEvidenceStore?
    private let capabilityLock = NSLock()
    /// Shared parse-once recomposition plan for the two cohesion rules. The
    /// complete computation is serialized so concurrently scheduled
    /// project-scoped rules cannot duplicate the inventory pass.
    private var _recompositionPlan: RecompositionPlan?
    private var _recompositionPlanningFailed = false
    private let recompositionLock = NSLock()
    /// Shared immutable source-derived ownership projection used by the
    /// project-scoped ownership rules. Building it here preserves parse-once
    /// behavior and avoids one graph build per source file.
    private var _ownershipMemorySnapshot: OwnershipMemorySnapshot?
    private let ownershipMemoryLock = NSLock()

    public init(configuration: Configuration, projectRoot: URL) {
        self.configuration = configuration
        self.projectRoot = projectRoot
    }

    /// Analysis capabilities currently available to rules.
    public var capabilities: Set<AnalysisCapability> {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        return _capabilities
    }

    /// Add capabilities after semantic or index initialization succeeds.
    public func addCapabilities(_ capabilities: Set<AnalysisCapability>) {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        // External evidence capabilities are admitted only by validated full
        // coverage. Public callers cannot manufacture them by toggling a flag.
        _capabilities.formUnion(capabilities.subtracting([
            .compiler, .compilerOwnership, .runtimeMemory, .projectEvidence,
        ]))
    }

    /// Remove capabilities when a runtime service degrades after preflight.
    public func removeCapabilities(_ capabilities: Set<AnalysisCapability>) {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        _capabilities.subtract(capabilities)
    }

    /// Install source-hash-validated compiler evidence for this run.
    public func setCompilerEvidence(_ evidence: CompilerEvidenceStore) {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        _compilerEvidence = evidence
    }

    /// Install source/input-hash-validated Apple project evidence for this run.
    public func setProjectEvidence(_ evidence: ProjectEvidenceStore) {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        _projectEvidence = evidence
    }

    /// Promote the run-level compiler capability only when the installed
    /// evidence fully covers every required rule and source.
    @discardableResult
    public func promoteCompilerCapabilityIfFullyCovered(
        ruleIds: Set<String>,
        sourceFiles: [SourceFile]
    ) -> Bool {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        guard !ruleIds.isEmpty,
              _compilerEvidence?.fullyCovers(ruleIds: ruleIds, sourceFiles: sourceFiles) == true else {
            return false
        }
        _capabilities.insert(.compiler)
        return true
    }

    /// Promote project evidence only when every enabled project-evidence rule
    /// covers every applicable source and all target inputs validated.
    @discardableResult
    public func promoteProjectEvidenceCapabilityIfFullyCovered(
        ruleSources: [String: [SourceFile]]
    ) -> Bool {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        guard _projectEvidence?.fullyCovers(ruleSources: ruleSources) == true else {
            return false
        }
        _capabilities.insert(.projectEvidence)
        return true
    }

    /// Exact per-rule variant used when conditional configuration limits a
    /// compiler rule to a subset of the analyzed sources.
    @discardableResult
    public func promoteCompilerCapabilityIfFullyCovered(
        ruleSources: [String: [SourceFile]]
    ) -> Bool {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        guard _compilerEvidence?.fullyCovers(ruleSources: ruleSources) == true else {
            return false
        }
        _capabilities.insert(.compiler)
        return true
    }

    /// Missing capabilities for one rule and source. Compiler evidence is
    /// evaluated per rule/source so partial manifests cannot promote unrelated
    /// compiler rules.
    public func missingCapabilities(
        for descriptor: RuleDescriptor,
        sourceFile: SourceFile
    ) -> Set<AnalysisCapability> {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        var missing = descriptor.requiredCapabilities.subtracting(_capabilities)
        if missing.contains(.compiler),
           _compilerEvidence?.covers(ruleId: descriptor.id, sourceFile: sourceFile) == true {
            missing.remove(.compiler)
        }
        if missing.contains(.projectEvidence),
           _projectEvidence?.covers(ruleId: descriptor.id, sourceFile: sourceFile) == true {
            missing.remove(.projectEvidence)
        }
        return missing
    }

    /// Findings supplied by the validated compiler evidence store. Compiler
    /// rules never execute lexical implementations through RuleEngine.
    public func compilerViolations(
        for descriptor: RuleDescriptor,
        sourceFile: SourceFile,
        severity: DiagnosticSeverity
    ) -> [Violation] {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        return _compilerEvidence?.violations(
            ruleId: descriptor.id,
            sourceFile: sourceFile,
            category: descriptor.category,
            severity: severity
        ) ?? []
    }

    /// Findings supplied by a validated Apple project evidence store.
    public func projectEvidenceViolations(
        for descriptor: RuleDescriptor,
        sourceFile: SourceFile,
        severity: DiagnosticSeverity
    ) -> [Violation] {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        return _projectEvidence?.violations(
            ruleId: descriptor.id,
            sourceFile: sourceFile,
            category: descriptor.category,
            severity: severity,
            parameters: configuration.configuration(
                for: descriptor.id,
                file: sourceFile.url.path
            ).parameters
        ) ?? []
    }

    /// Record one capability-driven abstention. Duplicate per-file skips collapse by rule ID.
    public func recordSkippedRule(_ skippedRule: SkippedRule) {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        _skippedRules[skippedRule.ruleId] = skippedRule
    }

    /// Deterministically ordered capability-driven abstentions for this run.
    public var skippedRules: [SkippedRule] {
        capabilityLock.lock()
        defer { capabilityLock.unlock() }
        return _skippedRules.values.sorted { $0.ruleId < $1.ruleId }
    }

    /// Backwards-compatible initializer used by legacy tests/utilities that still pass source files & workspace.
    public convenience init(sourceFiles: [SourceFile], workspace: URL, configuration: Configuration) {
        self.init(configuration: configuration, projectRoot: workspace)
        sourceFiles.forEach { addSourceFile($0) }
    }

    /// Get or add a source file
    public func sourceFile(at url: URL) -> SourceFile? {
        lock.lock()
        defer { lock.unlock() }
        return _sourceFiles[url]
    }

    /// Add a source file to the context
    public func addSourceFile(_ sourceFile: SourceFile) {
        lock.lock()
        defer { lock.unlock() }
        _sourceFiles[sourceFile.url] = sourceFile
        if let canonicalSourceFile = _canonicalSourceFile {
            if sourceFile.url == canonicalSourceFile.url ||
                sourceFile.url.path < canonicalSourceFile.url.path {
                _canonicalSourceFile = sourceFile
            }
        } else {
            _canonicalSourceFile = sourceFile
        }
    }

    /// Stable owner used by rules that analyze a whole-project construct once.
    public var canonicalSourceFile: SourceFile? {
        lock.lock()
        defer { lock.unlock() }
        return _canonicalSourceFile
    }

    /// Get all source files
    public var allSourceFiles: [SourceFile] {
        lock.lock()
        defer { lock.unlock() }
        return _sourceFiles.values.sorted { $0.url.path < $1.url.path }
    }

    /// Source-derived ownership snapshot for advisory rules. Compiler and
    /// runtime capabilities are intentionally unavailable here; validated
    /// evidence enters through the dedicated inspect/review surfaces.
    public func ownershipMemorySnapshot() -> OwnershipMemorySnapshot {
        ownershipMemoryLock.lock()
        defer { ownershipMemoryLock.unlock() }
        if let snapshot = _ownershipMemorySnapshot { return snapshot }

        let files = allSourceFiles
        let identities = files.map { file in
            WorkspaceSourceIdentity(
                path: WorkspaceLoader.relativePath(file.url, from: projectRoot),
                sha256: file.contentSHA256,
                module: file.moduleName,
                target: file.targetName,
                sourceRole: file.sourceRole,
                classificationSource: file.classification.source
            )
        }.sorted { $0.path < $1.path }
        let sourceLines = identities.map { "\($0.path)|\($0.sha256)" }
        let topologyLines = identities.map {
            "\($0.path)|\($0.target ?? "")|\($0.module)|\($0.sourceRole.rawValue)|\($0.classificationSource.rawValue)"
        }
        let authoritativeTopology = identities.allSatisfy {
            $0.classificationSource == .authoritativeTarget ||
                $0.classificationSource == .swiftPackage
        }
        let capabilities = [
            WorkspaceCapabilityStatus(
                capability: .syntax,
                availability: .available,
                provenance: .syntax,
                authoritative: true,
                detail: "Every selected Swift source was parsed from exact SHA-256-bound bytes."
            ),
            WorkspaceCapabilityStatus(
                capability: .projectGraph,
                availability: authoritativeTopology ? .available : .degraded,
                provenance: .projectGraph,
                authoritative: authoritativeTopology,
                detail: authoritativeTopology
                    ? "Target topology is authoritative."
                    : "Some target topology is inferred."
            ),
            WorkspaceCapabilityStatus(
                capability: .semantic,
                availability: .unavailable,
                provenance: .semantic,
                authoritative: false,
                detail: "The advisory rule snapshot has no semantic identity overlay."
            ),
            WorkspaceCapabilityStatus(
                capability: .index,
                availability: .unavailable,
                provenance: .index,
                authoritative: false,
                detail: "The advisory rule snapshot has no compiler index."
            ),
            WorkspaceCapabilityStatus(
                capability: .compiler,
                availability: .unavailable,
                provenance: .compiler,
                authoritative: false,
                detail: "Compiler diagnostics are separate evidence."
            ),
            WorkspaceCapabilityStatus(
                capability: .compilerOwnership,
                availability: .unavailable,
                provenance: .compilerOwnership,
                authoritative: false,
                detail: "Compiler ownership facts are separate evidence."
            ),
            WorkspaceCapabilityStatus(
                capability: .runtimeMemory,
                availability: .unavailable,
                provenance: .runtimeMemory,
                authoritative: false,
                detail: "Runtime memory observations are separate evidence."
            ),
        ]
        let workspace = WorkspaceSnapshot(
            projectRoot: projectRoot,
            sourceFiles: files,
            sources: identities,
            capabilities: capabilities,
            sourceSnapshotSHA256: SHA256Digest.hexDigest(sourceLines.joined(separator: "\n")),
            topologySHA256: SHA256Digest.hexDigest(topologyLines.joined(separator: "\n")),
            index: SourceDocumentIndex(sourceFiles: files, projectRoot: projectRoot)
        )
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)
        _ownershipMemorySnapshot = snapshot
        return snapshot
    }

    /// Returns the shared read-only cohesion plan for this analysis run.
    public func recompositionPlan() -> RecompositionPlan? {
        recompositionLock.lock()
        defer { recompositionLock.unlock() }
        if let plan = _recompositionPlan { return plan }
        if _recompositionPlanningFailed { return nil }
        do {
            let sources = allSourceFiles
            capabilityLock.lock()
            let evidenceTargets = Dictionary(uniqueKeysWithValues: sources.compactMap {
                sourceFile -> (String, String)? in
                guard let target = _projectEvidence?.recompositionTargetName(
                    for: sourceFile
                ) else {
                    return nil
                }
                let root = projectRoot.standardizedFileURL.path
                let path = sourceFile.url.standardizedFileURL.path
                let relative = path.hasPrefix(root + "/")
                    ? String(path.dropFirst(root.count + 1))
                    : path
                return (relative, target)
            })
            capabilityLock.unlock()
            let plan = try RecompositionPlanner(
                projectRoot: projectRoot,
                configuration: configuration,
                projectEvidenceTargets: evidenceTargets
            ).makePlan(sourceFiles: sources)
            _recompositionPlan = plan
            return plan
        } catch {
            _recompositionPlanningFailed = true
            return nil
        }
    }
    
    /// Get or build the global reference graph for cross-file analysis
    /// The graph is lazily built on first access and cached for reuse
    public func globalGraph() -> GlobalReferenceGraph {
        graphLock.lock()
        defer { graphLock.unlock() }
        
        if let existing = _globalGraph {
            return existing
        }
        
        // Build the graph from all source files
        let files = allSourceFiles
        let graph = GlobalReferenceGraph()
        graph.build(from: files)
        _globalGraph = graph
        return graph
    }
    
    /// Get or build the annotation scope tracker
    /// The tracker is lazily built on first access and cached for reuse
    public func annotationTracker() -> AnnotationScopeTracker {
        annotationLock.lock()
        defer { annotationLock.unlock() }
        
        if let existing = _annotationTracker {
            return existing
        }
        
        // Build the tracker from all source files
        let files = allSourceFiles
        let tracker = AnnotationScopeTracker.analyze(files)
        _annotationTracker = tracker
        return tracker
    }
    
    // MARK: - Cycle Tracking
    
    /// Check if a cycle has already been reported and register it if not.
    /// Returns true if this is a new cycle that should be reported.
    /// Thread-safe for concurrent analysis.
    public func shouldReportCycle(withTypes types: Set<String>) -> Bool {
        cycleLock.lock()
        defer { cycleLock.unlock() }
        
        if _reportedCycles.contains(types) {
            return false
        }
        _reportedCycles.insert(types)
        return true
    }
    
    // MARK: - Semantic Analysis
    
    /// Set the semantic type resolver (called by Analyzer after initialization)
    public func setSemanticResolver(
        _ resolver: SemanticTypeResolver,
        config: SemanticModeResolver.ResolvedConfiguration,
        modeResolver: SemanticModeResolver? = nil,
        yamlConfig: SemanticModeYAMLConfig? = nil,
        executionStatus: SemanticExecutionStatus? = nil
    ) {
        semanticLock.lock()
        defer { semanticLock.unlock() }
        _semanticResolver = resolver
        _semanticModeResolved = config
        _semanticModeResolver = modeResolver
        _semanticYAMLConfig = yamlConfig
        _semanticExecutionStatus = executionStatus ?? SemanticExecutionStatus(
            requestedMode: config.requestedMode,
            effectiveMode: config.effectiveMode,
            configurationSource: config.modeSource.rawValue,
            degradationReason: config.degradation?.reason
        )

        if config.hasSemantic {
            addCapabilities([.semantic])
        }
        if config.effectiveMode == .full {
            addCapabilities([.index])
        }
    }

    public var semanticExecutionStatus: SemanticExecutionStatus {
        semanticLock.lock()
        defer { semanticLock.unlock() }
        return _semanticExecutionStatus
    }

    public func updateSemanticExecutionStatus(_ status: SemanticExecutionStatus) {
        semanticLock.lock()
        defer { semanticLock.unlock() }
        _semanticExecutionStatus = status
    }
    
    /// Get the semantic type resolver if available
    public var semanticResolver: SemanticTypeResolver? {
        semanticLock.lock()
        defer { semanticLock.unlock() }
        return _semanticResolver
    }
    
    /// Get the resolved semantic mode configuration
    public var semanticModeResolved: SemanticModeResolver.ResolvedConfiguration? {
        semanticLock.lock()
        defer { semanticLock.unlock() }
        return _semanticModeResolved
    }
    
    /// Get the resolved semantic mode configuration for a specific rule.
    /// This enables per-rule semantic mode overrides from configuration.
    /// Falls back to the global resolved configuration if no per-rule override exists.
    public func semanticModeForRule(_ ruleId: String) -> SemanticModeResolver.ResolvedConfiguration? {
        semanticLock.lock()
        defer { semanticLock.unlock() }
        
        // If we have a mode resolver and YAML config, resolve for this specific rule
        if let modeResolver = _semanticModeResolver, let yamlConfig = _semanticYAMLConfig {
            // Check if there's a per-rule override for this rule
            let hasOverride = yamlConfig.perRuleModes[ruleId] != nil || yamlConfig.perRuleStrict[ruleId] != nil
            
            if hasOverride {
                // Resolve with rule-specific configuration.
                // NOTE: We intentionally pass nil for cliMode/cliStrict here because:
                // 1. Per-rule YAML overrides are meant to override global settings for specific rules
                // 2. CLI settings apply globally and were already considered in the global resolution
                // 3. If we passed CLI mode here, it would always beat per-rule YAML due to priority
                return modeResolver.resolve(
                    cliMode: nil,
                    cliStrict: false,
                    ruleName: ruleId,
                    yamlConfig: yamlConfig
                )
            }
        }
        
        // Fall back to global resolved configuration
        return _semanticModeResolved
    }
    
    /// Whether semantic analysis is enabled (global check)
    public var hasSemanticAnalysis: Bool {
        semanticLock.lock()
        defer { semanticLock.unlock() }
        return _semanticModeResolved?.hasSemantic ?? false
    }
    
    /// Whether semantic analysis is enabled for a specific rule.
    /// This respects per-rule semantic mode overrides from configuration.
    public func hasSemanticAnalysis(forRule ruleId: String) -> Bool {
        if let resolved = semanticModeForRule(ruleId) {
            return resolved.hasSemantic
        }
        return hasSemanticAnalysis
    }

    /// Whether an advisory rule may spend additional SourceKit work refining
    /// syntax-derived evidence. Automatic selection keeps this optional work
    /// bounded; an explicit project or per-rule mode opts into the added cost.
    public func allowsAdvisorySemanticEnrichment(forRule ruleId: String) -> Bool {
        guard let resolved = semanticModeForRule(ruleId) else { return false }
        return resolved.hasSemantic && resolved.requestedMode != .auto
    }
    
    /// The effective semantic mode (global)
    public var effectiveSemanticMode: SemanticMode {
        semanticLock.lock()
        defer { semanticLock.unlock() }
        return _semanticModeResolved?.effectiveMode ?? .off
    }
    
    /// The effective semantic mode for a specific rule.
    /// This respects per-rule semantic mode overrides from configuration.
    public func effectiveSemanticMode(forRule ruleId: String) -> SemanticMode {
        if let resolved = semanticModeForRule(ruleId) {
            return resolved.effectiveMode
        }
        return effectiveSemanticMode
    }
    
    /// Check if strict mode is enabled for a specific rule.
    /// When strict mode is enabled and the requested semantic mode can't be satisfied,
    /// analysis should fail rather than silently degrading.
    public func isSemanticStrict(forRule ruleId: String) -> Bool {
        if let resolved = semanticModeForRule(ruleId) {
            return resolved.isStrict
        }
        semanticLock.lock()
        defer { semanticLock.unlock() }
        return _semanticModeResolved?.isStrict ?? false
    }

    /// Check if a path is included in the analysis
    public func isIncluded(_ path: String) -> Bool {
        let absolutePath = URL(fileURLWithPath: path).standardizedFileURL.path
        let rootPath = projectRoot.standardizedFileURL.path
        let relativePath: String
        if absolutePath == rootPath {
            relativePath = ""
        } else if absolutePath.hasPrefix(rootPath + "/") {
            relativePath = String(absolutePath.dropFirst(rootPath.count + 1))
        } else {
            relativePath = absolutePath
        }

        func matches(_ pattern: String) -> Bool {
            func matchesCandidate(_ candidate: String) -> Bool {
                // Profile and configuration scopes use a trailing slash to
                // name a directory subtree (for example `Sources/`). Keep
                // glob matching exact for all other patterns.
                if pattern.hasSuffix("/") {
                    let directory = String(pattern.dropLast())
                    return candidate == directory || candidate.hasPrefix(pattern)
                }
                return ConfiguredDependencyPolicy.matches(
                    pattern: pattern,
                    candidate: candidate
                )
            }

            return matchesCandidate(relativePath) ||
                (pattern.hasPrefix("/") && matchesCandidate(absolutePath))
        }

        // Apply include patterns
        if !configuration.include.isEmpty {
            let included = configuration.include.contains(where: matches)
            if !included {
                return false
            }
        }

        // Apply exclude patterns
        for pattern in configuration.exclude {
            if matches(pattern) {
                return false
            }
        }

        return true
    }
}
