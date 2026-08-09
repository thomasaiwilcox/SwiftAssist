import XCTest
@testable import SwiftAssistCore

/// Tests for the semantic analysis infrastructure
final class SemanticAnalysisTests: XCTestCase {

    // MARK: - SemanticMode Tests

    func testSemanticModeRawValues() {
        XCTAssertEqual(SemanticMode.off.rawValue, "off")
        XCTAssertEqual(SemanticMode.hybrid.rawValue, "hybrid")
        XCTAssertEqual(SemanticMode.full.rawValue, "full")
        XCTAssertEqual(SemanticMode.auto.rawValue, "auto")
    }

    func testSemanticModeFromRawValue() {
        XCTAssertEqual(SemanticMode(rawValue: "off"), .off)
        XCTAssertEqual(SemanticMode(rawValue: "hybrid"), .hybrid)
        XCTAssertEqual(SemanticMode(rawValue: "full"), .full)
        XCTAssertEqual(SemanticMode(rawValue: "auto"), .auto)
        XCTAssertNil(SemanticMode(rawValue: "invalid"))
    }

    func testSemanticModeDisplayNames() {
        XCTAssertEqual(SemanticMode.off.displayName, "Off (Syntactic Only)")
        XCTAssertEqual(SemanticMode.hybrid.displayName, "Hybrid")
        XCTAssertEqual(SemanticMode.full.displayName, "Full Semantic")
        XCTAssertEqual(SemanticMode.auto.displayName, "Auto")
    }

    func testSemanticModeRequiresSourceKit() {
        XCTAssertFalse(SemanticMode.off.requiresSourceKit)
        XCTAssertFalse(SemanticMode.auto.requiresSourceKit)
        XCTAssertTrue(SemanticMode.hybrid.requiresSourceKit)
        XCTAssertTrue(SemanticMode.full.requiresSourceKit)
    }

    func testSemanticModeRequiresBuildArtifacts() {
        XCTAssertFalse(SemanticMode.off.requiresBuildArtifacts)
        XCTAssertFalse(SemanticMode.auto.requiresBuildArtifacts)
        XCTAssertFalse(SemanticMode.hybrid.requiresBuildArtifacts)
        XCTAssertTrue(SemanticMode.full.requiresBuildArtifacts)
    }

    // MARK: - SemanticCapabilities Tests

    func testSemanticCapabilitiesBestAvailableMode() {
        // Full capabilities -> hybrid mode (we prefer hybrid for performance)
        let fullCaps = SemanticCapabilities(
            sourceKitAvailable: true,
            sourceKitPath: "/usr/lib/sourcekitd",
            buildArtifactsExist: true,
            isSwiftPackage: true
        )
        XCTAssertEqual(fullCaps.bestAvailableMode, .hybrid)

        // SourceKit only -> hybrid mode
        let basicCaps = SemanticCapabilities(
            sourceKitAvailable: true,
            sourceKitPath: "/usr/lib/sourcekitd",
            buildArtifactsExist: false,
            isSwiftPackage: true
        )
        XCTAssertEqual(basicCaps.bestAvailableMode, .hybrid)

        // No capabilities -> off mode
        let noneCaps = SemanticCapabilities(
            sourceKitAvailable: false,
            buildArtifactsExist: false,
            isSwiftPackage: false
        )
        XCTAssertEqual(noneCaps.bestAvailableMode, .off)
    }

    func testSemanticCapabilitiesDegradationFull() {
        // Full capabilities - no degradation for any mode
        let fullCaps = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: true,
            isSwiftPackage: true
        )

        let (fullMode, fullReason) = fullCaps.degrade(.full)
        XCTAssertEqual(fullMode, .full)
        XCTAssertNil(fullReason)

