import ArgumentParser
import Foundation
import SwiftAssistCore

/// Analyze Swift source files for safety violations
struct CheckCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "Analyze Swift source files for safety violations"
    )

    @Argument(help: "The directory or files to analyze")
    var paths: [String] = ["Sources/", "Tests/"]

    @OptionGroup
    var analysisScopeOptions: AnalysisScopeCLIOptions

    @Option(name: .long, help: "Target name associated with --source-role")
    var targetName: String?

    @Option(name: .long, help: "Configuration profile to use")
    var profile: String?

    @Option(name: .long, help: "Path to configuration file")
    var config: String?

    @Option(name: .long, help: "Output format (human|json|agent|sarif|xcode)")
    var format: String = "human"

    @Option(name: .long, help: "Path to baseline file")
    var baseline: String?

    @Option(name: .long, help: "Also write the rendered report to this path")
    var output: String?

    @Option(name: .long, help: "Write a completion stamp for build-tool plugin incrementality")
    var stamp: String?

    @Option(name: .long, help: "Fail on errors")
    var failOnError: Bool = true
    
    @Flag(name: .long, help: "Disable incremental analysis caching (caching is enabled by default)")
    var noCache: Bool = false
    
    @Flag(name: .long, help: "Clear the analysis cache before running")
    var clearCache: Bool = false
    
    @Flag(name: .long, help: "Show cache statistics after analysis")
    var cacheStats: Bool = false
    
    // Agent mode options
    @Option(name: .long, help: "Number of source context lines to include (agent format only)")
    var contextLines: Int = 0
    
    @Option(name: .long, help: "Minimum severity to report (error|warning|info|hint)")
    var minSeverity: String?
    
    // Semantic analysis options
    @Option(name: .long, help: "Semantic analysis mode (off|hybrid|full|auto). Default: auto")
    var semantic: String?
    
    @Flag(name: .long, help: "Fail if requested semantic mode is unavailable")
    var semanticStrict: Bool = false

    @Option(name: .long, help: "Comma-separated capabilities required for this run (syntax,semantic,compiler,index,project-graph,project-evidence)")
    var requireCapabilities: String?

    @Option(name: .long, help: "Path to a schema-v2 compiler evidence manifest")
    var compilerEvidence: String?

    @Option(name: .long, help: "Path to a schema-v2 Apple project evidence manifest")
    var projectEvidence: String?
    
    // Learning options
    @Flag(name: .long, help: "Enable learning system to improve accuracy based on feedback")
    var learning: Bool = false
    
    @Flag(name: .long, help: "Disable violation cache (.swiftassist-last-run.json). Use for privacy or to avoid storing file paths/messages.")
    var noViolationCache: Bool = false
    
    // Debug options
    @Flag(name: .long, help: "Enable verbose logging including SourceKit debug info")
    var verbose: Bool = false
    
    // Git-aware incremental analysis
    @Flag(name: .long, help: "Only analyze files changed in git (relative to --base)")
    var onlyChanged: Bool = false
    
    @Option(name: .long, help: "Base git ref for --only-changed (default: origin/main)")
    var base: String = "origin/main"

    func run() async throws {
        let resolvedScopeOptions = try analysisScopeOptions.resolve()
        try validateCLIOptions()
        if verbose {
            StrictSwiftLogger.enableVerbose()
        }

        let projectRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let effectiveConfiguration = try loadEffectiveConfiguration(
            projectRoot: projectRoot,
            scopeOptions: resolvedScopeOptions
        )
        let analysisCache = try await makeAnalysisCache(
            projectRoot: projectRoot,
            configuration: effectiveConfiguration
        )
        guard let pathSelection = try selectPaths() else { return }

        let analysis = try await analyze(
            paths: pathSelection.paths,
            projectRoot: projectRoot,
            configuration: effectiveConfiguration,
            cache: analysisCache,
            scopeOptions: resolvedScopeOptions
        )
        let severityFilter = parsedMinimumSeverity()
        let violationsToReport = filteredViolations(
            analysis.violations,
            minimumSeverity: severityFilter
        )
        let metadata = AnalysisMetadata(
            semanticStatus: analysis.semanticStatus,
            semanticStatuses: analysis.semanticStatuses,
            capabilities: analysis.capabilities,
            skippedRules: analysis.skippedRules,
            analysisScope: analysis.analysisScope,
            sourceCounts: analysis.sourceCounts,
            classificationWarnings: analysis.classificationWarnings
        )
        let report = try generateReport(
            violations: violationsToReport,
            metadata: metadata,
            warnings: pathSelection.warnings,
            minimumSeverity: severityFilter
        )
        try emit(report: report)
        printOptionalStatistics(analysis)
        try enforceExitPolicy(for: violationsToReport)
        printHumanSummary(for: violationsToReport)
        try writeCompletionStamp()
    }

    private func validateCLIOptions() throws {
        guard ["human", "json", "agent", "sarif", "xcode"].contains(format.lowercased()) else {
            throw ValidationError("Unknown format '\(format)'. Expected human, json, agent, sarif, or xcode.")
        }
        if let minSeverity,
           !["error", "warning", "info", "hint"].contains(minSeverity.lowercased()) {
            throw ValidationError("Unknown minimum severity '\(minSeverity)'. Expected error, warning, info, or hint.")
        }
    }

    private func loadEffectiveConfiguration(
        projectRoot: URL,
        scopeOptions: ResolvedAnalysisScopeCLIOptions
    ) throws -> Configuration {
        let profileEnum: Profile
        if let profile {
            guard let parsed = Profile(rawValue: profile) else {
                throw ValidationError("Unknown profile '\(profile)'. Expected: \(Profile.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            profileEnum = parsed
        } else {
            profileEnum = .standard
        }
        
        // Use explicit config path if provided, otherwise auto-discover from workspace
        let configURL: URL?
        if let configPath = config {
            configURL = URL(fileURLWithPath: configPath)
        } else {
            configURL = Configuration.discover(in: projectRoot)
            if let url = configURL {
                StrictSwiftLogger.info("Using configuration from \(url.path)")
            }
        }
        let baselineURL = baseline.map { URL(fileURLWithPath: $0) }

        // Apply any config file overrides and include baseline
        let finalConfiguration = try Configuration.load(
            from: configURL,
            profile: profileEnum,
            overrideProfile: profile != nil
        )

        // Load baseline from CLI flag if provided, otherwise use baseline from config file
        var baselineConfig: BaselineConfiguration?
        if let baselineURL = baselineURL,
           FileManager.default.fileExists(atPath: baselineURL.path) {
            // CLI flag overrides config file baseline
            baselineConfig = try BaselineConfiguration.load(from: baselineURL)
        } else if finalConfiguration.baseline != nil {
            // Use baseline from config file if no CLI flag provided
            baselineConfig = finalConfiguration.baseline
        }

        // Parse semantic mode from CLI
        let cliSemanticMode: SemanticMode?
        if let semantic {
            guard let parsed = SemanticMode(rawValue: semantic.lowercased()) else {
                throw ValidationError("Unknown semantic mode '\(semantic)'. Expected off, hybrid, full, or auto.")
            }
            cliSemanticMode = parsed
        } else {
            cliSemanticMode = nil
        }
        
        let cliRequiredCapabilities = try parseRequiredCapabilities(requireCapabilities)
        let requiredCapabilities = finalConfiguration.requiredCapabilities.union(cliRequiredCapabilities)
        let requiredSemanticMode: SemanticMode? = requiredCapabilities.contains(.index)
            ? .full
            : (requiredCapabilities.contains(.semantic) ? .hybrid : nil)

        return Configuration(
            schema: finalConfiguration.schema,
            profile: finalConfiguration.profile,
            rules: finalConfiguration.rules,
            baseline: baselineConfig,
            include: finalConfiguration.include,
            exclude: finalConfiguration.exclude,
            maxJobs: finalConfiguration.maxJobs,
            advanced: finalConfiguration.advanced,
            useEnhancedRules: finalConfiguration.useEnhancedRules,
            semanticMode: cliSemanticMode ?? requiredSemanticMode ?? finalConfiguration.semanticMode,
            semanticStrict: semanticStrict || requiredSemanticMode != nil ? true : finalConfiguration.semanticStrict,
            perRuleSemanticModes: finalConfiguration.perRuleSemanticModes,
            perRuleSemanticStrict: finalConfiguration.perRuleSemanticStrict,
            requiredCapabilities: requiredCapabilities,
            compilerEvidence: compilerEvidence ?? finalConfiguration.compilerEvidence,
            projectEvidence: projectEvidence ?? finalConfiguration.projectEvidence,
            recomposition: finalConfiguration.recomposition
        ).withAnalysisScope(
            scopeOptions.scope,
            testPolicy: scopeOptions.testPolicy
        )
    }

    private func makeAnalysisCache(
        projectRoot: URL,
        configuration: Configuration
    ) async throws -> AnalysisCache? {
        guard !noCache else { return nil }
        let cache = AnalysisCache(
            projectRoot: projectRoot,
            configuration: configuration,
            enabled: true
        )
        if clearCache {
            try await cache.clear()
            print("🗑️  Cache cleared")
        }
        return cache
    }

    private func selectPaths() throws -> PathSelection? {
        guard onlyChanged else { return PathSelection(paths: paths, warnings: []) }
        switch try getChangedSwiftFiles(base: base) {
        case .success(let changedFiles) where changedFiles.isEmpty:
            try emitEmptyChangedFilesReport()
            return nil
        case .success(let changedFiles):
            if format.lowercased() == "human" {
                print("📝 Analyzing \(changedFiles.count) changed file(s) since \(base)")
            }
            return PathSelection(paths: changedFiles, warnings: [])
        case .failure(let error):
            let warning = "--only-changed ignored: \(error). Analyzing all paths."
            if let data = "warning: \(warning)\n".data(using: .utf8) {
                FileHandle.standardError.write(data)
            }
            return PathSelection(paths: paths, warnings: [warning])
        }
    }

    private func emitEmptyChangedFilesReport() throws {
        let emptyViolations: [Violation] = []
        let report: String
        switch format.lowercased() {
        case "json":
            report = try JSONReporter().generateReport(emptyViolations)
        case "agent":
            let options = AgentReporterOptions(contextLines: contextLines, includeFixes: true, minSeverity: nil)
            report = try AgentReporter(options: options).generateReport(emptyViolations)
        case "sarif":
            report = try SARIFReporter().generateReport(emptyViolations)
        case "xcode":
            report = "\n"
        default:
            print("✅ No Swift files changed since \(base)")
            return
        }
        print(report, terminator: "")
    }

    private func analyze(
        paths: [String],
        projectRoot: URL,
        configuration: Configuration,
        cache: AnalysisCache?,
        scopeOptions: ResolvedAnalysisScopeCLIOptions
    ) async throws -> CommandAnalysisResult {
        if learning {
            let runner = AnalysisRunner(
                configuration: configuration,
                cache: cache,
                learning: LearningSystem(projectRoot: projectRoot),
                projectRoot: projectRoot,
                sourceRole: scopeOptions.sourceRole,
                targetName: targetName
            )
            let result = try await runner.analyze(paths: paths)
            if noViolationCache {
                await ViolationCache.shared.clear()
            }
            return CommandAnalysisResult(
                violations: result.violations,
                capabilities: result.capabilities,
                skippedRules: result.skippedRules,
                cacheHitRate: result.cacheStats?.hitRate ?? 0,
                cachedFileCount: result.cacheStats?.cachedFiles ?? 0,
                analyzedFileCount: result.cacheStats?.analyzedFiles ?? 0,
                learningStats: result.learningStats,
                suppressedCount: result.suppressedCount,
                analysisScope: result.analysisScope,
                sourceCounts: result.groups.mapValues(\.sourceCount),
                classificationWarnings: result.classificationWarnings,
                semanticStatus: result.semanticStatus,
                semanticStatuses: result.semanticStatuses
            )
        }

        let analyzer = Analyzer(
            configuration: configuration,
            cache: cache,
            projectRoot: projectRoot,
            sourceRole: scopeOptions.sourceRole,
            targetName: targetName
        )
        let result: CommandAnalysisResult
        if noCache {
            let detailed = try await analyzer.analyzeDetailed(paths: paths)
            result = CommandAnalysisResult(
                violations: detailed.violations,
                capabilities: detailed.capabilities,
                skippedRules: detailed.skippedRules,
                analysisScope: detailed.analysisScope,
                sourceCounts: detailed.groups.mapValues(\.sourceCount),
                classificationWarnings: detailed.classificationWarnings,
                semanticStatus: detailed.semanticStatus,
                semanticStatuses: detailed.semanticStatuses
            )
        } else {
            let incremental = try await analyzer.analyzeIncremental(paths: paths)
            result = CommandAnalysisResult(
                violations: incremental.violations,
                capabilities: incremental.capabilities,
                skippedRules: incremental.skippedRules,
                cacheHitRate: incremental.cacheHitRate,
                cachedFileCount: incremental.cachedFileCount,
                analyzedFileCount: incremental.analyzedFileCount
                ,
                analysisScope: incremental.analysisScope,
                sourceCounts: incremental.groups.mapValues(\.sourceCount),
                classificationWarnings: incremental.classificationWarnings,
                semanticStatus: incremental.semanticStatus,
                semanticStatuses: incremental.semanticStatuses
            )
        }
        if !noViolationCache {
            await ViolationCache.shared.storeViolations(result.violations)
        }
        return result
    }

    private func parsedMinimumSeverity() -> DiagnosticSeverity? {
        switch minSeverity?.lowercased() {
        case "error": return .error
        case "warning": return .warning
        case "info": return .info
        case "hint": return .hint
        default: return nil
        }
    }

    private func filteredViolations(
        _ violations: [Violation],
        minimumSeverity: DiagnosticSeverity?
    ) -> [Violation] {
        guard format.lowercased() != "agent", let minimumSeverity else { return violations }
        return violations.filter { severityRank($0.severity) >= severityRank(minimumSeverity) }
    }

    private func generateReport(
        violations: [Violation],
        metadata: AnalysisMetadata,
        warnings: [String],
        minimumSeverity: DiagnosticSeverity?
    ) throws -> String {
        let reporter: Reporter
        switch format.lowercased() {
        case "json":
            reporter = JSONReporter()
        case "agent":
            let options = AgentReporterOptions(
                contextLines: contextLines,
                includeFixes: true,
                minSeverity: minimumSeverity
            )
            reporter = AgentReporter(options: options)
        case "sarif":
            reporter = SARIFReporter()
        case "xcode":
            reporter = XcodeReporter()
        default:
            reporter = HumanReporter()
        }
        switch format.lowercased() {
        case "json":
            return try JSONReporter().generateReport(violations, metadata: metadata, analysisWarnings: warnings)
        case "sarif":
            return try SARIFReporter().generateReport(violations, metadata: metadata, analysisWarnings: warnings)
        default:
            return try reporter.generateReport(violations, metadata: metadata)
        }
    }

    private func emit(report: String) throws {
        print(report, terminator: "")
        if let output {
            let outputURL = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try report.write(to: outputURL, atomically: true, encoding: .utf8)
        }
    }

    private func printOptionalStatistics(_ analysis: CommandAnalysisResult) {
        if !noCache && cacheStats && format.lowercased() != "agent" {
            print("\n📊 Cache Statistics:")
            print("   Cache hit rate: \(String(format: "%.1f", analysis.cacheHitRate * 100))%")
            print("   Cached files: \(analysis.cachedFileCount)")
            print("   Analyzed files: \(analysis.analyzedFileCount)")
        }
        if learning && format.lowercased() != "agent" {
            print("\n📚 Learning Statistics:")
            if analysis.suppressedCount > 0 {
                print("   Suppressed based on feedback: \(analysis.suppressedCount)")
            }
            if let stats = analysis.learningStats {
                print("   Rules with feedback: \(stats.rulesWithFeedback)")
                print("   Overall accuracy: \(String(format: "%.1f%%", stats.overallAccuracy * 100))")
            }
        }
    }

    private func enforceExitPolicy(for violations: [Violation]) throws {
        let errors = gateableErrors(in: violations)
        if failOnError && !errors.isEmpty {
            if format.lowercased() == "human" {
                print("\n❌ Analysis failed with \(errors.count) error(s)")
            } else if let message = "SwiftAssist found \(errors.count) gateable error(s).\n".data(using: .utf8) {
                // Keep JSON, SARIF, agent, and Xcode stdout machine-readable.
                FileHandle.standardError.write(message)
            }
            throw ExitCode.failure
        }
    }

    private func printHumanSummary(for violations: [Violation]) {
        guard format.lowercased() == "human" else { return }
        guard !violations.isEmpty else {
            print("\n✅ No violations found!")
            return
        }
        let advisoryCount = violations.filter { $0.evidence == .advisory }.count
        let displayedWarnings = violations.filter {
            $0.severity == .warning || (!$0.gateable && $0.severity == .error)
        }
        print("\n⚠️ Found \(violations.count) finding(s) (\(gateableErrors(in: violations).count) gateable error(s), \(displayedWarnings.count) warning(s), \(advisoryCount) advisory)")
    }

    private func gateableErrors(in violations: [Violation]) -> [Violation] {
        violations.filter { $0.gateable && $0.severity == .error }
    }

    private func writeCompletionStamp() throws {
        if let stamp {
            let stampURL = URL(fileURLWithPath: stamp)
            try FileManager.default.createDirectory(
                at: stampURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try "strictswift-schema-v2\n".write(to: stampURL, atomically: true, encoding: .utf8)
        }
    }

    private struct PathSelection {
        let paths: [String]
        let warnings: [String]
    }

    private struct CommandAnalysisResult {
        let violations: [Violation]
        let capabilities: Set<AnalysisCapability>
        let skippedRules: [SkippedRule]
        var cacheHitRate: Double = 0
        var cachedFileCount: Int = 0
        var analyzedFileCount: Int = 0
        var learningStats: LearningStatisticsSummary?
        var suppressedCount: Int = 0
        var analysisScope: AnalysisScope = .production
        var sourceCounts: [SourceRole: Int] = [:]
        var classificationWarnings: [String] = []
        var semanticStatus = SemanticExecutionStatus(
            requestedMode: .off,
            effectiveMode: .off,
            configurationSource: "Default"
        )
        var semanticStatuses: [SourceRole: SemanticExecutionStatus] = [:]
    }
    
    /// Severity ranking for filtering
    private func severityRank(_ severity: DiagnosticSeverity) -> Int {
        switch severity {
        case .error: return 4
        case .warning: return 3
        case .info: return 2
        case .hint: return 1
        }
    }

    private func parseRequiredCapabilities(_ value: String?) throws -> Set<AnalysisCapability> {
        guard let value, !value.isEmpty else { return [] }
        var result = Set<AnalysisCapability>()
        for component in value.split(separator: ",") {
            let name = component.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let capability = AnalysisCapability(rawValue: name) else {
                throw ValidationError("Unknown capability '\(name)'.")
            }
            result.insert(capability)
        }
        return result
    }
    
    /// Error type for git operations
    enum GitError: Error, CustomStringConvertible {
        case notAGitRepository
        case baseRefNotFound(String)
        case commandFailed(Int32, String)
        
        var description: String {
            switch self {
            case .notAGitRepository:
                return "not a git repository"
            case .baseRefNotFound(let ref):
                return "base ref '\(ref)' not found - try 'git fetch origin \(ref)'"
            case .commandFailed(let code, let message):
                return "git failed with exit code \(code): \(message)"
            }
        }
    }
    
    /// Result type for git operations that can fail gracefully
    enum GitResult<T> {
        case success(T)
        case failure(GitError)
    }
    
    /// Get Swift files that have changed since the base git ref
    private func getChangedSwiftFiles(base: String) throws -> GitResult<[String]> {
        let process = Process()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["diff", "--name-only", "--diff-filter=ACMR", base]
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        
        try process.run()
        process.waitUntilExit()
        
        if process.terminationStatus != 0 {
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrOutput = String(data: stderrData, encoding: .utf8) ?? ""
            
            // Provide specific error messages for common failure cases
            if stderrOutput.contains("not a git repository") {
                return .failure(.notAGitRepository)
            } else if stderrOutput.contains("unknown revision") || stderrOutput.contains("bad revision") {
                return .failure(.baseRefNotFound(base))
            } else {
                return .failure(.commandFailed(process.terminationStatus, stderrOutput.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        
        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else {
            return .success([])
        }
        
        let files = output
            .split(separator: "\n")
            .map { String($0) }
            .filter { $0.hasSuffix(".swift") }
        
        return .success(files)
    }
}
