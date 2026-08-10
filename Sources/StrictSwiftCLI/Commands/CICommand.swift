import ArgumentParser
import Foundation
import SwiftAssistCore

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

    @Option(name: .long, help: "SwiftPM scratch/build directory containing semantic build metadata")
    var semanticBuildPath: String?

    @Option(name: .long, help: "Comma-separated capabilities required for this CI run")
    var requireCapabilities: String?

    @Option(
        name: .long,
        help: "Path to a compiler evidence manifest, bundle, or schema-2/schema-3 resolved-call export"
    )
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
        let report = try renderReport(for: analysis, configuration: configuration)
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
        try CLIAnalysisConfigurationResolver.resolve(
            projectRoot: URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
            explicitConfigPath: config,
            profileName: profile,
            fallbackProfile: .critical,
            overrides: CLIAnalysisRuntimeOverrides(
                baselinePath: baseline,
                semanticMode: semantic,
                semanticStrict: semanticStrict,
                semanticBuildPath: semanticBuildPath,
                requiredCapabilities: requireCapabilities,
                compilerEvidence: compilerEvidence,
                projectEvidence: projectEvidence,
                scopeOptions: scopeOptions
            )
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

    private func renderReport(
        for analysis: AnalyzerResult,
        configuration: Configuration
    ) throws -> String {
        let projectRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let profileGuidance = CLIAnalysisConfigurationResolver.profileGuidance(
            projectRoot: projectRoot,
            explicitConfigPath: config,
            explicitProfileName: profile,
            effectiveProfile: configuration.profile
        )
        let metadata = AnalysisMetadata(
            profile: configuration.profile,
            semanticStatus: analysis.semanticStatus,
            semanticStatuses: analysis.semanticStatuses,
            capabilities: analysis.capabilities,
            skippedRules: analysis.skippedRules,
            analysisScope: analysis.analysisScope,
            sourceCounts: analysis.groups.mapValues(\.sourceCount),
            classificationWarnings: analysis.classificationWarnings + profileGuidance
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

}
