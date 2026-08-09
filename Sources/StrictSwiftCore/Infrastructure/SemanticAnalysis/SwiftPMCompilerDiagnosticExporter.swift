import Foundation

public enum SwiftPMCompilerDiagnosticCaptureError: Error, LocalizedError, Sendable {
    case noBuildDescription(String)
    case uncoveredSource(String)
    case unsupportedRules([String])
    case unsafeCompiler(String)
    case unsafeSDK(module: String, path: String?)
    case incompleteDiagnosticConfiguration(module: String, rules: [String])
    case compilerLaunchFailed(String)
    case compilerFailed(module: String, status: Int32, diagnostics: String)
    case outputLimitExceeded(module: String, maximumBytes: Int)
    case invalidDiagnosticStream(module: String, detail: String)

    public var errorDescription: String? {
        switch self {
        case .noBuildDescription(let path):
            "No usable SwiftPM description.json covers the selected sources under '\(path)'. Build the package first."
        case .uncoveredSource(let path):
            "SwiftPM build metadata does not cover selected source '\(path)'."
        case .unsupportedRules(let rules):
            "SwiftPM diagnostic capture does not support: \(rules.joined(separator: ", "))."
        case .unsafeCompiler(let path):
            "SwiftPM build metadata names an unusable compiler executable: '\(path)'."
        case .unsafeSDK(let module, let path):
            "SwiftPM module '\(module)' does not name a usable absolute SDK root" +
                (path.map { ": '\($0)'." } ?? ".")
        case .incompleteDiagnosticConfiguration(let module, let rules):
            "SwiftPM module '\(module)' does not enable complete diagnostics for: " +
                "\(rules.joined(separator: ", ")). Use Swift 6 language mode, " +
                "-strict-concurrency=complete, or -warn-concurrency."
        case .compilerLaunchFailed(let detail):
            "Unable to launch the SwiftPM compiler invocation: \(detail)"
        case .compilerFailed(let module, let status, let diagnostics):
            "Compiler diagnostic replay for module '\(module)' exited with status \(status); " +
                "no complete coverage was emitted.\n\(diagnostics)"
        case .outputLimitExceeded(let module, let maximumBytes):
            "Compiler diagnostics for module '\(module)' exceeded \(maximumBytes) bytes; no evidence was emitted."
        case .invalidDiagnosticStream(let module, let detail):
            "Compiler diagnostics for module '\(module)' are invalid: \(detail)"
        }
    }
}

/// Produces compiler evidence by replaying the semantic portion of existing
/// SwiftPM module commands as read-only whole-module diagnostic passes. Most
/// rules need only typechecking; `exclusive-access` opts into SIL emission
/// because the compiler diagnoses exclusivity while lowering. Only stable
/// diagnostic IDs are admitted; syntax may disambiguate declaration scope, but
/// message text never selects a rule.
public enum SwiftPMCompilerDiagnosticExporter {
    public static let supportedRuleIds: Set<String> = [
        "actor-isolation", "api-availability", "data-race", "deprecated-api", "global-state",
        "exclusive-access", "main-thread-ui", "mutable-static", "non-sendable-capture"
    ]

    private static let diagnosticMappings: [String: String] = [
        "actor_isolated_non_self_reference": "actor-isolation",
        "availability_decl_only_in": "api-availability",
        "availability_deprecated": "deprecated-api",
        "concurrent_access_of_local_capture": "data-race",
        "exclusivity_access_required": "exclusive-access",
        "implementation_only_requires_library_evolution": "deprecated-api",
        "inout_argument_alias": "exclusive-access",
        "non_sendable_capture": "non-sendable-capture"
    ]
    static let maximumDiagnosticBytes = 64 * 1_024 * 1_024
    static let maximumSourceBytes = 16 * 1_024 * 1_024

    struct ProcessResult: Sendable {
        let status: Int32
        let output: Data
    }

    private enum CapturePhase: String, Sendable {
        case typecheck
        case module
        case sil
    }

    private struct CapturePlan: Sendable {
        let phase: CapturePhase
        let ruleIds: Set<String>
    }

    typealias ProcessRunner = @Sendable (
        _ executable: URL,
        _ arguments: [String],
        _ currentDirectory: URL,
        _ maximumBytes: Int
    ) throws -> ProcessResult

    public static func export(
        projectRoot: URL,
        sourceFiles: [SourceFile],
        buildPath: URL,
        coveredRuleIds: Set<String> = supportedRuleIds
    ) throws -> CompilerEvidenceManifest {
        try export(
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            buildPath: buildPath,
            coveredRuleIds: coveredRuleIds,
            runner: runProcess
        )
    }

