import ArgumentParser
import Foundation
import SwiftAssistCore

/// Manage baseline files for known violations
struct BaselineCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "baseline",
        abstract: "Manage baseline files for known violations"
    )

    @Argument(help: "The directory or files to analyze")
    var paths: [String] = ["Sources/", "Tests/"]

    @OptionGroup
    var analysisScopeOptions: AnalysisScopeCLIOptions

    @Option(name: .long, help: "Target name associated with --source-role")
    var targetName: String?

    @Option(name: .long, help: "Configuration profile to use")
    var profile: String?

    @Option(name: .long, help: "Output file for baseline")
    var output: String = ".swiftassist-baseline.json"

    @Option(name: .long, help: "Expiry date for baseline (YYYY-MM-DD)")
    var expires: String?

    @Option(name: .long, help: "Configuration file")
    var config: String?

    @Flag(name: .long, help: "Update existing baseline")
    var update: Bool = false

    @Option(name: .long, help: "SwiftPM scratch/build directory containing semantic build metadata")
    var semanticBuildPath: String?

    func run() async throws {
        let scopeOptions = try analysisScopeOptions.resolve()
        let projectRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let configuration = try CLIAnalysisConfigurationResolver.resolve(
            projectRoot: projectRoot,
            explicitConfigPath: config,
            profileName: profile,
            fallbackProfile: .standard,
            overrides: CLIAnalysisRuntimeOverrides(
                semanticBuildPath: semanticBuildPath,
                scopeOptions: scopeOptions,
                includesBaseline: false
            )
        )
        let analyzer = Analyzer(
            configuration: configuration,
            sourceRole: scopeOptions.sourceRole,
            targetName: targetName
        )
        let expiryDate = try parsedExpiryDate()
        let violations = try await analyzer.analyze(paths: paths)
        let outputFile = URL(fileURLWithPath: output)
        guard !violations.isEmpty || (
            update && FileManager.default.fileExists(atPath: outputFile.path)
        ) else {
            print("✅ No violations found. No baseline needed.")
            return
        }
        let fingerprints = violations.map {
            ViolationFingerprint(violation: $0, projectRoot: projectRoot)
        }
        let baseline = try makeBaseline(
            fingerprints: fingerprints,
            outputFile: outputFile,
            expiryDate: expiryDate
        )
        try baseline.save(to: outputFile)
        printSummary(for: baseline)
    }

    private func makeBaseline(
        fingerprints: [ViolationFingerprint],
        outputFile: URL,
        expiryDate: Date?
    ) throws -> BaselineConfiguration {
        guard update, FileManager.default.fileExists(atPath: outputFile.path) else {
            return BaselineConfiguration(expires: expiryDate, violations: fingerprints)
        }
        let existing = try BaselineConfiguration.load(from: outputFile)
        return BaselineConfiguration(
            schemaVersion: existing.schemaVersion,
            created: existing.created,
            expires: expiryDate ?? existing.expires,
            violations: fingerprints
        )
    }

    private func parsedExpiryDate() throws -> Date? {
        guard let expires else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: expires) else {
            throw ValidationError("Invalid expiry date '\(expires)'. Expected YYYY-MM-DD.")
        }
        return date
    }

    private func printSummary(for baseline: BaselineConfiguration) {
        print("✅ Baseline created with \(baseline.violations.count) violations")
        print("   Saved to: \(output)")
        if let expiry = expires {
            print("   Expires: \(expiry)")
        }
        let violationsByRule = Dictionary(grouping: baseline.violations) { $0.ruleId }
            .mapValues { $0.count }
            .sorted {
                if $0.value != $1.value {
                    return $0.value > $1.value
                }
                return $0.key < $1.key
            }

        print("\n📊 Summary:")
        for (ruleId, count) in violationsByRule.prefix(10) {
            print("   \(ruleId): \(count)")
        }
    }
}
