import Foundation

extension RecompositionVerifier {
    func prepareVerificationCommands(
        phase: String,
        workspace: URL,
        scratch: URL,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) -> CommandPreparation {
        var preparation = CommandPreparation(
            commands: configuration.commands,
            checks: disabledVerificationChecks(phase: phase, configuration: configuration),
            failure: nil
        )
        let customNames = configuration.commands.map { $0.name.lowercased() }
        let hasPackage = FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent("Package.swift").path
        )
        let resolutionArguments = allowNetworkPackageResolution
            ? []
            : ["--disable-sandbox", "--disable-automatic-resolution"]
        let context = DefaultVerificationCommandContext(
            phase: phase,
            workspace: workspace,
            scratch: scratch,
            configuration: configuration,
            customNames: customNames,
            hasPackage: hasPackage,
            resolutionArguments: resolutionArguments
        )

        preparation.failure = appendDefaultBuildCommand(
            to: &preparation.commands,
            context: context
        )
        guard preparation.failure == nil else { return preparation }
        preparation.failure = appendDefaultTestCommand(
            to: &preparation.commands,
            checks: &preparation.checks,
            context: context
        )
        guard preparation.failure == nil else { return preparation }
        preparation.failure = appendDefaultStrictSwiftCommand(
            to: &preparation.commands,
            context: context
        )
        return preparation
    }

    func disabledVerificationChecks(
        phase: String,
        configuration: RecompositionVerificationConfiguration
    ) -> [RecompositionVerificationResult] {
        [
            (configuration.requireBuild, "build", "requireBuild"),
            (configuration.requireTests, "tests", "requireTests"),
            (configuration.requireStrictSwift, "strictswift", "requireStrictSwift"),
        ].compactMap { required, name, setting in
            guard !required else { return nil }
            return .init(
                name: "\(phase):\(name)",
                status: .skipped,
                detail: "Disabled by recomposition.verification.\(setting)."
            )
        }
    }

    func appendDefaultBuildCommand(
        to commands: inout [RecompositionVerificationCommand],
        context: DefaultVerificationCommandContext
    ) -> RecompositionVerificationResult? {
        guard context.configuration.requireBuild,
              !context.customNames.contains(where: { $0.contains("build") }) else {
            return nil
        }
        guard context.hasPackage else {
            return .init(
                name: "\(context.phase):build",
                status: .failed,
                detail: "No SwiftPM manifest or configured build command is available."
            )
        }
        commands.append(
            .init(
                name: "swiftpm-build",
                executable: "swift",
                arguments: ["build", "--scratch-path", context.scratch.path] +
                    context.resolutionArguments
            )
        )
        return nil
    }

    func appendDefaultTestCommand(
        to commands: inout [RecompositionVerificationCommand],
        checks: inout [RecompositionVerificationResult],
        context: DefaultVerificationCommandContext
    ) -> RecompositionVerificationResult? {
        guard context.configuration.requireTests,
              !context.customNames.contains(where: { $0.contains("test") }) else {
            return nil
        }
        guard context.hasPackage else {
            return context.configuration.allowMissingTests ? nil : .init(
                name: "\(context.phase):tests",
                status: .failed,
                detail: "No SwiftPM manifest or configured test command is available."
            )
        }
        let manifest = (try? String(
            contentsOf: context.workspace.appendingPathComponent("Package.swift"),
            encoding: .utf8
        )) ?? ""
        let hasDeclaredTests = FileManager.default.fileExists(
            atPath: context.workspace.appendingPathComponent("Tests").path
        ) || manifest.contains(".testTarget")
        guard hasDeclaredTests else {
            if context.configuration.allowMissingTests {
                checks.append(
                    .init(
                        name: "\(context.phase):tests",
                        status: .skipped,
                        detail: "No SwiftPM test target was found; allowed by configuration."
                    )
                )
                return nil
            }
            return .init(
                name: "\(context.phase):tests",
                status: .failed,
                detail: "No SwiftPM test target or configured test command is available."
            )
        }
        commands.append(
            .init(
                name: "swiftpm-test",
                executable: "swift",
                arguments: ["test", "--scratch-path", context.scratch.path] +
                    context.resolutionArguments
            )
        )
        return nil
    }

    func appendDefaultStrictSwiftCommand(
        to commands: inout [RecompositionVerificationCommand],
        context: DefaultVerificationCommandContext
    ) -> RecompositionVerificationResult? {
        guard context.configuration.requireStrictSwift,
              !context.customNames.contains(where: { $0.contains("strictswift") }) else {
            return nil
        }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        guard FileManager.default.fileExists(atPath: executable.path),
              executable.lastPathComponent.hasPrefix("strictswift") else {
            return .init(
                name: "\(context.phase):strictswift",
                status: .failed,
                detail: "The StrictSwift executable is unavailable and no custom StrictSwift command is configured."
            )
        }
        commands.append(
            .init(
                name: "strictswift-check",
                executable: executable.path,
                arguments: [
                    "check", "--format", "json", "--no-cache", "--no-violation-cache",
                ]
            )
        )
        return nil
    }

    func resolveVerificationCommand(
        _ command: RecompositionVerificationCommand,
        workspace: URL
    ) throws -> ResolvedVerificationCommand {
        let resolvedWorkspace = workspace.resolvingSymlinksInPath().standardizedFileURL
        let workingDirectory = try resolveVerificationWorkingDirectory(
            command.workingDirectory,
            workspace: workspace,
            resolvedWorkspace: resolvedWorkspace
        )
        let executable = try resolveVerificationExecutable(
            command.executable,
            workingDirectory: workingDirectory,
            resolvedWorkspace: resolvedWorkspace
        )
        return ResolvedVerificationCommand(
            executable: executable,
            workingDirectory: workingDirectory
        )
    }

    func resolveVerificationWorkingDirectory(
        _ configured: String?,
        workspace: URL,
        resolvedWorkspace: URL
    ) throws -> URL {
        guard let configured else { return resolvedWorkspace }
        guard !configured.hasPrefix("/") else {
            throw VerificationCommandResolutionError.invalid(
                "Custom command working directories must be project-relative."
            )
        }
        let candidate = workspace.appendingPathComponent(configured).standardizedFileURL
            .resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path == resolvedWorkspace.path ||
                candidate.path.hasPrefix(resolvedWorkspace.path + "/") else {
            throw VerificationCommandResolutionError.invalid(
                "Custom command working directory escapes the shadow workspace."
            )
        }
        return candidate
    }

    func resolveVerificationExecutable(
        _ configured: String,
        workingDirectory: URL,
        resolvedWorkspace: URL
    ) throws -> String {
        guard configured.contains("/"), !configured.hasPrefix("/") else {
            return configured
        }
        let candidate = workingDirectory.appendingPathComponent(configured)
            .standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(resolvedWorkspace.path + "/") else {
            throw VerificationCommandResolutionError.invalid(
                "A project-relative custom executable escapes the shadow workspace."
            )
        }
        return candidate.path
    }

    func executeVerificationCommand(
        _ command: RecompositionVerificationCommand,
        resolved: ResolvedVerificationCommand,
        phase: String,
        workspace: URL,
        allowMissingTests: Bool,
        allowNetworkPackageResolution: Bool
    ) -> ExecutedVerificationCommand {
        var environment = command.environment
        environment["STRICTSWIFT_RECOMPOSITION_WORKSPACE"] = workspace.path
        environment["STRICTSWIFT_RECOMPOSITION_PHASE"] = phase
        let result = VerificationProcessRunner.run(
            executable: resolved.executable,
            arguments: command.arguments,
            workingDirectory: resolved.workingDirectory,
            environment: environment,
            denyNetwork: !allowNetworkPackageResolution,
            timeoutSeconds: command.timeoutSeconds
        )
        var passed = result.exitCode == 0
        var status: RecompositionCheckStatus = passed ? .passed : .failed
        var detail = passed ? "Command completed successfully." : commandFailureDetail(result)
        if command.name == "swiftpm-test", !outputReportsExecutedTests(result.output) {
            passed = allowMissingTests
            status = allowMissingTests ? .skipped : .failed
            detail = allowMissingTests
                ? "SwiftPM reported no executed tests; allowed by configuration."
                : "SwiftPM reported no executed tests; missing tests cause abstention by default."
        }
        return ExecutedVerificationCommand(
            record: .init(
                name: command.name,
                phase: phase,
                executable: command.executable,
                arguments: command.arguments,
                exitCode: result.exitCode,
                outputSHA256: SHA256Digest.hexDigest(result.output),
                durationSeconds: result.durationSeconds
            ),
            check: .init(
                name: "\(phase):\(command.name)",
                status: status,
                detail: detail,
                durationSeconds: result.durationSeconds
            ),
            output: result.output,
            passed: passed
        )
    }

    func runVerificationCommands(
        phase: String,
        workspace: URL,
        scratch: URL,
        configuration: RecompositionVerificationConfiguration,
        allowNetworkPackageResolution: Bool
    ) -> CommandPhaseResult {
        let preparation = prepareVerificationCommands(
            phase: phase,
            workspace: workspace,
            scratch: scratch,
            configuration: configuration,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
        if let failure = preparation.failure {
            return CommandPhaseResult(
                records: [],
                checks: preparation.checks + [failure],
                outputs: [:],
                failed: true
            )
        }

        var records: [RecompositionCommandRecord] = []
        var checks = preparation.checks
        var outputs: [String: String] = [:]
        for command in preparation.commands {
            let resolved: ResolvedVerificationCommand
            do {
                resolved = try resolveVerificationCommand(command, workspace: workspace)
            } catch {
                checks.append(
                    .init(
                        name: "\(phase):\(command.name)",
                        status: .failed,
                        detail: error.localizedDescription
                    )
                )
                return CommandPhaseResult(
                    records: records,
                    checks: checks,
                    outputs: outputs,
                    failed: true
                )
            }
            let executed = executeVerificationCommand(
                command,
                resolved: resolved,
                phase: phase,
                workspace: workspace,
                allowMissingTests: configuration.allowMissingTests,
                allowNetworkPackageResolution: allowNetworkPackageResolution
            )
            records.append(executed.record)
            checks.append(executed.check)
            outputs[command.name] = executed.output
            guard executed.passed else {
                return CommandPhaseResult(
                    records: records,
                    checks: checks,
                    outputs: outputs,
                    failed: true
                )
            }
        }
        return CommandPhaseResult(
            records: records,
            checks: checks,
            outputs: outputs,
            failed: false
        )
    }

    func outputReportsExecutedTests(_ output: String) -> Bool {
        output.range(
            of: #"\b(?:Executed|Test run with) [1-9][0-9]* tests?\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    func runAPISurfaceExtraction(
        phase: String,
        workspace: URL,
        scratch: URL,
        allowNetworkPackageResolution: Bool,
        customOutputs: [String: String]
    ) -> APISurfaceResult {
        let customAPINames = customOutputs.keys.filter {
            let lower = $0.lowercased()
            return lower.contains("api") || lower.contains("symbol-graph")
        }
        if !customAPINames.isEmpty {
            return APISurfaceResult(
                digest: outputDigest(
                    customOutputs,
                    names: customAPINames,
                    workspace: workspace,
                    scratch: scratch
                ),
                records: [],
                checks: [
                    .init(
                        name: "\(phase):public-api-surface",
                        status: .passed,
                        detail: "Captured normalized output from configured API command(s)."
                    ),
                ],
                failed: false
            )
        }
        return runSwiftPMAPISurfaceExtraction(
            phase: phase,
            workspace: workspace,
            scratch: scratch,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
    }

    func runSwiftPMAPISurfaceExtraction(
        phase: String,
        workspace: URL,
        scratch: URL,
        allowNetworkPackageResolution: Bool
    ) -> APISurfaceResult {
        let packageManifest = workspace.appendingPathComponent("Package.swift")
        guard FileManager.default.fileExists(atPath: packageManifest.path) else {
            return APISurfaceResult(
                digest: nil,
                records: [],
                checks: [
                    .init(
                        name: "\(phase):public-api-surface",
                        status: .failed,
                        detail: "Public API verification requires SwiftPM or a configured API command."
                    ),
                ],
                failed: true
            )
        }
        let resolutionArguments = allowNetworkPackageResolution
            ? []
            : ["--disable-sandbox", "--disable-automatic-resolution"]
        let arguments = [
            "package", "--scratch-path", scratch.path,
        ] + resolutionArguments + [
            "dump-symbol-graph", "--skip-synthesized-members",
            "--omit-extension-block-symbols",
        ]
        let result = VerificationProcessRunner.run(
            executable: "swift",
            arguments: arguments,
            workingDirectory: workspace,
            denyNetwork: !allowNetworkPackageResolution,
            timeoutSeconds: 1_800
        )
        let record = RecompositionCommandRecord(
            name: "swiftpm-dump-symbol-graph",
            phase: phase,
            executable: "swift",
            arguments: arguments,
            exitCode: result.exitCode,
            outputSHA256: SHA256Digest.hexDigest(result.output),
            durationSeconds: result.durationSeconds
        )
        guard result.exitCode == 0,
              let digest = normalizedSymbolGraphDigest(under: scratch) else {
            return APISurfaceResult(
                digest: nil,
                records: [record],
                checks: [
                    .init(
                        name: "\(phase):public-api-surface",
                        status: .failed,
                        detail: result.exitCode == 0
                            ? "No symbol graph output was produced."
                            : commandFailureDetail(result),
                        durationSeconds: result.durationSeconds
                    ),
                ],
                failed: true
            )
        }
        return APISurfaceResult(
            digest: digest,
            records: [record],
            checks: [
                .init(
                    name: "\(phase):public-api-surface",
                    status: .passed,
                    detail: "Captured normalized SwiftPM public symbol graphs.",
                    durationSeconds: result.durationSeconds
                ),
            ],
            failed: false
        )
    }

}