    static func export(
        projectRoot: URL,
        sourceFiles: [SourceFile],
        buildPath: URL,
        coveredRuleIds: Set<String>,
        runner: ProcessRunner
    ) throws -> CompilerEvidenceManifest {
        let unsupported = coveredRuleIds.subtracting(supportedRuleIds).sorted()
        guard !coveredRuleIds.isEmpty, unsupported.isEmpty else {
            throw SwiftPMCompilerDiagnosticCaptureError.unsupportedRules(unsupported)
        }

        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let selectedPaths = Set(sourceFiles.map { $0.url.standardizedFileURL.path })
        let buildDirectory = buildPath.standardizedFileURL
        guard let description = SwiftPMBuildDescription.loadAvailable(from: buildDirectory)
            .first(where: { descriptionCovers($0, selectedPaths: selectedPaths) }) else {
            throw SwiftPMCompilerDiagnosticCaptureError.noBuildDescription(buildDirectory.path)
        }
        let commands = try selectedCommands(
            from: description,
            selectedPaths: selectedPaths,
            projectRoot: root
        )

        let cacheRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
            "swiftassist-diagnostics-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cacheRoot) }

        let plans = capturePlans(for: coveredRuleIds)
        var invocations: [CompilerInvocationEvidence] = []
        var findings: [CompilerDiagnosticEvidence] = []
        var invocationIdsByRule: [String: [String]] = [:]
        for command in commands {
            for plan in plans {
                let captured = try capture(
                    command: command,
                    plan: plan,
                    projectRoot: root,
                    cacheRoot: cacheRoot,
                    runner: runner
                )
                invocations.append(captured.invocation)
                findings.append(contentsOf: captured.findings)
                for ruleID in plan.ruleIds {
                    invocationIdsByRule[ruleID, default: []].append(captured.invocation.id)
                }
            }
        }

        let coverage = coveredRuleIds.sorted().map {
            CompilerRuleCoverage(
                ruleId: $0,
                invocationIds: invocationIdsByRule[$0, default: []].sorted()
            )
        }
        return CompilerEvidenceManifest(
            schema: 3,
            producer: "swiftassist-swiftpm-diagnostics/\(SwiftAssistVersion.current)",
            invocations: invocations.sorted { $0.id < $1.id },
            coverage: coverage,
            findings: CompilerEvidenceProducer.deduplicatedDiagnostics(findings)
        )
    }

    private static func capture(
        command: SwiftPMBuildDescription.Command,
        plan: CapturePlan,
        projectRoot: URL,
        cacheRoot: URL,
        runner: ProcessRunner
    ) throws -> (invocation: CompilerInvocationEvidence, findings: [CompilerDiagnosticEvidence]) {
        let coveredRuleIds = plan.ruleIds
        try SwiftPMCompilerDiagnosticCapturePolicy.validate(
            command,
            coveredRuleIds: coveredRuleIds
        )
        let compiler = try compilerIdentity(command: command, projectRoot: projectRoot, runner: runner)
        let moduleCache = cacheRoot
            .appendingPathComponent(command.moduleName, isDirectory: true)
            .appendingPathComponent(plan.phase.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: moduleCache, withIntermediateDirectories: true)
        let arguments = captureArguments(
            for: command,
            moduleCache: moduleCache,
            phase: plan.phase
        )
        let compilerCapture = try runCompilerCapture(
            command: command,
            executable: compiler.executable,
            arguments: arguments,
            projectRoot: projectRoot,
            runner: runner
        )
        let sources = try loadSources(command: command, projectRoot: projectRoot)
        let invocationId = command.id + ".swiftassist-" + plan.phase.rawValue
        let findings = try parseCapturedFindings(
            compilerCapture.diagnostics,
            command: command,
            invocationId: invocationId,
            coveredRuleIds: coveredRuleIds,
            sources: sources.data,
            projectRoot: projectRoot
        )
        let argumentsData = try JSONEncoder().encode(arguments)
        return (
            CompilerInvocationEvidence(
                id: invocationId,
                moduleName: command.moduleName,
                compilerVersion: compiler.version,
                argumentsSHA256: SHA256Digest.hexDigest(argumentsData),
                diagnosticsSHA256: SHA256Digest.hexDigest(compilerCapture.result.output),
                exitStatus: compilerCapture.result.status,
                diagnosticsComplete: true,
                sources: sources.evidence
            ),
            findings
        )
    }

