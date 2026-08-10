import Foundation
@testable import SwiftAssistCore
import XCTest

final class ConfigurationTests: XCTestCase {
    func testConfigurationRejectsOversizedDocumentBeforeDecoding() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-oversized-config-\(UUID().uuidString)")
        let url = directory.appendingPathComponent(".swiftassist.yml")
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeSparseFile(
            at: url,
            byteCount: StructuredDocumentLimits.control + 1
        )

        XCTAssertThrowsError(try Configuration.load(from: url)) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .documentTooLarge(StructuredDocumentLimits.control)
            )
        }
    }

    func testProfileLoading() {
        let config = Profile.critical.configuration

        XCTAssertEqual(config.profile, .critical)
        XCTAssertEqual(config.rules.memory.severity, .error)
        XCTAssertEqual(config.rules.concurrency.severity, .error)
        XCTAssertEqual(config.rules.safety.severity, .error)
        XCTAssertEqual(config.rules.performance.severity, .warning)
    }

    func testConfigurationValidation() {
        var config = Configuration.default

        // Valid configuration should not throw
        XCTAssertNoThrow(try config.validate())

        // Invalid maxJobs should throw
        config = Configuration(maxJobs: 0)
        XCTAssertThrowsError(try config.validate()) { error in
            XCTAssertEqual(error as? ConfigurationError, .invalidMaxJobs)
        }

        config = Configuration(semanticBuildPath: "  \n")
        XCTAssertThrowsError(try config.validate()) { error in
            XCTAssertEqual(error as? ConfigurationError, .invalidSemanticBuildPath)
        }
    }

    func testTypedArrayParameterRejectsPartialConversion() {
        let configuration = RuleSpecificConfiguration(
            ruleId: "fixture",
            parameters: [
                "values": .arrayValue([
                    .integerValue(1),
                    .stringValue("not-an-integer"),
                    .integerValue(3),
                ]),
            ]
        )

        let values: [Int] = configuration.parameter("values", defaultValue: [99])

        XCTAssertEqual(values, [99])
    }

    func testPartialGlobalThresholdsUseDefaultsForOmittedValues() throws {
        let configuration = try loadConfiguration(
            """
            schema: 2
            advanced:
              thresholds:
                maxCyclomaticComplexity: 7
            """
        )

        XCTAssertEqual(configuration.advanced.thresholds.maxCyclomaticComplexity, 7)
        XCTAssertEqual(configuration.advanced.thresholds.maxMethodLength, 50)
        XCTAssertEqual(configuration.advanced.thresholds.maxNestingDepth, 5)
        XCTAssertEqual(configuration.advanced.thresholds.maxParameterCount, 5)
        XCTAssertEqual(configuration.advanced.thresholds.maxPropertyCount, 20)
        XCTAssertEqual(configuration.advanced.thresholds.maxFileLength, 400)
    }

    func testGlobalThresholdsRouteOnlyToOwningRegisteredRuleOptions() throws {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                thresholds: ThresholdConfiguration(
                    maxCyclomaticComplexity: 7,
                    maxMethodLength: 31,
                    maxTypeComplexity: 99,
                    maxNestingDepth: 4,
                    maxParameterCount: 6,
                    maxPropertyCount: 12,
                    maxFileLength: 222
                )
            )
        )
        let expected: [(ruleID: String, option: String, value: Int)] = [
            ("cyclomatic-complexity", "maxComplexity", 7),
            ("file-length", "maxFileLength", 222),
            ("function-length", "maxFunctionLength", 31),
            ("god-class", "maxProperties", 12),
            ("nesting-depth", "maxNestingDepth", 4),
            ("parameter-count", "maxParameterCount", 6),
        ]

        for item in expected {
            let descriptor = try XCTUnwrap(
                RuleEngine.defaultRegistry.descriptor(for: item.ruleID),
                "Missing registered rule \(item.ruleID)"
            )
            XCTAssertTrue(descriptor.options.contains { $0.name == item.option })
            XCTAssertEqual(
                configuration.configuration(for: item.ruleID)
                    .parameter(item.option, defaultValue: -1),
                item.value
            )
        }

        for descriptor in RuleEngine.defaultRegistry.descriptors {
            let acceptedOptions = Set(descriptor.options.map(\.name))
            let effectiveOptions = Set(
                configuration.configuration(for: descriptor.id).parameters.keys
            )
            XCTAssertTrue(
                effectiveOptions.isSubset(of: acceptedOptions),
                "\(descriptor.id) received undeclared options: " +
                    effectiveOptions.subtracting(acceptedOptions).sorted().joined(separator: ", ")
            )
            XCTAssertNil(
                configuration.configuration(for: descriptor.id)
                    .parameters["maxTypeComplexity"]
            )
        }

        XCTAssertEqual(
            configuration.configuration(for: "god-class")
                .parameter("maxLines", defaultValue: 200),
            200,
            "File length must not masquerade as per-type source length"
        )
    }

    func testSemanticBuildPathRoundTripsAndResolvesFromProjectRoot() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-config-\(UUID().uuidString)", isDirectory: true)
        let configurationURL = directory.appendingPathComponent(".swiftassist.yml")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let original = Configuration(semanticBuildPath: "../external-build")
        try original.save(to: configurationURL)
        let loaded = try Configuration.load(from: configurationURL)

        XCTAssertEqual(loaded.semanticBuildPath, "../external-build")
        XCTAssertEqual(
            loaded.resolvedSemanticBuildPath(projectRoot: directory),
            directory.appendingPathComponent("../external-build", isDirectory: true)
                .standardizedFileURL
        )
        XCTAssertEqual(
            loaded.withAnalysisScope(.production, testPolicy: nil).semanticBuildPath,
            "../external-build"
        )
    }

    func testConfigurationMerging() throws {
        let merged = try Configuration.load(from: nil, profile: .critical)
        XCTAssertNotEqual(merged.include.count, 0)
    }

    func testProfileCategorySeverityControlsEffectiveRuleSeverity() {
        let critical = Profile.critical.configuration
        let appleApp = Profile.appleApp.configuration

        XCTAssertEqual(critical.configuration(for: "force-unwrap").severity, .error)
        XCTAssertEqual(critical.configuration(for: "cyclomatic-complexity").severity, .error)
        XCTAssertEqual(appleApp.configuration(for: "arc-churn").severity, .info)
    }

    func testLibraryProfileUsesLowLevelLibraryThresholdsAndWarnings() {
        let library = Profile.library.configuration

        XCTAssertEqual(
            library.configuration(for: "file-length").parameter(
                "maxFileLength",
                defaultValue: 0
            ),
            800
        )
        XCTAssertEqual(
            library.configuration(for: "function-length").parameter(
                "maxFunctionLength",
                defaultValue: 0
            ),
            100
        )
        XCTAssertEqual(
            library.configuration(for: "parameter-count").parameter(
                "maxParameterCount",
                defaultValue: 0
            ),
            8
        )
        XCTAssertEqual(
            library.configuration(for: "cyclomatic-complexity").parameter(
                "maxComplexity",
                defaultValue: 0
            ),
            20
        )
        for ruleID in [
            "fatal-error", "force-unwrap", "force-try", "force-cast",
            "unsafe-documentation", "unimplemented-code",
        ] {
            XCTAssertEqual(library.configuration(for: ruleID).severity, .warning)
        }
        XCTAssertEqual(Profile.standard.configuration.configuration(for: "force-unwrap").severity, .error)
        XCTAssertEqual(Profile.critical.configuration.configuration(for: "fatal-error").severity, .error)
    }

    func testLibraryProfileAdvancedDefaultsSurviveConfigurationDocument() throws {
        let library = try loadConfiguration(
            """
            schema: 2
            profile: library
            """
        )

        XCTAssertEqual(
            library.configuration(for: "file-length")
                .parameter("maxFileLength", defaultValue: 0),
            800
        )
        XCTAssertEqual(
            library.configuration(for: "function-length")
                .parameter("maxFunctionLength", defaultValue: 0),
            100
        )
        XCTAssertEqual(
            library.configuration(for: "parameter-count")
                .parameter("maxParameterCount", defaultValue: 0),
            8
        )
        XCTAssertEqual(
            library.configuration(for: "cyclomatic-complexity")
                .parameter("maxComplexity", defaultValue: 0),
            20
        )
        XCTAssertEqual(library.configuration(for: "force-unwrap").severity, .warning)
        XCTAssertEqual(library.configuration(for: "fatal-error").severity, .warning)
    }

    func testLibraryProfileAdvancedDefaultsHonorExactDocumentOverrides() throws {
        let library = try loadConfiguration(
            """
            schema: 2
            profile: library
            advanced:
              thresholds:
                maxFileLength: 450
              ruleSettings:
                force-unwrap:
                  severity: error
            """
        )

        XCTAssertEqual(
            library.configuration(for: "file-length")
                .parameter("maxFileLength", defaultValue: 0),
            450
        )
        XCTAssertEqual(
            library.configuration(for: "function-length")
                .parameter("maxFunctionLength", defaultValue: 0),
            100
        )
        XCTAssertEqual(library.configuration(for: "force-unwrap").severity, .error)
        XCTAssertEqual(library.configuration(for: "fatal-error").severity, .warning)
    }

    func testRuleSpecificSeverityOverridesCategoryOnlyWhenDeclared() throws {
        let inherited = try loadConfiguration(
            """
            schema: 2
            profile: critical
            advanced:
              ruleSettings:
                cyclomatic-complexity:
                  parameters:
                    maxComplexity: 12
            """
        )
        let overridden = try loadConfiguration(
            """
            schema: 2
            profile: critical
            advanced:
              ruleSettings:
                cyclomatic-complexity:
                  severity: info
                  parameters:
                    maxComplexity: 12
            """
        )

        XCTAssertEqual(inherited.configuration(for: "cyclomatic-complexity").severity, .error)
        XCTAssertEqual(overridden.configuration(for: "cyclomatic-complexity").severity, .info)
    }

    func testConditionalSeverityOverrideDoesNotReenableDisabledRule() throws {
        let configuration = try loadConfiguration(
            """
            schema: 2
            advanced:
              ruleSettings:
                force-unwrap:
                  enabled: false
                  severity: error
              conditionalSettings:
                - name: Source downgrade
                  condition:
                    pathPattern:
                      _0: Sources/
                  ruleOverrides:
                    force-unwrap:
                      severity: info
            """
        )

        let effective = configuration.configuration(
            for: "force-unwrap",
            file: "/project/Sources/App.swift"
        )
        XCTAssertFalse(effective.enabled)
        XCTAssertEqual(effective.severity, .info)
    }

    func testConditionalOverridesApplyInPriorityOrder() {
        let condition = ConfigurationCondition.pathPattern("Sources/")
        let highPriority = ConditionalConfiguration(
            name: "High priority",
            condition: condition,
            ruleOverrides: [
                "force-unwrap": RuleSpecificConfiguration(
                    ruleId: "force-unwrap",
                    severity: .error
                )
            ],
            priority: 100
        )
        let lowPriority = ConditionalConfiguration(
            name: "Low priority",
            condition: condition,
            ruleOverrides: [
                "force-unwrap": RuleSpecificConfiguration(
                    ruleId: "force-unwrap",
                    severity: .info
                )
            ],
            priority: 0
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                conditionalSettings: [highPriority, lowPriority]
            )
        )

        XCTAssertEqual(
            configuration.configuration(
                for: "force-unwrap",
                file: "/project/Sources/App.swift"
            ).severity,
            .error
        )
    }

    func testRuleMutatorsPreserveInheritedCategorySeverity() {
        var configuration = Profile.critical.configuration

        configuration.setRuleParameter("cyclomatic-complexity", "maxComplexity", value: 12)
        configuration.enableRule("force-unwrap", enabled: false)

        XCTAssertEqual(configuration.configuration(for: "cyclomatic-complexity").severity, .error)
        XCTAssertEqual(configuration.configuration(for: "force-unwrap").severity, .error)
        XCTAssertFalse(configuration.configuration(for: "force-unwrap").enabled)
    }

    func testDuplicationCategoryParticipatesInProfileMerge() throws {
        let configuration = try loadConfiguration(
            """
            schema: 2
            profile: apple-app
            rules:
              duplication:
                severity: error
            """
        )

        XCTAssertEqual(configuration.rules.duplication.severity, .error)
        XCTAssertEqual(configuration.configuration(for: "code-duplication").severity, .error)
    }

    func testDuplicationCategoryRejectsUnsupportedOptions() {
        XCTAssertThrowsError(
            try loadConfiguration(
                """
                schema: 2
                rules:
                  duplication:
                    options:
                      minimumTokens: "20"
                """
            )
        ) { error in
            XCTAssertEqual(
                error as? ConfigurationError,
                .invalidRuleConfiguration(
                    "Category-level options under rules.duplication are unsupported in schema v2; " +
                        "declare typed options under advanced.ruleSettings.<rule-id>.parameters."
                )
            )
        }
    }

    func testBaselineConfiguration() throws {
        let baseline = BaselineConfiguration()

        XCTAssertFalse(baseline.isExpired)
        XCTAssertEqual(baseline.schemaVersion, 2)
        XCTAssertTrue(baseline.violations.isEmpty)

        let violation = ViolationFingerprint(
            ruleId: "test-rule",
            file: "test.swift",
            line: 1,
            fingerprint: "abc123"
        )

        let newBaseline = baseline.adding(violation: violation)
        XCTAssertEqual(newBaseline.violations.count, 1)
    }

    func testBaselineSaveRejectsNonV2SchemaAndUnknownRules() throws {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-baseline-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: output) }

        XCTAssertThrowsError(try BaselineConfiguration(schemaVersion: 1).save(to: output)) {
            XCTAssertEqual($0 as? BaselineError, .unsupportedSchemaVersion(1))
        }
        let unknown = ViolationFingerprint(
            ruleId: "removed-rule",
            file: "Source.swift",
            line: 1,
            fingerprint: "fixture"
        )
        XCTAssertThrowsError(try BaselineConfiguration(violations: [unknown]).save(to: output)) {
            XCTAssertEqual($0 as? BaselineError, .unknownRuleIdentifier("removed-rule"))
        }
    }

    func testUseEnhancedRulesDefault() {
        let config = Configuration()
        XCTAssertFalse(config.useEnhancedRules, "useEnhancedRules should default to false")
    }

    func testUseEnhancedRulesEnabled() {
        let config = Configuration(useEnhancedRules: true)
        XCTAssertTrue(config.useEnhancedRules)
    }

    private func loadConfiguration(_ yaml: String) throws -> Configuration {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-config-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent(".swiftassist.yml")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try yaml.write(to: url, atomically: true, encoding: .utf8)
        return try Configuration.load(from: url, profile: .standard)
    }
}