        let (hybridMode, hybridReason) = fullCaps.degrade(.hybrid)
        XCTAssertEqual(hybridMode, .hybrid)
        XCTAssertNil(hybridReason)
    }

    func testSemanticCapabilitiesDegradationBasic() {
        // Basic capabilities - full degrades to hybrid
        let basicCaps = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: false,
            isSwiftPackage: true
        )

        let (degradedFull, degradedReason) = basicCaps.degrade(.full)
        XCTAssertEqual(degradedFull, .hybrid)
        XCTAssertNotNil(degradedReason)
        XCTAssertTrue(degradedReason?.contains("build") ?? false)

        // Auto mode picks best available, doesn't degrade
        let (autoMode, autoReason) = basicCaps.degrade(.auto)
        XCTAssertEqual(autoMode, .hybrid) // Best available
        XCTAssertNil(autoReason)
    }

    func testSemanticCapabilitiesDegradationNone() {
        // No capabilities - everything degrades to off
        let noneCaps = SemanticCapabilities(
            sourceKitAvailable: false,
            buildArtifactsExist: false,
            isSwiftPackage: false
        )

        let (noSourceKitFull, noSourceKitReason) = noneCaps.degrade(.full)
        XCTAssertEqual(noSourceKitFull, .off)
        XCTAssertNotNil(noSourceKitReason)

        let (noSourceKitHybrid, noSourceKitHybridReason) = noneCaps.degrade(.hybrid)
        XCTAssertEqual(noSourceKitHybrid, .off)
        XCTAssertNotNil(noSourceKitHybridReason)

        // Off mode never degrades
        let (offMode, offReason) = noneCaps.degrade(.off)
        XCTAssertEqual(offMode, .off)
        XCTAssertNil(offReason)
    }

    // MARK: - SemanticModeResolver Tests

    func testResolverCLIPrecedence() {
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: true,
            isSwiftPackage: true
        )
        let resolver = SemanticModeResolver(capabilities: capabilities, projectRoot: URL(fileURLWithPath: "/tmp"))

        // CLI mode should take precedence over YAML
        let yamlConfig = SemanticModeYAMLConfig(
            projectMode: .off,
            projectStrict: false,
            perRuleModes: [:],
            perRuleStrict: [:]
        )

        let resolved = resolver.resolve(cliMode: .full, cliStrict: true, yamlConfig: yamlConfig)
        XCTAssertEqual(resolved.effectiveMode, .full)
        XCTAssertEqual(resolved.modeSource, .cli)
        XCTAssertTrue(resolved.isStrict)
    }

    func testResolverYAMLFallback() {
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: true,
            isSwiftPackage: true
        )
        let resolver = SemanticModeResolver(capabilities: capabilities, projectRoot: URL(fileURLWithPath: "/tmp"))

        // No CLI mode, should fall back to YAML
        let yamlConfig = SemanticModeYAMLConfig(
            projectMode: .hybrid,
            projectStrict: true,
            perRuleModes: [:],
            perRuleStrict: [:]
        )

        let resolved = resolver.resolve(cliMode: nil, cliStrict: false, yamlConfig: yamlConfig)
        XCTAssertEqual(resolved.effectiveMode, .hybrid)
        XCTAssertEqual(resolved.modeSource, .projectYAML)
        XCTAssertTrue(resolved.isStrict)
    }

    func testResolverAutoDetection() {
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: true,
            isSwiftPackage: true
        )
        let resolver = SemanticModeResolver(capabilities: capabilities, projectRoot: URL(fileURLWithPath: "/tmp"))

        // No CLI, no YAML - should auto-detect to hybrid (preferred for performance)
        let resolved = resolver.resolve(cliMode: nil, cliStrict: false, yamlConfig: nil)

        // Auto with full capabilities should resolve to hybrid (we prefer hybrid for performance)
        XCTAssertEqual(resolved.effectiveMode, .hybrid)
        XCTAssertEqual(resolved.modeSource, .autoDetected)
        XCTAssertFalse(resolved.isStrict)
    }

    func testResolverDegradation() {
        // Limited capabilities - no build artifacts
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: false,
            isSwiftPackage: true
        )
        let resolver = SemanticModeResolver(capabilities: capabilities, projectRoot: URL(fileURLWithPath: "/tmp"))

        // Request full mode but capabilities are limited
        let resolved = resolver.resolve(cliMode: .full, cliStrict: false, yamlConfig: nil)

        // Should degrade to hybrid
        XCTAssertEqual(resolved.effectiveMode, .hybrid)
        XCTAssertNotNil(resolved.degradation)
        XCTAssertEqual(resolved.degradation?.requestedMode, .full)
        XCTAssertEqual(resolved.degradation?.actualMode, .hybrid)
    }

    func testResolverNoSourceKitDegradation() {
        // No SourceKit available
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: false,
            buildArtifactsExist: false,
            isSwiftPackage: true
        )
        let resolver = SemanticModeResolver(capabilities: capabilities, projectRoot: URL(fileURLWithPath: "/tmp"))

        // Request hybrid mode
        let resolved = resolver.resolve(cliMode: .hybrid, cliStrict: false, yamlConfig: nil)

        // Should degrade to off
        XCTAssertEqual(resolved.effectiveMode, .off)
        XCTAssertNotNil(resolved.degradation)
        XCTAssertEqual(resolved.degradation?.requestedMode, .hybrid)
        XCTAssertEqual(resolved.degradation?.actualMode, .off)
    }

    func testResolverPerRuleModes() {
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: true,
            isSwiftPackage: true
        )
        let resolver = SemanticModeResolver(capabilities: capabilities, projectRoot: URL(fileURLWithPath: "/tmp"))

        let yamlConfig = SemanticModeYAMLConfig(
            projectMode: .hybrid,
            projectStrict: false,
            perRuleModes: ["dead_code": .full, "unused_import": .off],
            perRuleStrict: ["dead_code": true]
        )

        // Resolve for dead_code rule - should get per-rule override
        let resolved = resolver.resolve(cliMode: nil, cliStrict: false, ruleName: "dead_code", yamlConfig: yamlConfig)

        // Per-rule mode should override project mode
        XCTAssertEqual(resolved.effectiveMode, .full)
        XCTAssertEqual(resolved.modeSource, .perRuleYAML)
    }

    // MARK: - SemanticModeYAMLConfig Tests

    func testYAMLConfigFromConfiguration() {
        let config = Configuration(
            profile: .critical,
            semanticMode: .hybrid,
            semanticStrict: true,
            perRuleSemanticModes: ["dead_code": .full],
            perRuleSemanticStrict: ["dead_code": true]
        )

        let yamlConfig = SemanticModeYAMLConfig.from(config)

        XCTAssertNotNil(yamlConfig)
        XCTAssertEqual(yamlConfig?.projectMode, .hybrid)
        XCTAssertEqual(yamlConfig?.projectStrict, true)
        XCTAssertEqual(yamlConfig?.perRuleModes["dead_code"], SemanticMode.full)
        XCTAssertEqual(yamlConfig?.perRuleStrict["dead_code"], true)
    }

    func testYAMLConfigFromDefaultConfiguration() throws {
        let yaml = try XCTUnwrap(SemanticModeYAMLConfig.from(Configuration()))

        XCTAssertNil(yaml.projectMode)
        XCTAssertNil(yaml.projectStrict)
        XCTAssertTrue(yaml.perRuleModes.isEmpty)
        XCTAssertTrue(yaml.perRuleStrict.isEmpty)
    }

    // MARK: - SemanticCapabilityDetector Tests

    func testCapabilityDetectorBasicDetection() {
        // Use temp directory for testing
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
        let detector = SemanticCapabilityDetector(projectRoot: tempDir)

        // Detection should not crash
        let capabilities = detector.detect()

        // Temp dir is not a Swift package
        XCTAssertFalse(capabilities.isSwiftPackage)
        XCTAssertFalse(capabilities.buildArtifactsExist)
    }

    // MARK: - Integration Tests

    func testEndToEndFlow() {
        // Simulate a typical configuration flow
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: false, // No build artifacts
            isSwiftPackage: true
        )
        let resolver = SemanticModeResolver(capabilities: capabilities, projectRoot: URL(fileURLWithPath: "/tmp"))

        // User sets auto mode
        let resolved = resolver.resolve(cliMode: .auto, cliStrict: false, yamlConfig: nil)

        // Auto should resolve to best available (hybrid since no build artifacts)
        XCTAssertEqual(resolved.effectiveMode, .hybrid)
        XCTAssertNil(resolved.degradation) // Auto doesn't degrade, it picks best available
    }

    func testConfigurationSourcePriorities() {
        // Verify ConfigurationSource priorities are correct
        XCTAssertGreaterThan(
            SemanticModeResolver.ConfigurationSource.cli.priority,
            SemanticModeResolver.ConfigurationSource.environment.priority
        )
        XCTAssertGreaterThan(
            SemanticModeResolver.ConfigurationSource.environment.priority,
            SemanticModeResolver.ConfigurationSource.vsCodeSettings.priority
        )
        XCTAssertGreaterThan(
            SemanticModeResolver.ConfigurationSource.vsCodeSettings.priority,
            SemanticModeResolver.ConfigurationSource.perRuleYAML.priority
        )
        XCTAssertGreaterThan(
            SemanticModeResolver.ConfigurationSource.perRuleYAML.priority,
            SemanticModeResolver.ConfigurationSource.projectYAML.priority
        )
        XCTAssertGreaterThan(
            SemanticModeResolver.ConfigurationSource.projectYAML.priority,
            SemanticModeResolver.ConfigurationSource.autoDetected.priority
        )
    }

    // MARK: - AnalysisContext Per-Rule Semantic Mode Tests

    func testAnalysisContextSemanticModeForRuleWithOverride() {
        // Setup configuration with per-rule semantic mode overrides
        // Note: semanticMode here simulates YAML project-level setting (not CLI)
        let config = Configuration(
            profile: .critical,
            semanticMode: .hybrid,  // This is the project-level YAML setting
            semanticStrict: false,
            perRuleSemanticModes: ["dead-code": .full, "unused_import": .off],
            perRuleSemanticStrict: ["dead-code": true]
        )

        let context = makeSemanticContext(configuration: config).context

        // Test per-rule resolution: dead-code should get .full mode from per-rule override
        let deadCodeResolved = context.semanticModeForRule("dead-code")
        XCTAssertNotNil(deadCodeResolved)
        XCTAssertEqual(deadCodeResolved?.effectiveMode, .full)
        XCTAssertEqual(deadCodeResolved?.modeSource, .perRuleYAML)
        XCTAssertTrue(deadCodeResolved?.isStrict ?? false)

        // Test rule without override: should fall back to global config (project YAML)
        let forceUnwrapResolved = context.semanticModeForRule("force-unwrap")
        XCTAssertNotNil(forceUnwrapResolved)
        XCTAssertEqual(forceUnwrapResolved?.effectiveMode, .hybrid) // Global config mode
        XCTAssertEqual(forceUnwrapResolved?.modeSource, .projectYAML)
    }

    func testAnalysisContextSemanticModeForRuleFallback() {
        // Setup configuration without per-rule overrides
        let config = Configuration(
            profile: .critical,
            semanticMode: .hybrid,
            semanticStrict: true
        )

        let context = makeSemanticContext(configuration: config).context

        // Any rule should get the global config (no overrides defined)
        let resolved = context.semanticModeForRule("dead-code")
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.effectiveMode, .hybrid)
        XCTAssertEqual(resolved?.modeSource, .projectYAML)
    }

    func testAutomaticModeSkipsAdvisorySemanticEnrichment() {
        let root = URL(fileURLWithPath: "/tmp")
        let context = AnalysisContext(configuration: Configuration(), projectRoot: root)
        let semanticResolver = SemanticTypeResolver(
            mode: .hybrid,
            sourceKitClient: nil,
            projectRoot: root
        )
        context.setSemanticResolver(
            semanticResolver,
            config: SemanticModeResolver.ResolvedConfiguration(
                effectiveMode: .hybrid,
                isStrict: false,
                modeSource: .autoDetected,
                degradation: nil,
                checkedSources: [],
                requestedMode: .auto
            )
        )

        XCTAssertFalse(
            context.allowsAdvisorySemanticEnrichment(forRule: "code-duplication")
        )
    }

    func testExplicitPerRuleModeAllowsAdvisorySemanticEnrichment() {
        let config = Configuration(
            semanticMode: .auto,
            perRuleSemanticModes: ["code-duplication": .hybrid]
        )
        let context = makeSemanticContext(configuration: config).context

        XCTAssertTrue(
            context.allowsAdvisorySemanticEnrichment(forRule: "code-duplication")
        )
    }

    func testAnalysisContextSemanticModeForRuleWithCLIOverride() {
        // Test that when CLI mode is set globally, per-rule overrides still work
        let config = Configuration(
            profile: .critical,
            semanticMode: .off,  // Global CLI setting (simulating --semantic off)
            semanticStrict: false,
            perRuleSemanticModes: ["dead-code": .full],
            perRuleSemanticStrict: [:]
        )

        let setup = makeSemanticContext(configuration: config, cliMode: .off)
        let context = setup.context
        let globalResolved = setup.resolved

        // Global resolution should be CLI (off)
        XCTAssertEqual(globalResolved.effectiveMode, SemanticMode.off)
        XCTAssertEqual(globalResolved.modeSource, SemanticModeResolver.ConfigurationSource.cli)

        // But per-rule override for dead-code should still get .full
        let deadCodeResolved = context.semanticModeForRule("dead-code")
        XCTAssertNotNil(deadCodeResolved)
        XCTAssertEqual(deadCodeResolved?.effectiveMode, .full)
        XCTAssertEqual(deadCodeResolved?.modeSource, .perRuleYAML)

        // Rule without override falls back to global (CLI)
        let otherResolved = context.semanticModeForRule("force-unwrap")
        XCTAssertNotNil(otherResolved)
        XCTAssertEqual(otherResolved?.effectiveMode, SemanticMode.off)
        XCTAssertEqual(otherResolved?.modeSource, SemanticModeResolver.ConfigurationSource.cli)
    }

    // MARK: - Rule-aware helper method tests

    func testHasSemanticAnalysisForRuleWithOverride() {
        // Setup: global semantic is OFF, but specific rule has FULL override
        let config = Configuration(
            profile: .critical,
            semanticMode: .off,  // Global: off
            semanticStrict: false,
            perRuleSemanticModes: ["non-sendable-capture": .full],  // Per-rule override to full
            perRuleSemanticStrict: [:]
        )

        let setup = makeSemanticContext(configuration: config)
        let context = setup.context
        XCTAssertEqual(setup.resolved.effectiveMode, .off)

        // Global check should be false (semantic is off globally)
        XCTAssertFalse(context.hasSemanticAnalysis)

        // Per-rule check for non-sendable-capture should be true (has per-rule override to full)
        XCTAssertTrue(context.hasSemanticAnalysis(forRule: "non-sendable-capture"))
        XCTAssertEqual(context.effectiveSemanticMode(forRule: "non-sendable-capture"), .full)

        // Per-rule check for other rule should be false (no override, falls back to global)
        XCTAssertFalse(context.hasSemanticAnalysis(forRule: "force-unwrap"))
        XCTAssertEqual(context.effectiveSemanticMode(forRule: "force-unwrap"), .off)
    }

    func testIsSemanticStrictForRule() {
        // Setup: global strict is false, but specific rule has strict=true
        let config = Configuration(
            profile: .critical,
            semanticMode: .hybrid,
            semanticStrict: false,  // Global: not strict
            perRuleSemanticModes: ["dead-code": .full],
            perRuleSemanticStrict: ["dead-code": true]  // Per-rule: strict
        )

        let context = makeSemanticContext(configuration: config).context

        // dead-code has strict override
        XCTAssertTrue(context.isSemanticStrict(forRule: "dead-code"))

        // force-unwrap has no override, falls back to global (false)
        XCTAssertFalse(context.isSemanticStrict(forRule: "force-unwrap"))
    }

    // MARK: - Per-Rule Capability Admission Tests

    func testPerRuleOverrideElevatesResolverCapability() throws {
        let configuration = Configuration(
            semanticMode: .off,
            perRuleSemanticModes: ["non-sendable-capture": .hybrid]
        )
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: false,
            isSwiftPackage: true
        )
        let modeResolver = SemanticModeResolver(
            capabilities: capabilities,
            projectRoot: URL(fileURLWithPath: "/tmp")
        )
        let yamlConfig = SemanticModeYAMLConfig.from(configuration)
        let resolved = modeResolver.resolve(yamlConfig: yamlConfig)

        XCTAssertEqual(resolved.effectiveMode, .off)
        XCTAssertEqual(
            try SemanticModeCapabilityPolicy.maximumRequiredMode(
                resolved: resolved,
                yamlConfig: yamlConfig,
                capabilities: capabilities
            ),
            .hybrid
        )
    }

    func testSemanticResolverHasCapabilityForPerRuleOverride() throws {
        let configuration = Configuration(
            semanticMode: .off,
            perRuleSemanticModes: ["non-sendable-capture": .full]
        )
        let root = URL(fileURLWithPath: "/tmp")
        let context = AnalysisContext(configuration: configuration, projectRoot: root)
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: true,
            isSwiftPackage: true
        )
        let modeResolver = SemanticModeResolver(
            capabilities: capabilities,
            projectRoot: root
        )
        let yamlConfig = SemanticModeYAMLConfig.from(configuration)
        let global = modeResolver.resolve(yamlConfig: yamlConfig)
        let admittedMode = try SemanticModeCapabilityPolicy.maximumRequiredMode(
            resolved: global,
            yamlConfig: yamlConfig,
            capabilities: capabilities
        )

        context.setSemanticResolver(
            SemanticTypeResolver(
                mode: admittedMode,
                sourceKitClient: nil,
                projectRoot: root
            ),
            config: global,
            modeResolver: modeResolver,
            yamlConfig: yamlConfig
        )

        XCTAssertFalse(context.hasSemanticAnalysis)
        XCTAssertTrue(context.hasSemanticAnalysis(forRule: "non-sendable-capture"))
        XCTAssertEqual(admittedMode, .full)
    }

    func testPerRuleStrictWithoutExplicitModeUsesOriginalRequest() {
        let yamlConfig = SemanticModeYAMLConfig(
            projectMode: .full,
            projectStrict: nil,
            perRuleModes: [:],
            perRuleStrict: ["dead-code": true]
        )
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: false,
            buildArtifactsExist: false,
            isSwiftPackage: true
        )
        let resolved = SemanticModeResolver(
            capabilities: capabilities,
            projectRoot: URL(fileURLWithPath: "/tmp")
        ).resolve(yamlConfig: yamlConfig)

        XCTAssertEqual(resolved.requestedMode, .full)
        XCTAssertEqual(resolved.effectiveMode, .off)
        XCTAssertThrowsError(
            try SemanticModeCapabilityPolicy.maximumRequiredMode(
                resolved: resolved,
                yamlConfig: yamlConfig,
                capabilities: capabilities
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("dead-code"))
            XCTAssertTrue(error.localizedDescription.contains("SourceKit"))
        }
    }

    func testPerRuleStrictWithExplicitOffModeSucceeds() throws {
        let yamlConfig = SemanticModeYAMLConfig(
            projectMode: .off,
            projectStrict: nil,
            perRuleModes: [:],
            perRuleStrict: ["dead-code": true]
        )
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: false,
            buildArtifactsExist: false,
            isSwiftPackage: true
        )
        let resolved = SemanticModeResolver(
            capabilities: capabilities,
            projectRoot: URL(fileURLWithPath: "/tmp")
        ).resolve(yamlConfig: yamlConfig)

        XCTAssertEqual(
            try SemanticModeCapabilityPolicy.maximumRequiredMode(
                resolved: resolved,
                yamlConfig: yamlConfig,
                capabilities: capabilities
            ),
            .off
        )
    }

    func testPerRuleStrictWithExplicitPerRuleModeUsesThatMode() {
        let yamlConfig = SemanticModeYAMLConfig(
            projectMode: .full,
            projectStrict: nil,
            perRuleModes: ["dead-code": .hybrid],
            perRuleStrict: ["dead-code": true]
        )
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: false,
            buildArtifactsExist: false,
            isSwiftPackage: true
        )
        let resolved = SemanticModeResolver(
            capabilities: capabilities,
            projectRoot: URL(fileURLWithPath: "/tmp")
        ).resolve(yamlConfig: yamlConfig)

        XCTAssertThrowsError(
            try SemanticModeCapabilityPolicy.maximumRequiredMode(
                resolved: resolved,
                yamlConfig: yamlConfig,
                capabilities: capabilities
            )
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("dead-code"))
            XCTAssertTrue(error.localizedDescription.contains("hybrid"))
        }
    }

    // MARK: - Test Helpers

    private func makeSemanticContext(
        configuration: Configuration,
        cliMode: SemanticMode? = nil
    ) -> (
        context: AnalysisContext,
        resolved: SemanticModeResolver.ResolvedConfiguration
    ) {
        let root = URL(fileURLWithPath: "/tmp")
        let capabilities = SemanticCapabilities(
            sourceKitAvailable: true,
            buildArtifactsExist: true,
            isSwiftPackage: true
        )
        let modeResolver = SemanticModeResolver(
            capabilities: capabilities,
            projectRoot: root
        )
        let yamlConfig = SemanticModeYAMLConfig.from(configuration)
        let resolved = modeResolver.resolve(
            cliMode: cliMode,
            cliStrict: false,
            yamlConfig: yamlConfig
        )
        let context = AnalysisContext(configuration: configuration, projectRoot: root)
        context.setSemanticResolver(
            SemanticTypeResolver(
                mode: resolved.effectiveMode,
                sourceKitClient: nil,
                projectRoot: root
            ),
            config: resolved,
            modeResolver: modeResolver,
            yamlConfig: yamlConfig
        )
        return (context, resolved)
    }
}
