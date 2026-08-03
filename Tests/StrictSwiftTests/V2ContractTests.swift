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

    func testRegistryPublishesTypedOptionDefaultsAndRoundTrips() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "cyclomatic-complexity")
        )
        let options = Dictionary(uniqueKeysWithValues: descriptor.options.map { ($0.name, $0) })
        XCTAssertEqual(options["maxComplexity"]?.defaultValue, .integerValue(10))
        XCTAssertEqual(options["checkInitializers"]?.defaultValue, .booleanValue(true))

        let hotPath = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "hot-path-validation")
        )
        let hotPathOptions = Dictionary(uniqueKeysWithValues: hotPath.options.map { ($0.name, $0) })
        XCTAssertEqual(hotPathOptions["flagHeapAllocations"]?.defaultValue, .booleanValue(true))
        XCTAssertEqual(hotPathOptions["maxLengthInHotPath"]?.defaultValue, .integerValue(30))

        let encoded = try JSONEncoder().encode(descriptor)
        XCTAssertEqual(try JSONDecoder().decode(RuleDescriptor.self, from: encoded), descriptor)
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
                    expected: "force-cast|force-try|force-unwrap|unsafe-bit-cast|unsafe-pointer|unsafely-unwrapped"
                )
            )
        }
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

    func testJSONSchemaCarriesEvidenceCapabilitiesAndSkips() throws {
        let finding = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Force unwrap",
            location: Location(file: URL(fileURLWithPath: "/tmp/Input.swift"), line: 1, column: 1),
            evidence: .deterministic,
            provenance: .syntax,
            matchedConstruct: "value!",
            supportingContext: ["operator": "!"]
        )
        let metadata = AnalysisMetadata(
            semanticMode: .off,
            modeSource: "test",
            capabilities: [.syntax, .projectGraph],
            skippedRules: [
                SkippedRule(
                    ruleId: "actor-isolation",
                    missingCapabilities: [.compiler],
                    reason: "compiler unavailable"
                )
            ]
        )

        let output = try JSONReporter().generateReport([finding], metadata: metadata)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any]
        )
        let findings = try XCTUnwrap(object["violations"] as? [[String: Any]])

        XCTAssertEqual(object["schemaVersion"] as? Int, 3)
        XCTAssertEqual(object["format"] as? String, "strictswift-json")
        XCTAssertEqual(object["capabilities"] as? [String], ["project-graph", "syntax"])
        XCTAssertEqual(findings.first?["evidence"] as? String, "deterministic")
        XCTAssertEqual(findings.first?["provenance"] as? String, "syntax")
        XCTAssertEqual(findings.first?["gateable"] as? Bool, true)
        XCTAssertEqual(findings.first?["matchedConstruct"] as? String, "value!")
        XCTAssertEqual((object["skippedRules"] as? [[String: Any]])?.count, 1)
        let summary = try XCTUnwrap(object["summary"] as? [String: Any])
        XCTAssertEqual(summary["gateableErrors"] as? Int, 1)
        XCTAssertEqual(summary["advisory"] as? Int, 0)
    }

    func testStableFindingIdentifierUsesOneCrossPlatformAlgorithm() {
        let finding = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Force unwrap",
            location: Location(
                file: URL(fileURLWithPath: "/workspace/Input.swift"),
                line: 7,
                column: 3
            )
        )

        XCTAssertEqual(finding.stableId, "16c7c89e6111e5b5")
    }

    func testEveryReporterCanonicalizesFindingOrder() throws {
        let later = Violation(
            ruleId: "force-try",
            category: .safety,
            severity: .error,
            message: "later",
            location: Location(file: URL(fileURLWithPath: "/tmp/Z.swift"), line: 2, column: 1),
            evidence: .deterministic
        )
        let earlier = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "earlier",
            location: Location(file: URL(fileURLWithPath: "/tmp/A.swift"), line: 1, column: 1),
            evidence: .deterministic
        )
        let metadata = AnalysisMetadata(
            semanticMode: .off,
            modeSource: "test",
            skippedRules: [
                SkippedRule(ruleId: "z-rule", missingCapabilities: [.compiler], reason: "z"),
                SkippedRule(ruleId: "a-rule", missingCapabilities: [.compiler], reason: "a")
            ]
        )
        let reporters: [Reporter] = [
            JSONReporter(), AgentReporter(), SARIFReporter(pretty: false),
            XcodeReporter(), HumanReporter()
        ]

        for reporter in reporters {
            XCTAssertEqual(
                try reporter.generateReport([later, earlier], metadata: metadata),
                try reporter.generateReport([earlier, later], metadata: metadata)
            )
        }
    }

    func testHumanReporterNeverRendersAdvisoryAsAnError() throws {
        let advisory = Violation(
            ruleId: "dead-code",
            category: .architecture,
            severity: .error,
            message: "Review candidate",
            location: Location(file: URL(fileURLWithPath: "/tmp/Input.swift"), line: 1, column: 1),
            evidence: .advisory,
            provenance: .syntax
        )

        let report = try HumanReporter().generateReport([advisory])
        XCTAssertTrue(report.contains("WARNING [ADVISORY; ARCHITECTURE.dead-code]"))
        XCTAssertFalse(report.contains("ERROR ["))
        XCTAssertTrue(report.contains("1 advisory"))
    }

    func testInitialAutomaticFixAllowlistIsEmpty() {
        let fix = StructuredFix(
            title: "Equivalent edit",
            kind: .replace,
            edits: [],
            safety: .equivalent,
            ruleId: "force-unwrap"
        )

        XCTAssertTrue(AutomaticFixPolicy.allowlistedRuleIDs.isEmpty)
        XCTAssertFalse(AutomaticFixPolicy.canApply(fix))
    }

    func testInitialFixWriterRejectsCallerConstructedChanges() async throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v2-no-write-\(UUID().uuidString).swift")
        try "let value = 1\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        let syntheticResult = FixApplicationResult(
            file: file,
            appliedCount: 1,
            skippedCount: 0,
            originalContent: "let value = 1\n",
            modifiedContent: "let value = 2\n",
            appliedFixes: [],
            skippedFixes: []
        )

        do {
            try await FixApplier().writeResults([syntheticResult])
            XCTFail("The empty v2 allowlist must reject every filesystem write")
        } catch {
            XCTAssertTrue(error is FixError)
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "let value = 1\n")
    }

    func testBaselineFingerprintIsPortableAcrossProjectRoots() {
        let first = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Force unwrap",
            location: Location(file: URL(fileURLWithPath: "/checkout-a/Sources/Input.swift"), line: 3, column: 1)
        )
        let second = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Force unwrap",
            location: Location(file: URL(fileURLWithPath: "/checkout-b/Sources/Input.swift"), line: 3, column: 1)
        )

        let firstFingerprint = ViolationFingerprint(
            violation: first,
            projectRoot: URL(fileURLWithPath: "/checkout-a")
        )
        let secondFingerprint = ViolationFingerprint(
            violation: second,
            projectRoot: URL(fileURLWithPath: "/checkout-b")
        )
        XCTAssertEqual(firstFingerprint, secondFingerprint)
    }

    func testLiteralTimeoutRuleDoesNotMistakeShadowedSleepFunction() async throws {
        let sourceFile = try makeSourceFile(
            name: "TimeoutTests.swift",
            source: """
            func sleep(_ seconds: Double) {}
            sleep(999)
            Thread.sleep(forTimeInterval: 10)
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(configuration: configuration, projectRoot: sourceFile.url.deletingLastPathComponent())
        let findings = await AsyncTestTimeoutRule().analyze(sourceFile, in: context)

        XCTAssertEqual(findings.count, 1)
        guard let finding = findings.first else {
            return XCTFail("Expected the qualified Thread.sleep call to be reported")
        }
        XCTAssertTrue(finding.message.contains("10.0s"))
    }

    func testProhibitedCryptoRuleDoesNotFallBackToShadowedName() async throws {
        let sourceFile = try makeSourceFile(
            name: "Crypto.swift",
            source: "func MD5() {}\nMD5()\n"
        )
        let settings = RuleSpecificConfiguration(
            ruleId: "insecure-crypto",
            parameters: [
                "prohibitedCryptoAPIs": .stringArrayValue(["CryptoKit.MD5"])
            ]
        )
        let configuration = Configuration(
            profile: .critical,
            advanced: AdvancedConfiguration(ruleSettings: ["insecure-crypto": settings])
        )
        let projectRoot = sourceFile.url.deletingLastPathComponent()
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        context.addSourceFile(sourceFile)
        let resolver = SemanticTypeResolver(mode: .off, sourceKitClient: nil, projectRoot: projectRoot)
        context.setSemanticResolver(
            resolver,
            config: SemanticModeResolver.ResolvedConfiguration(
                effectiveMode: .hybrid,
                isStrict: true,
                modeSource: .projectYAML,
                degradation: nil,
                checkedSources: []
            )
        )
        let engine = try RuleEngine(rules: [InsecureCryptoRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertTrue(findings.isEmpty)
        XCTAssertTrue(context.skippedRules.isEmpty)
    }

    func testProhibitedCryptoRequiresAnExactAuthoritativeDeclaration() async throws {
        let sourceFile = try makeSourceFile(name: "Crypto.swift", source: "MD5()\n")
        let settings = RuleSpecificConfiguration(
            ruleId: "insecure-crypto",
            enabled: true,
            severity: .error,
            parameters: [
                "prohibitedCryptoAPIs": .stringArrayValue(["CryptoKit.Insecure.MD5"])
            ]
        )
        let configuration = Configuration(
            profile: .critical,
            advanced: AdvancedConfiguration(ruleSettings: ["insecure-crypto": settings])
        )
        let projectRoot = sourceFile.url.deletingLastPathComponent()
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        context.addSourceFile(sourceFile)
        let resolver = SemanticTypeResolver(mode: .full, sourceKitClient: nil, projectRoot: projectRoot)
        let reference = SemanticTypeResolver.ReferenceLocation(
            file: sourceFile.url.path,
            line: 1,
            column: 1,
            identifier: "MD5"
        )
        await resolver.registerAuthoritativeResolutions([
            reference: SemanticTypeResolver.ResolvedType(
                fullyQualifiedName: "CryptoKit.Insecure.MD5.Type",
                moduleName: "CryptoKit",
                declarationUSR: "s:9CryptoKit8InsecureO3MD5V",
                declarationName: "MD5",
                declarationText: "struct MD5",
                isInternal: false,
                kind: .struct,
                confidence: 1.0,
                source: .sourceKit
            )
        ])
        context.setSemanticResolver(
            resolver,
            config: SemanticModeResolver.ResolvedConfiguration(
                effectiveMode: .full,
                isStrict: true,
                modeSource: .projectYAML,
                degradation: nil,
                checkedSources: []
            )
        )
        let engine = try RuleEngine(rules: [InsecureCryptoRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.evidence, .deterministic)
        XCTAssertEqual(finding.provenance, .semantic)
        XCTAssertTrue(finding.gateable)
        XCTAssertEqual(finding.supportingContext["declarationUSR"], "s:9CryptoKit8InsecureO3MD5V")
        XCTAssertEqual(finding.location.line, 1)
        XCTAssertEqual(finding.location.column, 1)
    }

    func testProhibitedCryptoAbstainsForSameNamedDeclarationInAnotherScope() async throws {
        let sourceFile = try makeSourceFile(name: "Crypto.swift", source: "MD5()\n")
        let settings = RuleSpecificConfiguration(
            ruleId: "insecure-crypto",
            enabled: true,
            severity: .error,
            parameters: [
                "prohibitedCryptoAPIs": .stringArrayValue(["CryptoKit.Insecure.MD5"])
            ]
        )
        let configuration = Configuration(
            profile: .critical,
            advanced: AdvancedConfiguration(ruleSettings: ["insecure-crypto": settings])
        )
        let projectRoot = sourceFile.url.deletingLastPathComponent()
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        context.addSourceFile(sourceFile)
        let resolver = SemanticTypeResolver(mode: .full, sourceKitClient: nil, projectRoot: projectRoot)
        await resolver.registerAuthoritativeResolutions([
            SemanticTypeResolver.ReferenceLocation(
                file: sourceFile.url.path,
                line: 1,
                column: 1,
                identifier: "MD5"
            ): SemanticTypeResolver.ResolvedType(
                fullyQualifiedName: "CryptoKit.Other.MD5.Type",
                moduleName: "CryptoKit",
                declarationUSR: "s:9CryptoKit5OtherO3MD5V",
                declarationName: "MD5",
                isInternal: false,
                kind: .struct,
                confidence: 1.0,
                source: .sourceKit
            )
        ])
        context.setSemanticResolver(
            resolver,
            config: SemanticModeResolver.ResolvedConfiguration(
                effectiveMode: .full,
                isStrict: true,
                modeSource: .projectYAML,
                degradation: nil,
                checkedSources: []
            )
        )
        let engine = try RuleEngine(rules: [InsecureCryptoRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertTrue(findings.isEmpty)
    }

    func testStandardAPISpellingRulesIgnoreUserDefinedMethods() async throws {
        let sourceFile = try makeSourceFile(
            name: "Output.swift",
            source: """
            struct Logger {
                func print(_ message: String) {}
                func fatalError() {}
            }
            let logger = Logger()
            logger.print("local")
            logger.fatalError()
            Swift.print("console")
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(configuration: configuration, projectRoot: sourceFile.url.deletingLastPathComponent())
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [PrintInProductionRule(), FatalErrorRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertEqual(findings.map(\.ruleId), ["print-in-production"])
        XCTAssertEqual(findings.first?.matchedConstruct, "Swift.print(\"console\")")
    }

    func testProductionOutputPolicyExcludesOnlyExactDebugClauses() async throws {
        let sourceFile = try makeSourceFile(
            name: "Output.swift",
            source: """
            #if DEBUG
            Swift.print("debug only")
            #else
            Swift.print("production")
            #endif
            #if DEBUG || INTERNAL
            Swift.print("not proven debug-only")
            #endif
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [PrintInProductionRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertEqual(findings.count, 2)
        XCTAssertEqual(
            findings.compactMap(\.matchedConstruct),
            ["Swift.print(\"production\")", "Swift.print(\"not proven debug-only\")"]
        )
    }

    func testExactSyntaxPoliciesDoNotDuplicateOrHonorImplicitMagicComments() async throws {
        let sourceFile = try makeSourceFile(
            name: "Policy.swift",
            source: """
            let optional: String? = "value"
            let count = optional!.count
            let value: Any = "value"
            // guaranteed known type
            let cast = value as! String
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [ForceUnwrapRule(), ForceCastRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertEqual(findings.filter { $0.ruleId == "force-unwrap" }.count, 1)
        XCTAssertEqual(findings.filter { $0.ruleId == "force-cast" }.count, 1)
    }

    func testExplicitSyntaxFindingsCarryTheExactMultilineConstruct() async throws {
        let sourceFile = try makeSourceFile(
            name: "MultilinePolicy.swift",
            source: """
            let value = makeOptional(
                argument: 1
            )!
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [ForceUnwrapRule(), UnsafeDocumentationRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        let expected = """
            makeOptional(
                argument: 1
            )!
            """
        XCTAssertEqual(findings.count, 2)
        XCTAssertTrue(findings.allSatisfy { $0.matchedConstruct == expected })
    }

    func testConfiguredProjectPoliciesUseExactMappingsAndEdges() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v2-project-policy-\(UUID().uuidString)", isDirectory: true)
        let moduleA = root.appendingPathComponent("Modules/A/A.swift")
        let moduleB = root.appendingPathComponent("Modules/B/B.swift")
        let uiFile = root.appendingPathComponent("Sources/UI/View.swift")
        try FileManager.default.createDirectory(
            at: moduleA.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: moduleB.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: uiFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "import B\nstruct AType {}\n".write(to: moduleA, atomically: true, encoding: .utf8)
        try "import A\nstruct BType {}\n".write(to: moduleB, atomically: true, encoding: .utf8)
        try "import DataKit\nstruct DatabaseView {}\n".write(
            to: uiFile,
            atomically: true,
            encoding: .utf8
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let circularSettings = RuleSpecificConfiguration(
            ruleId: "circular-dependency",
            parameters: [
                "sourceModuleMappings": .stringArrayValue([
                    "Modules/A/**=A", "Modules/B/**=B"
                ])
            ]
        )
        let layerSettings = RuleSpecificConfiguration(
            ruleId: "layered-dependencies",
            parameters: [
                "sourceLayerMappings": .stringArrayValue(["Sources/UI/**=ui"]),
                "moduleLayerMappings": .stringArrayValue(["DataKit=data"]),
                "forbiddenLayerDependencies": .stringArrayValue(["ui->data"])
            ]
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "circular-dependency": circularSettings,
                    "layered-dependencies": layerSettings
                ]
            )
        )
        let files = try [moduleA, moduleB, uiFile].map { try SourceFile(url: $0) }
        let context = AnalysisContext(configuration: configuration, projectRoot: root)
        files.forEach(context.addSourceFile)
        let engine = try RuleEngine(
            rules: [CircularDependencyGraphRule(), EnhancedLayeredDependenciesRule()]
        )

        let findings = await engine.analyze(files, in: context, configuration: configuration)
        XCTAssertEqual(findings.filter { $0.ruleId == "circular-dependency" }.count, 1)
        XCTAssertEqual(findings.filter { $0.ruleId == "layered-dependencies" }.count, 1)
        XCTAssertTrue(findings.allSatisfy { $0.gateable && $0.provenance == .projectGraph })
        XCTAssertTrue(findings.contains { $0.matchedConstruct == "import DataKit" })
    }

    func testImportPolicyTreatsSelectiveImportAsItsOwningModule() async throws {
        let sourceFile = try makeSourceFile(
            name: "SelectiveImport.swift",
            source: """
            import struct Foundation.Date
            import FoundationExtras
            """
        )
        let settings = RuleSpecificConfiguration(
            ruleId: "import-direction",
            enabled: true,
            severity: .error,
            parameters: ["forbiddenImports": .stringArrayValue(["Foundation"])]
        )
        let configuration = Configuration(
            profile: .critical,
            advanced: AdvancedConfiguration(ruleSettings: ["import-direction": settings])
        )
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: sourceFile.url.deletingLastPathComponent()
        )
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [ImportDirectionRule()])

        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.location.line, 1)
        XCTAssertEqual(findings.first?.matchedConstruct, "import struct Foundation.Date")
        XCTAssertEqual(findings.first?.supportingContext["module"], "Foundation")
    }

    func testRuleFilePatternsControlApplicableSources() async throws {
        let excluded = try makeSourceFile(
            name: "StrictSwiftCLICommand.swift",
            source: "let value: Int? = 1\n_ = value!\n"
        )
        let included = try makeSourceFile(
            name: "StrictSwiftCoreValue.swift",
            source: "let value: Int? = 1\n_ = value!\n"
        )
        let settings = RuleSpecificConfiguration(
            ruleId: "force-unwrap",
            filePatterns: FilePatternConfiguration(exclude: ["StrictSwiftCLICommand.swift"])
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(ruleSettings: ["force-unwrap": settings])
        )
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: included.url.deletingLastPathComponent()
        )
        context.addSourceFile(excluded)
        context.addSourceFile(included)
        let engine = try RuleEngine(rules: [ForceUnwrapRule()])

        XCTAssertFalse(
            configuration.shouldAnalyze(ruleId: "force-unwrap", file: excluded.url.path)
        )
        XCTAssertTrue(
            configuration.shouldAnalyze(ruleId: "force-unwrap", file: included.url.path)
        )

        let findings = await engine.analyze(
            [excluded, included],
            in: context,
            configuration: configuration
        )
        XCTAssertEqual(findings.map(\.location.file), [included.url])
    }

    func testRuleFilePatternsDecodePartialOverridesWithDefaults() throws {
        let configuration = try loadYAML("""
        schema: 2
        advanced:
          ruleSettings:
            print-in-production:
              filePatterns:
                exclude:
                  - Sources/StrictSwiftCLI/
        """)

        let patterns = try XCTUnwrap(
            configuration.advanced.ruleSettings["print-in-production"]?.filePatterns
        )
        XCTAssertEqual(patterns.include, [])
        XCTAssertEqual(patterns.exclude, ["Sources/StrictSwiftCLI/"])
        XCTAssertFalse(patterns.excludeTestFiles)
        XCTAssertTrue(patterns.excludeGeneratedFiles)
    }

    private func makeSourceFile(name: String, source: String) throws -> SourceFile {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v2-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try source.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try SourceFile(url: url)
    }

    private func loadYAML(_ yaml: String) throws -> Configuration {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-v2-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(".strictswift.yml")
        try yaml.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: directory) }
        return try Configuration.load(from: url)
    }
}

private struct RegistryRuleA: Rule {
    let id = "registry-test"
    let name = "Registry A"
    let description = "Registry fixture"
    let category = RuleCategory.safety
    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] { [] }
}

private struct RegistryRuleB: Rule {
    let id = "registry-test"
    let name = "Registry B"
    let description = "Registry fixture"
    let category = RuleCategory.safety
    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] { [] }
}

private struct DuplicateAdvisoryRule: Rule {
    let id = "duplicate-advice"
    let name = "Duplicate advice"
    let description = "Deduplication fixture"
    let category = RuleCategory.architecture

    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let finding = Violation(
            ruleId: id,
            category: category,
            severity: .error,
            message: "Review this construct",
            location: Location(file: sourceFile.url, line: 1, column: 1)
        )
        return [finding, finding]
    }
}

private struct CrossFileSuppressionRule: Rule {
    let id = "cross-file-suppression"
    let name = "Cross-file suppression"
    let description = "Cross-file suppression fixture"
    let category = RuleCategory.architecture
    let reportedFile: URL

    func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        [
            Violation(
                ruleId: id,
                category: category,
                severity: .warning,
                message: "Review the reported file",
                location: Location(file: reportedFile, line: 2, column: 1)
            )
        ]
    }
}
