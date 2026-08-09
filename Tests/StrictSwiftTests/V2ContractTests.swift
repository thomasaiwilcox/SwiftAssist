import Foundation
@testable import SwiftAssistCore
import XCTest

final class V2ContractTests: XCTestCase {
    func testConfigurationPathGlobsAreAnchoredAndDirectoryAware() {
        let projectRoot = URL(fileURLWithPath: "/tmp/StrictSwiftGlobFixture")
        let configuration = Configuration(
            include: ["Sources/*.swift", "Fixtures/**"],
            exclude: ["**/*.generated.swift"]
        )
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)

        XCTAssertTrue(context.isIncluded("/tmp/StrictSwiftGlobFixture/Sources/Top.swift"))
        XCTAssertFalse(context.isIncluded("/tmp/StrictSwiftGlobFixture/Sources/Nested/Child.swift"))
        XCTAssertFalse(context.isIncluded("/tmp/StrictSwiftGlobFixture/OtherSources/Top.swift"))
        XCTAssertFalse(context.isIncluded("/tmp/StrictSwiftGlobFixture/Sources/Top.generated.swift"))
        XCTAssertTrue(context.isIncluded("/tmp/StrictSwiftGlobFixture/Fixtures/Deep/Input.swift"))
        XCTAssertFalse(context.isIncluded("/tmp/StrictSwiftGlobFixture/Fixtures/Deep/Input.generated.swift"))
    }

    func testTrailingSlashScopeMatchesOnlyItsDirectorySubtree() {
        let configuration = Configuration(
            include: ["Sources/"],
            exclude: ["Sources/Generated/"]
        )
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: URL(fileURLWithPath: "/tmp/StrictSwiftDirectoryScopeFixture")
        )

        XCTAssertTrue(context.isIncluded("/tmp/StrictSwiftDirectoryScopeFixture/Sources/App.swift"))
        XCTAssertTrue(context.isIncluded("/tmp/StrictSwiftDirectoryScopeFixture/Sources/Feature/View.swift"))
        XCTAssertFalse(context.isIncluded("/tmp/StrictSwiftDirectoryScopeFixture/OtherSources/App.swift"))
        XCTAssertFalse(context.isIncluded("/tmp/StrictSwiftDirectoryScopeFixture/Sources/Generated/API.swift"))
    }

    func testAnalysisContextReturnsFilesInDeterministicPathOrder() throws {
        let later = try makeSourceFile(name: "Z.swift", source: "let z = 1\n")
        let earlier = try makeSourceFile(name: "A.swift", source: "let a = 1\n")
        let context = AnalysisContext(
            configuration: Configuration(),
            projectRoot: earlier.url.deletingLastPathComponent()
        )

        context.addSourceFile(later)
        context.addSourceFile(earlier)

        XCTAssertEqual(
            context.allSourceFiles.map { $0.url.path },
            [earlier.url.path, later.url.path].sorted()
        )
        XCTAssertEqual(context.canonicalSourceFile?.url, context.allSourceFiles.first?.url)
    }

    func testAnalysisContextInvalidatesSourceDerivedStateWhenAddingAFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-context-state-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { await removeTemporaryItem(at: directory) }

        func sourceFile(named name: String, source: String) throws -> SourceFile {
            let url = directory.appendingPathComponent(name)
            try source.write(to: url, atomically: true, encoding: .utf8)
            return try SourceFile(url: url)
        }

        let first = try sourceFile(named: "First.swift", source: "struct First {}\n")
        let second = try sourceFile(
            named: "Second.swift",
            source: "@PerformanceCritical func second() {}\nstruct Second {}\n"
        )
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: directory)
        context.addSourceFile(first)

        XCTAssertEqual(context.globalGraph().symbols(named: "First").count, 1)
        XCTAssertTrue(context.annotationTracker().scopes(for: .performanceCritical).isEmpty)
        let initialSnapshotSHA256 = context.ownershipMemorySnapshot().sourceSnapshotSHA256

        context.addSourceFile(second)

        XCTAssertEqual(context.globalGraph().symbols(named: "Second").count, 1)
        XCTAssertEqual(
            context.annotationTracker().scopes(for: .performanceCritical).map(\.targetName),
            ["second"]
        )
        XCTAssertNotEqual(
            context.ownershipMemorySnapshot().sourceSnapshotSHA256,
            initialSnapshotSHA256
        )
    }


    func testDefaultRegistryIsCanonicalAndContainsNoRetiredRules() {
        let descriptors = RuleEngine.defaultRegistry.descriptors
        let identifiers = descriptors.map(\.id)

        XCTAssertEqual(identifiers, identifiers.sorted())
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
        XCTAssertTrue(identifiers.allSatisfy { !$0.contains("_") })
        XCTAssertFalse(identifiers.contains("architectural-health"))
        XCTAssertFalse(identifiers.contains("notification-observer"))
        XCTAssertFalse(identifiers.contains("swiftui-stateobject-init"))
        XCTAssertFalse(identifiers.contains("versioned-type"))
        XCTAssertEqual(identifiers.filter { $0 == "task-detached" }.count, 1)

        for identifier in [
            "circular-dependency", "layered-dependencies", "module-boundary",
            "import-direction", "foundation-in-core", "file-family-drift"
        ] {
            let descriptor = RuleEngine.defaultRegistry.descriptor(for: identifier)
            XCTAssertEqual(descriptor?.evidence, .deterministic)
            XCTAssertEqual(descriptor?.provenance, .projectGraph)
        }
        for identifier in ["coupling-metrics", "dead-code", "file-fragmentation"] {
            let descriptor = RuleEngine.defaultRegistry.descriptor(for: identifier)
            XCTAssertEqual(descriptor?.evidence, .advisory)
            XCTAssertEqual(descriptor?.provenance, .projectGraph)
            XCTAssertEqual(descriptor?.requiredCapabilities, [.syntax, .projectGraph])
        }
        XCTAssertEqual(
            RuleEngine.defaultRegistry.descriptor(for: "deprecated-api")?.requiredCapabilities,
            [.compiler]
        )
        for identifier in [
            "apple-build-configuration", "apple-bundle-resource",
            "apple-persistence-configuration", "apple-privacy-metadata",
            "apple-target-capability"
        ] {
            let descriptor = RuleEngine.defaultRegistry.descriptor(for: identifier)
            XCTAssertEqual(descriptor?.evidence, .deterministic)
            XCTAssertEqual(descriptor?.provenance, .projectGraph)
            XCTAssertEqual(descriptor?.requiredCapabilities, [.projectEvidence])
            XCTAssertEqual(descriptor?.enabledByDefault, false)
        }
        for identifier in ["api-availability", "app-extension-api"] {
            let descriptor = RuleEngine.defaultRegistry.descriptor(for: identifier)
            XCTAssertEqual(descriptor?.evidence, .deterministic)
            XCTAssertEqual(descriptor?.provenance, .compiler)
            XCTAssertEqual(descriptor?.requiredCapabilities, [.compiler])
            XCTAssertEqual(descriptor?.enabledByDefault, false)
        }
    }

    func testRegistryRejectsDuplicateIdentifierAndType() throws {
        XCTAssertThrowsError(try RuleRegistry(rules: [RegistryRuleA(), RegistryRuleB()])) { error in
            XCTAssertEqual(error as? RuleRegistryError, .duplicateIdentifier("registry-test"))
        }
        XCTAssertThrowsError(try RuleRegistry(rules: [RegistryRuleA(), RegistryRuleA()])) { error in
            guard case .duplicateRuleType = error as? RuleRegistryError else {
                return XCTFail("Expected duplicate rule type, got \(error)")
            }
        }
    }

    func testRegistryRejectsIncoherentPublishedDescriptors() {
        XCTAssertThrowsError(try RuleRegistry(rules: [MismatchedDescriptorRule()])) { error in
            XCTAssertEqual(
                error as? RuleDescriptorValidationError,
                .identifierMismatch(
                    ruleId: "registry-mismatched-rule",
                    descriptorId: "registry-other-rule"
                )
            )
        }
        XCTAssertThrowsError(try RuleRegistry(rules: [DuplicateOptionDescriptorRule()])) { error in
            XCTAssertEqual(
                error as? RuleDescriptorValidationError,
                .duplicateOption(ruleId: "registry-duplicate-option", option: "threshold")
            )
        }
        XCTAssertThrowsError(try RuleRegistry(rules: [InvalidDefaultDescriptorRule()])) { error in
            XCTAssertEqual(
                error as? RuleDescriptorValidationError,
                .invalidOptionDefault(
                    ruleId: "registry-invalid-default",
                    option: "threshold",
                    expected: .integer
                )
            )
        }
    }

    func testRegistryPublishesTypedOptionDefaultsAndRoundTrips() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "cyclomatic-complexity")
        )
        let options = Dictionary(uniqueKeysWithValues: descriptor.options.map { ($0.name, $0) })
        XCTAssertEqual(options["maxComplexity"]?.defaultValue, .integerValue(10))
        XCTAssertEqual(options["checkInitializers"]?.defaultValue, .booleanValue(true))
        XCTAssertEqual(options["ignoreSingleSwitchMappings"]?.type, .boolean)
        XCTAssertEqual(
            options["ignoreSingleSwitchMappings"]?.defaultValue,
            .booleanValue(true)
        )

        let hotPath = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "hot-path-validation")
        )
        let hotPathOptions = Dictionary(uniqueKeysWithValues: hotPath.options.map { ($0.name, $0) })
        XCTAssertEqual(hotPathOptions["flagHeapAllocations"]?.defaultValue, .booleanValue(true))
        XCTAssertEqual(hotPathOptions["maxLengthInHotPath"]?.defaultValue, .integerValue(30))

        let encoded = try JSONEncoder().encode(descriptor)
        XCTAssertEqual(try JSONDecoder().decode(RuleDescriptor.self, from: encoded), descriptor)
    }

    func testPublishedCyclomaticMappingOptionIsAcceptedBySchemaValidation() throws {
        XCTAssertNoThrow(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            cyclomatic-complexity:
              parameters:
                ignoreSingleSwitchMappings: false
        """))
    }

    func testEngineAnnotatesEvidenceDeduplicatesAndAbstains() async throws {
        let sourceFile = try makeSourceFile(
            name: "Input.swift",
            source: "let value: Int? = 1\nlet unwrapped = value!\n"
        )
        let advisorySetting = RuleSpecificConfiguration(ruleId: "duplicate-advice", enabled: true)
        let base = Configuration.loadCritical()
        let configuration = Configuration(
            profile: base.profile,
            advanced: AdvancedConfiguration(ruleSettings: ["duplicate-advice": advisorySetting])
        )
        let context = AnalysisContext(configuration: configuration, projectRoot: sourceFile.url.deletingLastPathComponent())
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [ForceUnwrapRule(), ActorIsolationRule(), DuplicateAdvisoryRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        let forceUnwrap = try XCTUnwrap(findings.first { $0.ruleId == "force-unwrap" })
        let advisory = try XCTUnwrap(findings.first { $0.ruleId == "duplicate-advice" })

        XCTAssertEqual(forceUnwrap.evidence, .deterministic)
        XCTAssertEqual(forceUnwrap.provenance, .syntax)
        XCTAssertTrue(forceUnwrap.gateable)
        XCTAssertEqual(findings.filter { $0.ruleId == "duplicate-advice" }.count, 1)
        XCTAssertEqual(advisory.evidence, .advisory)
        XCTAssertFalse(advisory.gateable)
        XCTAssertEqual(context.skippedRules.map(\.ruleId), ["actor-isolation"])
        XCTAssertEqual(context.skippedRules.first?.missingCapabilities, [.compiler])
    }

    func testEngineUsesReportedFileSuppressionsForCrossFileFindings() async throws {
        let owner = try makeSourceFile(
            name: "Owner.swift",
            source: "let owner = 1\n"
        )
        let reportedFile = try makeSourceFile(
            name: "Reported.swift",
            source: "// strictswift:ignore-file cross-file-suppression -- test fixture\nlet value = 1\n"
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: owner.url.deletingLastPathComponent()
        )
        context.addSourceFile(owner)
        context.addSourceFile(reportedFile)
        let engine = try RuleEngine(rules: [
            CrossFileSuppressionRule(reportedFile: reportedFile.url)
        ])

        let findings = await engine.analyze(owner, in: context, configuration: configuration)

        XCTAssertTrue(findings.isEmpty)
    }

    func testAdvisoryRulesAreOptInByDefault() throws {
        let descriptors = RuleEngine.defaultRegistry.descriptors
        XCTAssertTrue(
            descriptors.filter {
                $0.evidence == .advisory &&
                    $0.id != "code-duplication" &&
                    $0.id != "file-fragmentation"
            }.allSatisfy { !$0.enabledByDefault }
        )
        XCTAssertEqual(
            RuleEngine.defaultRegistry.descriptor(for: "code-duplication")?.enabledByDefault,
            true
        )
        XCTAssertEqual(
            RuleEngine.defaultRegistry.descriptor(for: "file-fragmentation")?.enabledByDefault,
            true
        )
    }

    func testEveryEnabledRuleAbstainsWhenItsDeclaredCapabilityIsUnavailable() async throws {
        let sourceFile = try makeSourceFile(name: "Capabilities.swift", source: "let value = 1\n")
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine()

        await engine.recordCapabilityAbstentions(
            for: [sourceFile],
            in: context,
            configuration: configuration
        )

        let available: Set<AnalysisCapability> = [.syntax, .projectGraph]
        let expected = RuleEngine.defaultRegistry.descriptors
            .filter { $0.enabledByDefault && !$0.requiredCapabilities.isSubset(of: available) }
            .map(\.id)
            .sorted()
        XCTAssertEqual(context.skippedRules.map(\.ruleId), expected)
        XCTAssertTrue(context.skippedRules.allSatisfy { !$0.missingCapabilities.isEmpty })
    }

    func testNorthstarAdvisoryConfigurationsCannotEmitDeterministicFindings() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let names = [
            "Concurrency", "Architecture", "Performance", "Security", "Testing"
        ]
        let deterministic = RuleEngine.defaultRegistry.descriptors.filter {
            $0.evidence == .deterministic
        }

        for name in names {
            let url = repositoryRoot
                .appendingPathComponent("Acceptance")
                .appendingPathComponent("Northstar-Advisory-\(name).strictswift.yml")
            let configuration = try Configuration.load(from: url)
            for descriptor in deterministic {
                // The drift rule is inert unless the separate typed
                // recomposition section contains an explicit `enforce`
                // family; being registered does not turn inferred advice into
                // a deterministic finding.
                if descriptor.id == "file-family-drift" {
                    XCTAssertTrue(configuration.recomposition.families.isEmpty)
                    continue
                }
                let hasExplicitSetting = configuration.advanced.ruleSettings[descriptor.id] != nil
                let canRun = descriptor.enabledByDefault || hasExplicitSetting
                XCTAssertFalse(
                    canRun && configuration.configuration(
                        for: descriptor.id,
                        file: "Sources/AcceptanceFixture.swift"
                    ).enabled,
                    "\(name) advisory acceptance unexpectedly enables \(descriptor.id)"
                )
            }
        }
    }

    func testSchemaV2RejectsMissingOldUnknownAndInvalidOptions() throws {
        XCTAssertThrowsError(try loadYAML("profile: critical\n")) { error in
            XCTAssertEqual(error as? ConfigurationError, .missingSchemaVersion)
        }
        XCTAssertThrowsError(try loadYAML("schema: 1\nprofile: critical\n")) { error in
            XCTAssertEqual(error as? ConfigurationError, .unsupportedSchemaVersion(1))
        }
        XCTAssertThrowsError(try loadYAML("schema: 2\nprofile: critical-core\n"))
        XCTAssertThrowsError(try Configuration(projectEvidence: " ").validate()) { error in
            XCTAssertEqual(error as? ConfigurationError, .invalidProjectEvidencePath)
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            apple-build-configuration:
              enabled: true
              parameters:
                requiredBuildSettings:
                  - SWIFT_VERSION
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOptionValue(
                    ruleId: "apple-build-configuration",
                    option: "requiredBuildSettings",
                    expected: "entries in the form key=value"
                )
            )
        }
        XCTAssertThrowsError(try loadYAML("schema: 2\nrequredCapabilities: [syntax]\n")) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .unknownConfigurationKey("configuration.requredCapabilities")
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            function-length:
              enabld: false
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .unknownConfigurationKey("advanced.ruleSettings.function-length.enabld")
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        rules:
          performance:
            options:
              threshold: high
        """)) { error in
            guard case .invalidRuleConfiguration(let message) = error as? ConfigurationError else {
                return XCTFail("Expected invalid rule configuration, got \(error)")
            }
            XCTAssertTrue(message.contains("Category-level options"))
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            removed-rule:
              parameters: {}
        """)) { error in
            XCTAssertEqual(error as? ConfigurationError, .unknownRuleIdentifier("removed-rule"))
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            function-length:
              parameters:
                imaginaryOption: 10
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOption(ruleId: "function-length", option: "imaginaryOption")
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            cyclomatic-complexity:
              parameters:
                maxFileComplexity: 20
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOption(ruleId: "cyclomatic-complexity", option: "maxFileComplexity")
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            layered-dependencies:
              parameters:
                sourceLayerMappings:
                  - malformed
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOptionValue(
                    ruleId: "layered-dependencies",
                    option: "sourceLayerMappings",
                    expected: "entries in the form pattern=name"
                )
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            insecure-crypto:
              parameters:
                prohibitedCryptoAPIs:
                  - CryptoKit..MD5
        """))
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            coupling-metrics:
              parameters:
                instabilityThreshold: 1.5
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOptionValue(
                    ruleId: "coupling-metrics",
                    option: "instabilityThreshold",
                    expected: "a number from 0.0 through 1.0"
                )
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            function-length:
              parameters:
                maxFunctionLength: wrong
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOptionValue(ruleId: "function-length", option: "maxFunctionLength", expected: "integer")
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            insecure-crypto:
              parameters:
                prohibitedCryptoAPIs:
                  - MD5
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOptionValue(
                    ruleId: "insecure-crypto",
                    option: "prohibitedCryptoAPIs",
                    expected: "module-qualified API names"
                )
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            unsafe-documentation:
              parameters:
                operations:
                  - force-unwrap
                  - memory-rebinding
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOptionValue(
                    ruleId: "unsafe-documentation",
                    option: "operations",
                    expected: "force-cast|force-try|force-unwrap|unchecked-sendable|unsafe-bit-cast|unsafe-pointer|unsafely-unwrapped"
                )
            )
        }
        XCTAssertThrowsError(try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            assertion-coverage:
              parameters:
                assertionFunctionNames:
                  - verify.snapshot
        """)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOptionValue(
                    ruleId: "assertion-coverage",
                    option: "assertionFunctionNames",
                    expected: "unqualified Swift function identifiers"
                )
            )
        }
    }

    func testSchemaV2AcceptsConfiguredAssertionFunctionNames() throws {
        let configuration = try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            assertion-coverage:
              parameters:
                assertionFunctionNames:
                  - verifySnapshot
                  - expectEqualSequences
        """)

        XCTAssertEqual(
            configuration.configuration(for: "assertion-coverage").parameter(
                "assertionFunctionNames",
                defaultValue: [String]()
            ),
            ["verifySnapshot", "expectEqualSequences"]
        )
    }

    func testSchemaV2RejectsUnknownKeysThroughoutNestedConfiguration() {
        let cases: [(yaml: String, path: String)] = [
            ("schema: 2\nbaseline:\n  unexpected: true\n", "baseline.unexpected"),
            (
                "schema: 2\nbaseline:\n  violations:\n    - unexpected: true\n",
                "baseline.violations[0].unexpected"
            ),
            ("schema: 2\nrules:\n  unknown: {}\n", "rules.unknown"),
            ("schema: 2\nrules:\n  safety:\n    unexpected: true\n", "rules.safety.unexpected"),
            ("schema: 2\nadvanced:\n  unexpected: true\n", "advanced.unexpected"),
            (
                "schema: 2\nadvanced:\n  ruleSettings:\n    force-unwrap:\n      unexpected: true\n",
                "advanced.ruleSettings.force-unwrap.unexpected"
            ),
            (
                "schema: 2\nadvanced:\n  ruleSettings:\n    force-unwrap:\n      filePatterns:\n        unexpected: true\n",
                "advanced.ruleSettings.force-unwrap.filePatterns.unexpected"
            ),
            (
                "schema: 2\nadvanced:\n  conditionalSettings:\n    - unexpected: true\n",
                "advanced.conditionalSettings[0].unexpected"
            ),
            (
                "schema: 2\nadvanced:\n  conditionalSettings:\n    - ruleOverrides:\n        force-unwrap:\n          unexpected: true\n",
                "advanced.conditionalSettings[0].ruleOverrides.force-unwrap.unexpected"
            ),
            (
                "schema: 2\nadvanced:\n  thresholds:\n    unexpected: true\n",
                "advanced.thresholds.unexpected"
            ),
            (
                "schema: 2\nadvanced:\n  performanceSettings:\n    unexpected: true\n",
                "advanced.performanceSettings.unexpected"
            ),
            (
                "schema: 2\nadvanced:\n  scopeSettings:\n    unexpected: true\n",
                "advanced.scopeSettings.unexpected"
            ),
            (
                "schema: 2\nadvanced:\n  scopeSettings:\n    roleMappings:\n      - unexpected: true\n",
                "advanced.scopeSettings.roleMappings[0].unexpected"
            ),
            ("schema: 2\nrecomposition:\n  unexpected: true\n", "recomposition.unexpected"),
            (
                "schema: 2\nrecomposition:\n  families:\n    - unexpected: true\n",
                "recomposition.families[0].unexpected"
            ),
            (
                "schema: 2\nrecomposition:\n  verification:\n    unexpected: true\n",
                "recomposition.verification.unexpected"
            ),
            (
                "schema: 2\nrecomposition:\n  verification:\n    commands:\n      - unexpected: true\n",
                "recomposition.verification.commands[0].unexpected"
            )
        ]

        for testCase in cases {
            XCTAssertThrowsError(try loadYAML(testCase.yaml), testCase.path) { error in
                XCTAssertEqual(
                    error as? ConfigurationError,
                    .unknownConfigurationKey(testCase.path)
                )
            }
        }
    }

    func testConfigurationProfileOverrideIsExplicitAndNotSilentlyIgnored() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configurationURL = directory.appendingPathComponent(".strictswift.yml")
        try "schema: 2\nprofile: library\n".write(
            to: configurationURL,
            atomically: true,
            encoding: .utf8
        )

        let fileProfile = try Configuration.load(
            from: configurationURL,
            profile: .critical
        )
        XCTAssertEqual(fileProfile.profile, .library)

        let commandLineOverride = try Configuration.load(
            from: configurationURL,
            profile: .critical,
            overrideProfile: true
        )
        XCTAssertEqual(commandLineOverride.profile, .critical)
    }

    func testExplicitMissingConfigurationAndInvalidSaveAreRejected() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-missing-\(UUID().uuidString).yml")
        XCTAssertThrowsError(try Configuration.load(from: missing, profile: .standard)) { error in
            XCTAssertEqual(error as? ConfigurationError, .fileNotFound(missing.path))
        }

        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v1-save-\(UUID().uuidString).yml")
        defer { try? FileManager.default.removeItem(at: output) }
        XCTAssertThrowsError(try Configuration(schema: 1).save(to: output)) { error in
            XCTAssertEqual(error as? ConfigurationError, .unsupportedSchemaVersion(1))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))

        let embeddedBaseline = BaselineConfiguration(schemaVersion: 1)
        XCTAssertThrowsError(try Configuration(baseline: embeddedBaseline).validate()) { error in
            XCTAssertEqual(error as? BaselineError, .unsupportedSchemaVersion(1))
        }
    }

    func testStringArraysKeepTheirDeclaredConfigurationType() {
        XCTAssertEqual(
            ConfigurationValue.create(["one", "two"]),
            .stringArrayValue(["one", "two"])
        )
    }

    func testAnalyzerRejectsInvalidProgrammaticRuleOptionsBeforeFileIO() async {
        var configuration = Configuration()
        configuration.setRuleParameter("function-length", "obsoleteOption", value: true)
        let analyzer = Analyzer(configuration: configuration)

        do {
            _ = try await analyzer.analyzeDetailed(paths: [])
            XCTFail("Expected invalid programmatic configuration to be rejected")
        } catch {
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleOption(ruleId: "function-length", option: "obsoleteOption")
            )
        }
    }
}
