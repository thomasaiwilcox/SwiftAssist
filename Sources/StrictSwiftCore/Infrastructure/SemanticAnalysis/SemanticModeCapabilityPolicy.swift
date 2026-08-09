enum SemanticModeCapabilityPolicy {
    static func maximumRequiredMode(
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

    private static func validatePerRuleStrictRequirements(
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
            if requested.requiresSourceKit && !capabilities.sourceKitAvailable {
                reason = "Mode '\(requested.rawValue)' requires SourceKit which is not available"
            } else if requested == .full && !capabilities.buildArtifactsExist {
                reason = "Full semantic mode requires build artifacts (run 'swift build' first)"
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

    private static func canSatisfy(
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

    private static func higherMode(_ lhs: SemanticMode, _ rhs: SemanticMode) -> SemanticMode {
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
