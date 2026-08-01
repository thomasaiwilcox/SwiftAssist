import ArgumentParser
import Foundation
import StrictSwiftCore

/// Run analysis in CI mode with deterministic output
struct CICommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ci",
        abstract: "Run analysis in CI mode with deterministic output"
    )

    @Argument(help: "The directory or files to analyze")
    var paths: [String] = ["Sources/", "Tests/"]

    @OptionGroup
    var analysisScopeOptions: AnalysisScopeCLIOptions

    @Option(name: .long, help: "Target name associated with --source-role")
    var targetName: String?

    @Option(name: .long, help: "Output format (json|json-detailed|sarif|xcode)")
    var format: String = "json"

    @Option(name: .long, help: "Fail build on errors")
    var failOnError: Bool = true

    @Option(name: .long, help: "Configuration profile to use")
    var profile: String?

    @Option(name: .long, help: "Path to configuration file")
    var config: String?

    @Option(name: .long, help: "Path to baseline file")
    var baseline: String?
    
    // Semantic analysis options
    @Option(name: .long, help: "Semantic analysis mode (off|hybrid|full|auto). Default: auto")
    var semantic: String?
    
    @Flag(name: .long, help: "Fail if requested semantic mode is unavailable")
    var semanticStrict: Bool = false

    @Option(name: .long, help: "Comma-separated capabilities required for this CI run")
    var requireCapabilities: String?

    @Option(name: .long, help: "Path to a schema-v2 compiler evidence manifest")
    var compilerEvidence: String?

    @Option(name: .long, help: "Path to a schema-v2 Apple project evidence manifest")
    var projectEvidence: String?

    func run() async throws {
        let resolvedScopeOptions = try analysisScopeOptions.resolve()
        try validateFormat()
        let configuration = try loadConfiguration(scopeOptions: resolvedScopeOptions)
        let analysis = try await runAnalysis(
            configuration: configuration,
            scopeOptions: resolvedScopeOptions
        )
        let report = try renderReport(for: analysis)
        print(report, terminator: "")
        try enforceExitPolicy(for: analysis.violations)
    }

    private func validateFormat() throws {
        guard ["json", "json-detailed", "sarif", "xcode"].contains(format.lowercased()) else {
            throw ValidationError("Unknown format '\(format)'. Expected json, json-detailed, sarif, or xcode.")
        }
    }

    private func loadConfiguration(
        scopeOptions: ResolvedAnalysisScopeCLIOptions
    ) throws -> Configuration {
        let profileEnum: Profile
        if let profile {
            guard let parsed = Profile(rawValue: profile) else {
                throw ValidationError("Unknown profile '\(profile)'. Expected a v2 profile.")
            }
            profileEnum = parsed
        } else {
            profileEnum = .critical
        }
        let configURL = config.map { URL(fileURLWithPath: $0) }
        let baselineURL = baseline.map { URL(fileURLWithPath: $0) }

        let finalConfiguration = try Configuration.load(
            from: configURL,
            profile: profileEnum,
            overrideProfile: profile != nil
        )

        var baselineConfig: BaselineConfiguration?
        if let baselineURL = baselineURL,
           FileManager.default.fileExists(atPath: baselineURL.path) {
            baselineConfig = try BaselineConfiguration.load(from: baselineURL)
        } else if finalConfiguration.baseline != nil {
            baselineConfig = finalConfiguration.baseline
        }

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

    private func runAnalysis(
        configuration: Configuration,
        scopeOptions: ResolvedAnalysisScopeCLIOptions
    ) async throws -> AnalyzerResult {
        let analyzer = Analyzer(
            configuration: configuration,
            sourceRole: scopeOptions.sourceRole,
            targetName: targetName
        )
        return try await analyzer.analyzeDetailed(paths: paths)
    }

    private func renderReport(for analysis: AnalyzerResult) throws -> String {
        let metadata = AnalysisMetadata(
            semanticStatus: analysis.semanticStatus,
            semanticStatuses: analysis.semanticStatuses,
            capabilities: analysis.capabilities,
            skippedRules: analysis.skippedRules,
            analysisScope: analysis.analysisScope,
            sourceCounts: analysis.groups.mapValues(\.sourceCount),
            classificationWarnings: analysis.classificationWarnings
        )
        let reporter: Reporter
        switch format.lowercased() {
        case "json":
            reporter = JSONReporter(pretty: false)
        case "json-detailed":
            reporter = JSONReporter(pretty: true)
        case "sarif":
            reporter = SARIFReporter()
        case "xcode":
            reporter = XcodeReporter()
        default:
            throw ValidationError("Unknown format '\(format)'.")
        }
        return try reporter.generateReport(analysis.violations, metadata: metadata)
    }

    private func enforceExitPolicy(for violations: [Violation]) throws {
        let errors = violations.filter { $0.gateable && $0.severity == .error }
        if failOnError && !errors.isEmpty {
            throw ExitCode.failure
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
}
