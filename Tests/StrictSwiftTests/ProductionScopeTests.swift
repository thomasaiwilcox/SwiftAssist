import Foundation
import XCTest
@testable import SwiftAssistCore

final class ProductionScopeTests: XCTestCase {
    func testLegacyAnalyzeTestsDecodesAndConflictsAreRejected() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictSwiftScopeConfig-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let legacyURL = root.appendingPathComponent("legacy.yml")
        try """
        schema: 2
        advanced:
          scopeSettings:
            analyzeTests: true
        """.write(to: legacyURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(
            try Configuration.load(from: legacyURL).advanced.scopeSettings.scope,
            .all
        )

        let conflictURL = root.appendingPathComponent("conflict.yml")
        try """
        schema: 2
        advanced:
          scopeSettings:
            scope: production
            analyzeTests: true
        """.write(to: conflictURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try Configuration.load(from: conflictURL))
    }

    func testClassifierUsesAuthoritativeRoleBeforeConventionalPath() throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftScope")
        let classifier = SourceRoleClassifier(
            projectRoot: root,
            authoritativeRole: .production,
            targetName: "ShippingTarget"
        )

        let result = try classifier.classify(
            root.appendingPathComponent("Tests/LooksLikeTests.swift")
        )

        XCTAssertEqual(result.role, .production)
        XCTAssertEqual(result.targetName, "ShippingTarget")
        XCTAssertEqual(result.source, .authoritativeTarget)

