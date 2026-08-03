import Foundation

struct SemanticAnalysisCoordinator {
    let configuration: Configuration

    func initialize(context: AnalysisContext) async throws {
        let resolution = try resolveConfiguration(projectRoot: context.projectRoot)
        guard resolution.requiresResolver else {
            installDisabledResolver(resolution, in: context)
            return
        }
        guard let resolver = try await createResolver(resolution, context: context) else {
            return
        }

        warnIfDegraded(resolution.resolved)
        let status = SemanticExecutionStatus(
            requestedMode: resolution.resolved.requestedMode,
            effectiveMode: resolution.effectiveMode,
            configurationSource: resolution.resolved.modeSource.rawValue,
            degradationReason: resolution.resolved.degradation?.reason
        )
        context.setSemanticResolver(
            resolver,
            config: resolution.resolved,
            modeResolver: resolution.modeResolver,
            yamlConfig: resolution.yamlConfig,
            executionStatus: status
        )
        context.addCapabilities([.semantic])
        if resolution.effectiveMode == .full {
            context.addCapabilities([.index])
        }
        await enhanceGraphIfNeeded(resolution, resolver: resolver, context: context)
    }

    /// Captures runtime circuit-breaker or budget degradation after rule
    /// execution. Required semantic runs cannot silently finish syntactically.
    func finalize(context: AnalysisContext) async throws -> SemanticExecutionStatus {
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

        let required = configuration.requiredCapabilities.intersection([.semantic, .index])
        if !required.isEmpty && status.effectiveMode == .off {
            throw AnalysisCapabilityError.requiredCapabilitiesUnavailable(required)
        }
        return status
    }

    func logStatistics(context: AnalysisContext) async {
        guard let resolver = context.semanticResolver,
              let mode = context.semanticModeResolved?.effectiveMode else {
            return
        }
        let stats = await resolver.getStatistics()
        guard stats.totalReferences > 0 || stats.sourceKitQueries > 0 else { return }

        StrictSwiftLogger.info(
            "Semantic analysis [\(mode.displayName)]: " +
            "\(stats.totalReferences) refs, " +
            "\(stats.resolvedFromSourceKit) via SourceKit, " +
            "\(stats.resolvedFromAnnotation) from syntax, " +
            "\(stats.sourceKitQueries) queries"
        )
        if stats.resolvedFromSourceKit > 0 || stats.sourceKitQueries > 0 {
            StrictSwiftLogger.debug(
                "SourceKit usage: \(stats.sourceKitQueries) queries, " +
                "\(stats.cacheHits) cache hits (\(String(format: "%.1f", stats.cacheHitRate * 100))%)"
            )
        }
    }

    private func resolveConfiguration(projectRoot: URL) throws -> SemanticResolution {
        let capabilities = SemanticCapabilityDetector(projectRoot: projectRoot).detect()
        let modeResolver = SemanticModeResolver(
            capabilities: capabilities,
            projectRoot: projectRoot
        )
        let yamlConfig = SemanticModeYAMLConfig.from(configuration)
        let resolved = modeResolver.resolve(
            cliMode: configuration.semanticMode,
            cliStrict: configuration.semanticStrict ?? false,
            yamlConfig: yamlConfig
        )
        let effectiveMode = try maximumRequiredMode(
            resolved: resolved,
            yamlConfig: yamlConfig,
            capabilities: capabilities
        )

        resolved.logResolution()
        if effectiveMode != resolved.effectiveMode {
            StrictSwiftLogger.info(
                "Semantic resolver created with '\(effectiveMode.displayName)' mode " +
                "(elevated from '\(resolved.effectiveMode.displayName)' due to per-rule overrides)"
            )
        }
        if let error = resolved.checkStrictRequirements() {
            throw SemanticAnalysisError.strictModeUnsatisfied(error)
        }
        return SemanticResolution(
            projectRoot: projectRoot,
            capabilities: capabilities,
            modeResolver: modeResolver,
            yamlConfig: yamlConfig,
            resolved: resolved,
            effectiveMode: effectiveMode
        )
    }