    private static func parseCapturedFindings(
        _ diagnostics: String,
        command: SwiftPMBuildDescription.Command,
        invocationId: String,
        coveredRuleIds: Set<String>,
        sources: [String: Data],
        projectRoot: URL
    ) throws -> [CompilerDiagnosticEvidence] {
        var mappedRules = Dictionary(uniqueKeysWithValues: diagnosticMappings.filter {
            coveredRuleIds.contains($0.value)
        })
        // copy-on-write: parser coverage adds synthetic classifier IDs while requested authority stays exact.
        var parsedRuleIds = coveredRuleIds
        if !coveredRuleIds.isDisjoint(with: SwiftPMSharedMutableStateClassifier.ruleIds) {
            mappedRules[SwiftPMSharedMutableStateClassifier.diagnosticId] =
                SwiftPMSharedMutableStateClassifier.placeholderRuleId
            parsedRuleIds.insert(SwiftPMSharedMutableStateClassifier.placeholderRuleId)
        }
        if coveredRuleIds.contains(SwiftPMMainThreadUIDiagnosticClassifier.ruleId),
           mappedRules[SwiftPMMainThreadUIDiagnosticClassifier.diagnosticId] == nil {
            mappedRules[SwiftPMMainThreadUIDiagnosticClassifier.diagnosticId] =
                SwiftPMMainThreadUIDiagnosticClassifier.placeholderRuleId
            parsedRuleIds.insert(SwiftPMMainThreadUIDiagnosticClassifier.placeholderRuleId)
        }
        let parsedFindings = try CompilerEvidenceProducer.parseDiagnostics(
            diagnostics,
            path: "captured SwiftPM diagnostics for \(command.moduleName)",
            invocationId: invocationId,
            mappings: mappedRules,
            coveredRules: parsedRuleIds,
            sources: sources,
            projectRoot: projectRoot
        )
        let sharedMutableStateFindings = try SwiftPMSharedMutableStateClassifier.classify(
            parsedFindings,
            sources: sources,
            projectRoot: projectRoot,
            requestedRuleIds: coveredRuleIds,
            moduleName: command.moduleName
        )
        return try SwiftPMMainThreadUIDiagnosticClassifier.classify(
            sharedMutableStateFindings,
            diagnostics: diagnostics,
            command: command,
            projectRoot: projectRoot,
            requestedRuleIds: coveredRuleIds
        )
    }

    private static func captureArguments(
        for command: SwiftPMBuildDescription.Command,
        moduleCache: URL,
        phase: CapturePhase
    ) -> [String] {
        var arguments = SwiftPMBuildContext.compilerArguments(for: command)
        removeOption("-module-cache-path", from: &arguments)
        removeOption("-diagnostic-style", from: &arguments)
        removeOption("-locale", from: &arguments)
        arguments.removeAll { $0 == "-debug-diagnostic-names" }
        arguments = SwiftPMCompilerDiagnosticCapturePolicy.normalizedArguments(arguments)
        arguments.append(contentsOf: [
            "-module-cache-path", moduleCache.path,
            "-Xcc", "-fmodules-cache-path=\(moduleCache.appendingPathComponent("clang").path)",
            "-debug-diagnostic-names",
            "-diagnostic-style", "llvm",
            "-locale", "en",
            "-no-color-diagnostics",
            "-no-warnings-as-errors"
        ])
        switch phase {
        case .sil:
            arguments.append(contentsOf: [
                "-whole-module-optimization",
                "-emit-sil",
                "-o", discardedCompilerOutputPath,
            ])
        case .module:
            // Some API-evolution diagnostics, including the warning for an
            // implementation-only import without library evolution, are
            // emitted while constructing a module rather than while merely
            // typechecking it.
            arguments.append(contentsOf: [
                "-emit-module",
                "-o", moduleCache.appendingPathComponent(
                    "\(command.moduleName).swiftmodule"
                ).path,
            ])
        case .typecheck:
            arguments.append("-typecheck")
        }
        arguments.append(contentsOf: command.sources)
        return arguments
    }

    private static func capturePlans(for ruleIds: Set<String>) -> [CapturePlan] {
        var remaining = ruleIds
        var plans: [CapturePlan] = []

        if remaining.remove("exclusive-access") != nil {
            plans.append(CapturePlan(phase: .sil, ruleIds: ["exclusive-access"]))
        }
        if remaining.contains("deprecated-api") {
            // Module emission performs full typechecking, so it supplies the
            // non-SIL diagnostics as well as module-only API evolution warnings.
            plans.append(CapturePlan(phase: .module, ruleIds: remaining))
        } else if !remaining.isEmpty {
            plans.append(CapturePlan(phase: .typecheck, ruleIds: remaining))
        }
        return plans
    }

    private static var discardedCompilerOutputPath: String {
        #if os(Windows)
        "NUL"
        #else
        "/dev/null"
        #endif
    }

    private static func removeOption(_ option: String, from arguments: inout [String]) {
        var filtered: [String] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == option {
                index += min(2, arguments.count - index)
            } else if argument.hasPrefix(option + "=") {
                index += 1
            } else {
                filtered.append(argument)
                index += 1
            }
        }
        arguments = filtered
    }

}