        let mapped = try SourceRoleClassifier(
            projectRoot: root,
            mappings: [
                SourceRoleMapping(
                    role: .production,
                    paths: ["Tests/Shipping/**"]
                )
            ]
        ).classify(root.appendingPathComponent("Tests/Shipping/Input.swift"))
        XCTAssertEqual(mapped.role, .production)
        XCTAssertEqual(mapped.source, .configuredMapping)
    }

    func testClassifierDoesNotUseArbitraryTestSubstrings() throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftScope")
        let classifier = SourceRoleClassifier(projectRoot: root)

        XCTAssertEqual(
            try classifier.classify(root.appendingPathComponent("Utilities/StateStore.swift")).role,
            .production
        )
        XCTAssertEqual(
            try classifier.classify(root.appendingPathComponent("Utilities/Inspector.swift")).role,
            .production
        )
        XCTAssertEqual(
            try classifier.classify(root.appendingPathComponent("IntegrationSpecs/API.swift")).role,
            .test
        )
    }

    func testConflictingRoleMappingsFailClosed() throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftScope")
        let classifier = SourceRoleClassifier(
            projectRoot: root,
            mappings: [
                SourceRoleMapping(role: .production, paths: ["Shared/**"]),
                SourceRoleMapping(role: .test, paths: ["Shared/**"])
            ]
        )

        XCTAssertThrowsError(
            try classifier.classify(root.appendingPathComponent("Shared/Input.swift"))
        )
    }

    func testAmbiguousSourceFailsClosedAsProductionWithWarning() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictSwiftAmbiguous-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let looseFile = root.appendingPathComponent("Loose.swift")
        try "let value = 1\n".write(
            to: looseFile,
            atomically: true,
            encoding: .utf8
        )

        let result = try await Analyzer(
            configuration: Configuration(),
            projectRoot: root
        ).analyzeDetailed(paths: [looseFile.path])

        XCTAssertEqual(result.groups[.production]?.sourceCount, 1)
        XCTAssertEqual(result.classificationWarnings.count, 1)
        XCTAssertTrue(
            result.classificationWarnings[0].contains("Assumed production role")
        )
    }

    func testProductionAndAllScopesRemainSeparated() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StrictSwiftScope-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("Sources/App")
        let tests = root.appendingPathComponent("Tests/AppTests")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
        try """
        let productionValue: Int? = 1
        let unwrapped = productionValue!
        private func onlyReferencedByTests() {}
        """.write(
            to: sources.appendingPathComponent("Shipping.swift"),
            atomically: true,
            encoding: .utf8
        )
        try """
        let fixtureValue: Int? = 1
        let fixture = fixtureValue!
        func reachIntoProduction() { onlyReferencedByTests() }
        """.write(
            to: tests.appendingPathComponent("ShippingTests.swift"),
            atomically: true,
            encoding: .utf8
        )
        let baseConfiguration = Configuration.loadStandard().withRuleEnabled(
            "dead-code",
            enabled: true
        )

        let production = try await Analyzer(
            configuration: baseConfiguration,
            projectRoot: root
        ).analyzeDetailed(paths: [sources.path, tests.path])
        XCTAssertFalse(production.violations.isEmpty)
        XCTAssertTrue(production.violations.allSatisfy { ($0.sourceRole ?? .production) == .production })
        XCTAssertTrue(production.violations.contains { $0.ruleId == "dead-code" })
        XCTAssertEqual(production.groups[.production]?.sourceCount, 1)
        XCTAssertNil(production.groups[.test])

        let all = try await Analyzer(
            configuration: baseConfiguration.withAnalysisScope(
                .all,
                testPolicy: .strict
            ),
            projectRoot: root
        ).analyzeDetailed(paths: [sources.path, tests.path])
        let allProduction = all.groups[.production]?.violations.map {
            "\($0.location.file.path):\($0.location.line):\($0.location.column)|" +
                "\($0.ruleId)|\($0.message)|\($0.stableId)"
        }
        let standaloneProduction = production.groups[.production]?.violations.map {
            "\($0.location.file.path):\($0.location.line):\($0.location.column)|" +
                "\($0.ruleId)|\($0.message)|\($0.stableId)"
        }
        XCTAssertEqual(allProduction, standaloneProduction)
        XCTAssertEqual(all.groups[.test]?.sourceCount, 1)
        XCTAssertTrue(all.groups[.test]?.violations.allSatisfy { $0.sourceRole == .test } == true)

        let testOnly = try await Analyzer(
            configuration: baseConfiguration.withAnalysisScope(
                .tests,
                testPolicy: .strict
            ),
            projectRoot: root
        ).analyzeDetailed(paths: [sources.path, tests.path])
        XCTAssertEqual(testOnly.groups[.test]?.sourceCount, 1)
        XCTAssertTrue(testOnly.violations.allSatisfy { $0.sourceRole == .test })
    }

    func testTestPoliciesApplyCentralRuleMatrix() {
        let file = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Tests/AppTests.swift"),
            source: "let value: Int? = 1\nlet forced = value!\n",
            classification: SourceClassification(
                role: .test,
                source: .conventionalRoot
            )
        )
        let relaxed = Configuration.loadCritical().withAnalysisScope(
            .tests,
            testPolicy: .relaxed
        )
        XCTAssertTrue(relaxed.shouldAnalyze(ruleId: "force-unwrap", sourceFile: file))
        XCTAssertEqual(
            relaxed.configuration(for: "force-unwrap", sourceFile: file).severity,
            .warning
        )
        XCTAssertFalse(
            relaxed.shouldAnalyze(ruleId: "cyclomatic-complexity", sourceFile: file)
        )
        XCTAssertFalse(
            relaxed.shouldAnalyze(ruleId: "view-body-complexity", sourceFile: file)
        )

        var relaxedOverride = relaxed
        relaxedOverride.setRuleParameter(
            "cyclomatic-complexity",
            "maxComplexity",
            value: 2
        )
        XCTAssertTrue(
            relaxedOverride.shouldAnalyze(
                ruleId: "cyclomatic-complexity",
                sourceFile: file
            )
        )

        let strict = Configuration.loadCritical().withAnalysisScope(
            .tests,
            testPolicy: .strict
        )
        XCTAssertTrue(
            strict.shouldAnalyze(ruleId: "cyclomatic-complexity", sourceFile: file)
        )

        let testOnly = Configuration.loadCritical().withAnalysisScope(
            .tests,
            testPolicy: .testRulesOnly
        )
        XCTAssertFalse(testOnly.shouldAnalyze(ruleId: "force-unwrap", sourceFile: file))
        XCTAssertTrue(testOnly.shouldAnalyze(ruleId: "async-test-timeout", sourceFile: file))
        XCTAssertFalse(
            testOnly.shouldAnalyze(ruleId: "view-body-complexity", sourceFile: file)
        )
    }

    func testJSONReportRetainsFlatFindingsAndRoleGroups() throws {
        let production = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "production",
            location: Location(file: URL(fileURLWithPath: "/tmp/Sources/App.swift"), line: 1, column: 1),
            sourceRole: .production
        )
        let test = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "test",
            location: Location(file: URL(fileURLWithPath: "/tmp/Tests/AppTests.swift"), line: 1, column: 1),
            sourceRole: .test
        )
        let metadata = AnalysisMetadata(
            profile: .library,
            semanticMode: .off,
            modeSource: "test",
            analysisScope: .all,
            sourceCounts: [.production: 1, .test: 1]
        )

        let data = try XCTUnwrap(
            try JSONReporter().generateReport([production, test], metadata: metadata)
                .data(using: .utf8)
        )
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(object["schemaVersion"] as? Int, 3)
        XCTAssertEqual(object["profile"] as? String, "library")
        XCTAssertEqual((object["violations"] as? [[String: Any]])?.count, 2)
        let groups = try XCTUnwrap(object["groups"] as? [String: [String: Any]])
        XCTAssertNotNil(groups["production"])
        XCTAssertNotNil(groups["tests"])
    }

    func testRoleMetadataAppearsInAgentSARIFAndHumanReports() throws {
        let production = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "production",
            location: Location(
                file: URL(fileURLWithPath: "/tmp/Sources/App.swift"),
                line: 1,
                column: 1
            ),
            sourceRole: .production,
            targetName: "App"
        )
        let test = Violation(
            ruleId: "deterministic-code",
            category: .testing,
            severity: .warning,
            message: "test",
            location: Location(
                file: URL(fileURLWithPath: "/tmp/Tests/AppTests.swift"),
                line: 1,
                column: 1
            ),
            sourceRole: .test,
            targetName: "AppTests"
        )
        let metadata = AnalysisMetadata(
            profile: .library,
            semanticMode: .off,
            modeSource: "test",
            analysisScope: .all,
            sourceCounts: [.production: 1, .test: 1],
            classificationWarnings: ["classification warning"]
        )

        let agentData = try XCTUnwrap(
            try AgentReporter().generateReport(
                [production, test],
                metadata: metadata
            ).data(using: .utf8)
        )
        let agent = try XCTUnwrap(
            JSONSerialization.jsonObject(with: agentData) as? [String: Any]
        )
        XCTAssertEqual(agent["schemaVersion"] as? Int, 5)
        XCTAssertEqual(agent["profile"] as? String, "library")
        XCTAssertEqual(
            (agent["sourceCounts"] as? [String: Int])?["test"],
            1
        )
        let agentFindings = try XCTUnwrap(
            agent["violations"] as? [[String: Any]]
        )
        XCTAssertTrue(agentFindings.contains {
            $0["sourceRole"] as? String == "test" &&
                $0["targetName"] as? String == "AppTests"
        })

        let sarifData = try XCTUnwrap(
            try SARIFReporter(pretty: false).generateReport(
                [production, test],
                metadata: metadata
            ).data(using: .utf8)
        )
        let sarif = try XCTUnwrap(
            JSONSerialization.jsonObject(with: sarifData) as? [String: Any]
        )
        let runs = try XCTUnwrap(sarif["runs"] as? [[String: Any]])
        let invocations = try XCTUnwrap(runs.first?["invocations"] as? [[String: Any]])
        let invocationProperties = try XCTUnwrap(
            invocations.first?["properties"] as? [String: Any]
        )
        XCTAssertEqual(invocationProperties["profile"] as? String, "library")
        let results = try XCTUnwrap(runs.first?["results"] as? [[String: Any]])
        XCTAssertTrue(results.contains {
            let properties = $0["properties"] as? [String: Any]
            return properties?["sourceRole"] as? String == "test" &&
                properties?["targetName"] as? String == "AppTests"
        })

        let human = try HumanReporter().generateReport(
            [production, test],
            metadata: metadata
        )
        XCTAssertTrue(human.contains("Production"))
        XCTAssertTrue(human.contains("Tests"))
        XCTAssertTrue(human.contains("Profile: library"))
        XCTAssertTrue(human.contains("classification warning"))
    }

    func testProductionBaselineIdentityIsStableAndCannotSuppressTests() {
        let location = Location(
            file: URL(fileURLWithPath: "/tmp/Sources/App.swift"),
            line: 4,
            column: 2
        )
        let legacyProduction = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "forced",
            location: location
        )
        let classifiedProduction = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "forced",
            location: location,
            sourceRole: .production
        )
        let classifiedTest = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "forced",
            location: location,
            sourceRole: .test
        )
        let root = URL(fileURLWithPath: "/tmp")
        let oldFingerprint = ViolationFingerprint(
            violation: legacyProduction,
            projectRoot: root
        )

        XCTAssertEqual(legacyProduction.stableId, classifiedProduction.stableId)
        XCTAssertEqual(
            oldFingerprint,
            ViolationFingerprint(
                violation: classifiedProduction,
                projectRoot: root
            )
        )
        XCTAssertNotEqual(
            oldFingerprint,
            ViolationFingerprint(violation: classifiedTest, projectRoot: root)
        )
        XCTAssertNotEqual(classifiedProduction.stableId, classifiedTest.stableId)
    }

    func testCacheIdentityIncludesScopePolicyAndMappings() async {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftScopeCache")
        let production = AnalysisCache(
            projectRoot: root,
            configuration: Configuration.loadStandard()
        )
        let allStrict = AnalysisCache(
            projectRoot: root,
            configuration: Configuration.loadStandard().withAnalysisScope(
                .all,
                testPolicy: .strict
            )
        )
        let mappedConfiguration = Configuration(
            advanced: AdvancedConfiguration(
                scopeSettings: ScopeConfiguration(
                    roleMappings: [
                        SourceRoleMapping(
                            role: .test,
                            paths: ["IntegrationTests/**"]
                        )
                    ]
                )
            )
        )
        let mapped = AnalysisCache(
            projectRoot: root,
            configuration: mappedConfiguration
        )

        let productionHash = await production.statistics.configurationHash
        let allStrictHash = await allStrict.statistics.configurationHash
        let mappedHash = await mapped.statistics.configurationHash
        XCTAssertNotEqual(productionHash, allStrictHash)
        XCTAssertNotEqual(productionHash, mappedHash)
    }
}