    private func createResolver(
        _ resolution: SemanticResolution,
        context: AnalysisContext
    ) async throws -> SemanticTypeResolver? {
        let resolverConfig = SemanticModeResolver.ResolvedConfiguration(
            effectiveMode: resolution.effectiveMode,
            isStrict: resolution.resolved.isStrict,
            modeSource: resolution.resolved.modeSource,
            degradation: resolution.resolved.degradation,
            checkedSources: resolution.resolved.checkedSources,
            requestedMode: resolution.resolved.requestedMode
        )
        do {
            let isAuto = resolution.resolved.requestedMode == .auto ||
                resolution.resolved.modeSource == .autoDetected
            return try await SemanticTypeResolver.create(
                config: resolverConfig,
                capabilities: resolution.capabilities,
                projectRoot: resolution.projectRoot,
                sourceFiles: context.allSourceFiles,
                totalBudget: isAuto ? 1.0 : nil
            )
        } catch {
            let reason = "SourceKit preflight failed: \(String(describing: error))"
            if preflightFailureIsFatal(resolution) {
                throw SemanticAnalysisError.strictModeUnsatisfied(reason)
            }
            installPreflightDegradation(reason, resolution: resolution, in: context)
            return nil
        }
    }

    private func preflightFailureIsFatal(_ resolution: SemanticResolution) -> Bool {
        let semanticRequired = !configuration.requiredCapabilities
            .intersection([.semantic, .index])
            .isEmpty
        let hasStrictRule = resolution.yamlConfig?.perRuleStrict.values.contains(true) == true
        return resolution.resolved.isStrict || hasStrictRule || semanticRequired
    }

