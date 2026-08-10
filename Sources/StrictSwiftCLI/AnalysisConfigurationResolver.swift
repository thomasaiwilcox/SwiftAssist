import ArgumentParser
import Foundation
import SwiftAssistCore

struct CLIAnalysisRuntimeOverrides {
    let baselinePath: String?
    let semanticMode: String?
    let semanticStrict: Bool
    let semanticBuildPath: String?
    let requiredCapabilities: String?
    let compilerEvidence: String?
    let projectEvidence: String?
    let scopeOptions: ResolvedAnalysisScopeCLIOptions
    let includesBaseline: Bool

    init(
        baselinePath: String? = nil,
        semanticMode: String? = nil,
        semanticStrict: Bool = false,
        semanticBuildPath: String? = nil,
        requiredCapabilities: String? = nil,
        compilerEvidence: String? = nil,
        projectEvidence: String? = nil,
        scopeOptions: ResolvedAnalysisScopeCLIOptions,
        includesBaseline: Bool = true
    ) {
        self.baselinePath = baselinePath
        self.semanticMode = semanticMode
        self.semanticStrict = semanticStrict
        self.semanticBuildPath = semanticBuildPath
        self.requiredCapabilities = requiredCapabilities
        self.compilerEvidence = compilerEvidence
        self.projectEvidence = projectEvidence
        self.scopeOptions = scopeOptions
        self.includesBaseline = includesBaseline
    }
}

enum CLIAnalysisConfigurationResolver {
    static func profileGuidance(
        projectRoot: URL,
        explicitConfigPath: String?,
        explicitProfileName: String?,
        effectiveProfile: Profile
    ) -> [String] {
        guard explicitConfigPath == nil,
              explicitProfileName == nil,
              Configuration.discover(in: projectRoot) == nil,
              swiftPackageDeclaresLibrary(at: projectRoot) else {
            return []
        }
        return [
            "No SwiftAssist configuration was found for a SwiftPM library; the '\(effectiveProfile.rawValue)' profile is active. Consider --profile library or a checked-in .swiftassist.yml."
        ]
    }

    static func resolve(
        projectRoot: URL,
        explicitConfigPath: String?,
        profileName: String?,
        fallbackProfile: Profile,
        overrides: CLIAnalysisRuntimeOverrides
    ) throws -> Configuration {
        let selectedProfile = try profile(named: profileName, fallback: fallbackProfile)
        let configurationURL = configurationURL(
            projectRoot: projectRoot,
            explicitPath: explicitConfigPath
        )
        let base = try Configuration.load(
            from: configurationURL,
            profile: selectedProfile,
            overrideProfile: profileName != nil
        )
        let baseline = try resolvedBaseline(
            path: overrides.baselinePath,
            configured: base.baseline,
            included: overrides.includesBaseline
        )
        let requestedSemanticMode = try semanticMode(named: overrides.semanticMode)
        let requiredCapabilities = base.requiredCapabilities.union(
            try parseCapabilities(overrides.requiredCapabilities)
        )
        let capabilitySemanticMode: SemanticMode? = requiredCapabilities.contains(.index)
            ? .full
            : (requiredCapabilities.contains(.semantic) ? .hybrid : nil)

        return Configuration(
            schema: base.schema,
            profile: base.profile,
            rules: base.rules,
            baseline: baseline,
            include: base.include,
            exclude: base.exclude,
            maxJobs: base.maxJobs,
            advanced: base.advanced,
            useEnhancedRules: base.useEnhancedRules,
            semanticMode: requestedSemanticMode ?? capabilitySemanticMode ?? base.semanticMode,
            semanticStrict: overrides.semanticStrict || capabilitySemanticMode != nil
                ? true
                : base.semanticStrict,
            semanticBuildPath: overrides.semanticBuildPath ?? base.semanticBuildPath,
            perRuleSemanticModes: base.perRuleSemanticModes,
            perRuleSemanticStrict: base.perRuleSemanticStrict,
            requiredCapabilities: requiredCapabilities,
            compilerEvidence: overrides.compilerEvidence ?? base.compilerEvidence,
            projectEvidence: overrides.projectEvidence ?? base.projectEvidence,
            recomposition: base.recomposition
        ).withAnalysisScope(
            overrides.scopeOptions.scope,
            testPolicy: overrides.scopeOptions.testPolicy
        )
    }

    private static func profile(named name: String?, fallback: Profile) throws -> Profile {
        guard let name else { return fallback }
        guard let profile = Profile(rawValue: name) else {
            let expected = Profile.allCases.map(\.rawValue).joined(separator: ", ")
            throw ValidationError("Unknown profile '\(name)'. Expected: \(expected).")
        }
        return profile
    }

    private static func configurationURL(
        projectRoot: URL,
        explicitPath: String?
    ) -> URL? {
        if let explicitPath {
            return URL(fileURLWithPath: explicitPath)
        }
        let discovered = Configuration.discover(in: projectRoot)
        if let discovered {
            StrictSwiftLogger.info("Using configuration from \(discovered.path)")
        }
        return discovered
    }

    private static func swiftPackageDeclaresLibrary(at projectRoot: URL) -> Bool {
        let manifest = projectRoot.appendingPathComponent("Package.swift")
        guard let source = try? String(contentsOf: manifest, encoding: .utf8) else {
            return false
        }
        return source.range(
            of: #"\.library\s*\("#,
            options: .regularExpression
        ) != nil
    }

    private static func resolvedBaseline(
        path: String?,
        configured: BaselineConfiguration?,
        included: Bool
    ) throws -> BaselineConfiguration? {
        guard included else { return nil }
        guard let path else { return configured }
        return try BaselineConfiguration.load(from: URL(fileURLWithPath: path))
    }

    private static func semanticMode(named name: String?) throws -> SemanticMode? {
        guard let name else { return nil }
        guard let mode = SemanticMode(rawValue: name.lowercased()) else {
            throw ValidationError(
                "Unknown semantic mode '\(name)'. Expected off, hybrid, full, or auto."
            )
        }
        return mode
    }

    private static func parseCapabilities(
        _ value: String?
    ) throws -> Set<AnalysisCapability> {
        guard let value, !value.isEmpty else { return [] }
        return try Set(value.split(separator: ",").map { component in
            let name = component.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let capability = AnalysisCapability(rawValue: name) else {
                throw ValidationError("Unknown capability '\(name)'.")
            }
            return capability
        })
    }
}