    private func installPreflightDegradation(
        _ reason: String,
        resolution: SemanticResolution,
        in context: AnalysisContext
    ) {
        let resolved = resolution.resolved
        StrictSwiftLogger.warning(
            "Semantic mode degraded from '\(resolved.requestedMode.rawValue)' to 'off': \(reason)"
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
        context.setSemanticResolver(
            SemanticTypeResolver(
                mode: .off,
                sourceKitClient: nil,
                projectRoot: resolution.projectRoot
            ),
            config: degraded,
            executionStatus: SemanticExecutionStatus(
                requestedMode: resolved.requestedMode,
                effectiveMode: .off,
                configurationSource: resolved.modeSource.rawValue,
                degradationReason: reason
            )
        )
    }

    private func installDisabledResolver(
        _ resolution: SemanticResolution,
        in context: AnalysisContext
    ) {
        let resolved = resolution.resolved
        warnIfDegraded(resolved)
        context.setSemanticResolver(
            SemanticTypeResolver(
                mode: .off,
                sourceKitClient: nil,
                projectRoot: resolution.projectRoot
            ),
            config: resolved,
            modeResolver: resolution.modeResolver,
            yamlConfig: resolution.yamlConfig,
            executionStatus: SemanticExecutionStatus(
                requestedMode: resolved.requestedMode,
                effectiveMode: .off,
                configurationSource: resolved.modeSource.rawValue,
                degradationReason: resolved.degradation?.reason
            )
        )
    }

    private func enhanceGraphIfNeeded(
        _ resolution: SemanticResolution,
        resolver: SemanticTypeResolver,
        context: AnalysisContext
    ) async {
        if resolution.effectiveMode == .full {
            let result = await context.globalGraph().enhanceWithSemantics(
                using: resolver,
                for: context.allSourceFiles
            )
            let stats = await resolver.getStatistics()
            StrictSwiftLogger.info(
                "Semantic enhancement [\(resolution.effectiveMode.displayName)]: " +
                "\(result.newlyResolved) resolved via SourceKit, " +
                "\(result.edgesAdded) edges added, " +
                "\(stats.sourceKitQueries) queries made"
            )
        } else if resolution.effectiveMode == .hybrid {
            StrictSwiftLogger.info(
                "Semantic analysis [Hybrid]: SourceKit enabled for ambiguous references"
            )
        }
    }

    private func warnIfDegraded(
        _ resolved: SemanticModeResolver.ResolvedConfiguration
    ) {
        guard let degradation = resolved.degradation else { return }
        StrictSwiftLogger.warning(
            "Semantic mode degraded from '\(degradation.requestedMode.rawValue)' " +
            "to '\(degradation.actualMode.rawValue)': \(degradation.reason)"
        )
    }

    private func maximumRequiredMode(
        resolved: SemanticModeResolver.ResolvedConfiguration,
        yamlConfig: SemanticModeYAMLConfig?,
        capabilities: SemanticCapabilities
    ) throws -> SemanticMode {
        var requested = resolved.effectiveMode
        for mode in yamlConfig?.perRuleModes.values ?? Dictionary<String, SemanticMode>().values {
            requested = higherMode(requested, mode)
        }

        let effective: SemanticMode
        if requested.requiresSourceKit && !capabilities.sourceKitAvailable {
            effective = .off
        } else if requested == .full && !capabilities.buildArtifactsExist {
            effective = capabilities.sourceKitAvailable ? .hybrid : .off
        } else if requested == .auto {
            effective = capabilities.bestAvailableMode
        } else {
            effective = requested
        }
        try validatePerRuleStrictRequirements(
            resolved: resolved,
            yamlConfig: yamlConfig,
            effectiveMode: effective,
            capabilities: capabilities
        )
        return effective
    }

    private func validatePerRuleStrictRequirements(
        resolved: SemanticModeResolver.ResolvedConfiguration,
        yamlConfig: SemanticModeYAMLConfig?,
        effectiveMode: SemanticMode,
        capabilities: SemanticCapabilities
    ) throws {
        guard let yamlConfig else { return }
        let inheritedMode = resolved.degradation?.requestedMode
            ?? yamlConfig.projectMode
            ?? resolved.effectiveMode
        for (ruleID, isStrict) in yamlConfig.perRuleStrict where isStrict {
            let requested = yamlConfig.perRuleModes[ruleID] ?? inheritedMode
            guard !canSatisfy(requested, with: effectiveMode, capabilities: capabilities) else {
                continue
            }
            let reason: String
            if requested == .full && !capabilities.buildArtifactsExist {
                reason = "Full semantic mode requires build artifacts (run 'swift build' first)"
            } else if requested.requiresSourceKit && !capabilities.sourceKitAvailable {
                reason = "Mode '\(requested.rawValue)' requires SourceKit which is not available"
            } else {
                reason = "Cannot satisfy semantic mode '\(requested.rawValue)' for rule '\(ruleID)'"
            }
            throw SemanticAnalysisError.strictModeUnsatisfied(
                "Per-rule strict requirement failed for '\(ruleID)': \(reason). " +
                "Either satisfy the requirement or remove " +
                "'perRuleSemanticStrict.\(ruleID): true' from configuration."
            )
        }
    }

    private func canSatisfy(
        _ requested: SemanticMode,
        with effective: SemanticMode,
        capabilities: SemanticCapabilities
    ) -> Bool {
        switch requested {
        case .off, .auto:
            true
        case .hybrid:
            capabilities.sourceKitAvailable && (effective == .hybrid || effective == .full)
        case .full:
            capabilities.sourceKitAvailable && capabilities.buildArtifactsExist && effective == .full
        }
    }

    private func higherMode(_ lhs: SemanticMode, _ rhs: SemanticMode) -> SemanticMode {
        func rank(_ mode: SemanticMode) -> Int {
            switch mode {
            case .off: 0
            case .auto: 1
            case .hybrid: 2
            case .full: 3
            }
        }
        return rank(lhs) >= rank(rhs) ? lhs : rhs
    }
}

private struct SemanticResolution {
    let projectRoot: URL
    let capabilities: SemanticCapabilities
    let modeResolver: SemanticModeResolver
    let yamlConfig: SemanticModeYAMLConfig?
    let resolved: SemanticModeResolver.ResolvedConfiguration
    let effectiveMode: SemanticMode

    var requiresResolver: Bool {
        effectiveMode != .off && effectiveMode != .auto
    }
}
