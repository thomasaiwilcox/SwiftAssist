import Foundation
import XCTest
@testable import SwiftAssistCore

final class ProjectEvidenceTests: XCTestCase {
    func testCheckedInConfigurationActivatesProjectEvidenceEndToEnd() async throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureRoot = repositoryRoot.appendingPathComponent("Tests/Fixtures/ProjectEvidence")
        let configuration = try Configuration.load(
            from: fixtureRoot.appendingPathComponent("strictswift.yml"),
            profile: .standard,
            overrideProfile: false
        )

        XCTAssertNotNil(configuration.advanced.ruleSettings["apple-build-configuration"])
        XCTAssertTrue(configuration.configuration(
            for: "apple-build-configuration",
            file: fixtureRoot.appendingPathComponent("Sources/App.swift").path
        ).enabled)

        let result = try await Analyzer(
            configuration: configuration,
            projectRoot: fixtureRoot
        ).analyzeDetailed(paths: [fixtureRoot.appendingPathComponent("Sources").path])

        XCTAssertTrue(result.capabilities.contains(.projectEvidence))
        XCTAssertEqual(result.violations.map(\.ruleId), ["apple-build-configuration"])
        XCTAssertFalse(result.skippedRules.contains { $0.ruleId == "apple-build-configuration" })
    }

    func testCheckedInNeutralFixtureLoadsAndRoutes() async throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureRoot = repositoryRoot.appendingPathComponent("Tests/Fixtures/ProjectEvidence")
        let sourceFile = try SourceFile(
            url: fixtureRoot.appendingPathComponent("Sources/App.swift"),
            moduleName: "App"
        )
        let store = try ProjectEvidenceStore.load(
            from: fixtureRoot.appendingPathComponent("project-evidence.json"),
            projectRoot: fixtureRoot,
            sourceFiles: [sourceFile],
            projectEvidenceRuleIds: Set(projectRuleFactKinds.keys)
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(ruleSettings: [
                "apple-build-configuration": RuleSpecificConfiguration(
                    ruleId: "apple-build-configuration",
                    enabled: true,
                    severity: .error,
                    parameters: [
                        "requiredBuildSettings": .stringArrayValue(["SWIFT_VERSION=6.1"])
                    ]
                )
            ])
        )
        let context = AnalysisContext(configuration: configuration, projectRoot: fixtureRoot)
        context.addSourceFile(sourceFile)
        context.setProjectEvidence(store)

        let engine = try RuleEngine(rules: [AppleBuildConfigurationRule()])
        let findings = await engine.analyze(
            sourceFile,
            in: context,
            configuration: configuration
        )

        XCTAssertEqual(findings.map(\.ruleId), ["apple-build-configuration"])
        XCTAssertEqual(findings.first?.supportingContext["observedValue"], "6")
        XCTAssertEqual(findings.first?.supportingContext["requiredValue"], "6.1")
    }

    func testValidatedProjectFindingBecomesDeterministicAndGateable() async throws {
        let fixture = try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [
                ProjectDiagnosticEvidence(
                    ruleId: "apple-target-capability",
                    targetId: "App-Debug",
                    factKind: .targetCapability,
                    checkIdentifier: "icloud-container-present",
                    message: "Target App requires iCloud container iCloud.example.App",
                    file: "Sources/App.swift",
                    line: 1,
                    column: 1,
                    matchedConstruct: "import Foundation",
                    supportingContext: [
                        "requiredContainer": "iCloud.example.App",
                        "observedContainers": "",
                    ]
                )
            ]
        )
        defer { fixture.cleanup() }

        let context = AnalysisContext(configuration: enabledConfiguration(), projectRoot: fixture.root)
        context.addSourceFile(fixture.sourceFile)
        context.setProjectEvidence(try fixture.store)
        XCTAssertTrue(context.promoteProjectEvidenceCapabilityIfFullyCovered(
            ruleSources: ["apple-target-capability": [fixture.sourceFile]]
        ))

        let engine = try RuleEngine(rules: [AppleTargetCapabilityRule()])
        let findings = await engine.analyze(
            fixture.sourceFile,
            in: context,
            configuration: enabledConfiguration()
        )

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.evidence, .deterministic)
        XCTAssertEqual(finding.provenance, .projectGraph)
        XCTAssertTrue(finding.gateable)
        XCTAssertEqual(finding.supportingContext["projectFactKind"], "target-capability")
        XCTAssertEqual(finding.supportingContext["projectCheckIdentifier"], "icloud-container-present")
        XCTAssertEqual(finding.supportingContext["targetName"], "App")
        XCTAssertEqual(finding.supportingContext["platform"], "iOS")
        XCTAssertTrue(context.capabilities.contains(.projectEvidence))
        XCTAssertTrue(context.skippedRules.isEmpty)
    }

    func testEveryProjectRuleConsumesOnlyItsFactFamily() async throws {
        for (ruleId, factKind) in projectRuleFactKinds {
            let fixture = try makeFixture(
                coverageRuleIds: [ruleId],
                findings: [
                    ProjectDiagnosticEvidence(
                        ruleId: ruleId,
                        targetId: "App-Debug",
                        factKind: factKind,
                        checkIdentifier: "fixture-check",
                        message: "project-backed \(ruleId)",
                        file: "Sources/App.swift",
                        line: 1,
                        column: 1
                    )
                ]
            )
            defer { fixture.cleanup() }
            let configuration = enabledConfiguration(ruleId: ruleId)
            let context = AnalysisContext(configuration: configuration, projectRoot: fixture.root)
            context.addSourceFile(fixture.sourceFile)
            context.setProjectEvidence(try fixture.store)

            let engine = try RuleEngine(rules: [try makeProjectRule(ruleId)])
            let findings = await engine.analyze(
                fixture.sourceFile,
                in: context,
                configuration: configuration
            )

            XCTAssertEqual(findings.map(\.ruleId), [ruleId])
            XCTAssertEqual(findings.first?.provenance, .projectGraph)
            XCTAssertTrue(findings.first?.gateable == true)
        }
    }

    func testStrictSwiftEvaluatesExplicitPoliciesAgainstCanonicalTargetFacts() async throws {
        let facts = ProjectTargetFacts(
            buildSettings: ["SWIFT_VERSION": "6"],
            entitlements: ["com.apple.security.app-sandbox": .booleanValue(true)],
            infoPlist: ["NSCameraUsageDescription": .stringValue("")],
            resources: ["Assets.xcassets/Contents.json"],
            privacyAccessedAPITypes: [],
            iCloudContainers: ["iCloud.example.Actual"],
            appGroups: [],
            backgroundModes: [],
            persistence: ["cloudKitDatabase": "public"]
        )
        let cases: [(String, [String: ConfigurationValue], Set<String>)] = [
            (
                "apple-build-configuration",
                ["requiredBuildSettings": .stringArrayValue(["SWIFT_VERSION=6.1"])],
                ["requiredBuildSettings"]
            ),
            (
                "apple-target-capability",
                [
                    "requiredEntitlements": .stringArrayValue(["com.apple.developer.icloud-services=CloudKit"]),
                    "requiredInfoPlistValues": .stringArrayValue(["CKSharingSupported=true"]),
                    "requiredICloudContainers": .stringArrayValue(["iCloud.example.Expected"]),
                    "requiredAppGroups": .stringArrayValue(["group.example.shared"]),
                    "requiredBackgroundModes": .stringArrayValue(["remote-notification"]),
                ],
                [
                    "requiredEntitlements", "requiredInfoPlistValues",
                    "requiredICloudContainers", "requiredAppGroups",
                    "requiredBackgroundModes",
                ]
            ),
            (
                "apple-privacy-metadata",
                [
                    "requiredNonEmptyInfoPlistKeys": .stringArrayValue(["NSCameraUsageDescription"]),
                    "requiredPrivacyAccessedAPITypes": .stringArrayValue(["NSPrivacyAccessedAPICategoryFileTimestamp"]),
                ],
                ["requiredNonEmptyInfoPlistKeys", "requiredPrivacyAccessedAPITypes"]
            ),
            (
                "apple-bundle-resource",
                ["requiredResources": .stringArrayValue(["Assets.xcassets/AppIcon.appiconset/Contents.json"])],
                ["requiredResources"]
            ),
            (
                "apple-persistence-configuration",
                ["requiredPersistenceFacts": .stringArrayValue(["cloudKitDatabase=private"])],
                ["requiredPersistenceFacts"]
            ),
        ]

        for (ruleId, parameters, expectedChecks) in cases {
            let fixture = try makeFixture(
                coverageRuleIds: [ruleId],
                findings: [],
                options: .init(targetFacts: facts)
            )
            defer { fixture.cleanup() }
            let configuration = Configuration(
                advanced: AdvancedConfiguration(ruleSettings: [
                    ruleId: RuleSpecificConfiguration(
                        ruleId: ruleId,
                        enabled: true,
                        severity: .error,
                        parameters: parameters
                    )
                ])
            )
            let context = AnalysisContext(configuration: configuration, projectRoot: fixture.root)
            context.addSourceFile(fixture.sourceFile)
            context.setProjectEvidence(try fixture.store)
            let engine = try RuleEngine(rules: [try makeProjectRule(ruleId)])

            let findings = await engine.analyze(
                fixture.sourceFile,
                in: context,
                configuration: configuration
            )

            XCTAssertEqual(
                Set(findings.compactMap { $0.supportingContext["projectCheckIdentifier"] }),
                expectedChecks,
                "Missing project policy checks for \(ruleId)"
            )
            XCTAssertTrue(findings.allSatisfy { $0.gateable && $0.evidence == .deterministic })
            XCTAssertTrue(findings.allSatisfy {
                $0.supportingContext["policySource"] == "strictswift-configuration"
            })
        }
    }

    func testMatchingExplicitProjectPolicyStaysClean() async throws {
        let fixture = try makeFixture(
            coverageRuleIds: ["apple-build-configuration"],
            findings: [],
            options: .init(
                targetFacts: ProjectTargetFacts(buildSettings: ["SWIFT_VERSION": "6"])
            )
        )
        defer { fixture.cleanup() }
        let configuration = Configuration(
            advanced: AdvancedConfiguration(ruleSettings: [
                "apple-build-configuration": RuleSpecificConfiguration(
                    ruleId: "apple-build-configuration",
                    enabled: true,
                    parameters: [
                        "requiredBuildSettings": .stringArrayValue(["SWIFT_VERSION=6"])
                    ]
                )
            ])
        )
        let context = AnalysisContext(configuration: configuration, projectRoot: fixture.root)
        context.addSourceFile(fixture.sourceFile)
        context.setProjectEvidence(try fixture.store)
        let engine = try RuleEngine(rules: [AppleBuildConfigurationRule()])

        let findings = await engine.analyze(
            fixture.sourceFile,
            in: context,
            configuration: configuration
        )
        XCTAssertTrue(findings.isEmpty)
    }

    func testSharedSourceRequiresCoverageForEveryResolvedTarget() async throws {
        let fixture = try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [],
            options: .init(
                includeSecondTarget: true,
                coveredTargetIds: ["App-Debug"]
            )
        )
        defer { fixture.cleanup() }
        let configuration = enabledConfiguration()
        let context = AnalysisContext(configuration: configuration, projectRoot: fixture.root)
        context.addSourceFile(fixture.sourceFile)
        context.setProjectEvidence(try fixture.store)

        let engine = try RuleEngine(rules: [AppleTargetCapabilityRule()])
        await engine.recordCapabilityAbstentions(
            for: [fixture.sourceFile],
            in: context,
            configuration: configuration
        )
        let findings = await engine.analyze(
            fixture.sourceFile,
            in: context,
            configuration: configuration
        )

        XCTAssertTrue(findings.isEmpty)
        XCTAssertFalse(context.capabilities.contains(.projectEvidence))
        XCTAssertEqual(context.skippedRules.map(\.ruleId), ["apple-target-capability"])
        XCTAssertEqual(context.skippedRules.first?.missingCapabilities, [.projectEvidence])
    }

    func testDirectCapabilityAdditionCannotBypassProjectEvidenceValidation() async throws {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/StrictSwiftProjectEvidence.swift"),
            source: "import Foundation\n"
        )
        let configuration = enabledConfiguration()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: URL(fileURLWithPath: "/tmp")
        )
        context.addSourceFile(sourceFile)
        context.addCapabilities([.projectEvidence])

        let engine = try RuleEngine(rules: [AppleTargetCapabilityRule()])
        let findings = await engine.analyze(sourceFile, in: context, configuration: configuration)

        XCTAssertTrue(findings.isEmpty)
        XCTAssertFalse(context.capabilities.contains(.projectEvidence))
        XCTAssertEqual(context.skippedRules.map(\.ruleId), ["apple-target-capability"])
    }

    func testAnalyzerRequiresCompleteEnabledProjectCoverage() async throws {
        let fixture = try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [
                ProjectDiagnosticEvidence(
                    ruleId: "apple-target-capability",
                    targetId: "App-Debug",
                    factKind: .targetCapability,
                    checkIdentifier: "app-group-present",
                    message: "Target App is missing group.example.shared",
                    file: "Sources/App.swift",
                    line: 1,
                    column: 1
                )
            ]
        )
        defer { fixture.cleanup() }
        let configuration = Configuration(
            advanced: AdvancedConfiguration(ruleSettings: [
                "apple-target-capability": RuleSpecificConfiguration(
                    ruleId: "apple-target-capability",
                    enabled: true,
                    severity: .error
                )
            ]),
            requiredCapabilities: [.projectEvidence],
            projectEvidence: fixture.manifestURL.path
        )

        let result = try await Analyzer(
            configuration: configuration,
            projectRoot: fixture.root
        ).analyzeDetailed(paths: [fixture.sourceFile.url.path])

        XCTAssertTrue(result.capabilities.contains(.projectEvidence))
        XCTAssertEqual(result.violations.map(\.ruleId), ["apple-target-capability"])
        XCTAssertFalse(result.skippedRules.contains { $0.ruleId == "apple-target-capability" })
    }

    func testStaleSourceAndProjectInputRejectEntireManifest() throws {
        let staleSource = try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [],
            options: .init(
                sourceSHA256: SHA256Digest.hexDigest("stale source\n"),
                loadStore: false
            )
        )
        defer { staleSource.cleanup() }
        XCTAssertThrowsError(try load(staleSource)) { error in
            guard case ProjectEvidenceError.sourceMismatch(let path, _, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(path, "Sources/App.swift")
        }

        let staleInput = try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [],
            options: .init(
                inputSHA256: SHA256Digest.hexDigest("stale project\n"),
                loadStore: false
            )
        )
        defer { staleInput.cleanup() }
        XCTAssertThrowsError(try load(staleInput)) { error in
            guard case ProjectEvidenceError.inputMismatch(let path, _, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(path, "Project/project.json")
        }
    }

    func testCanonicalFactsHashMismatchRejectsManifest() throws {
        let fixture = try makeFixture(
            coverageRuleIds: ["apple-build-configuration"],
            findings: [],
            options: .init(
                factsSHA256: SHA256Digest.hexDigest("stale facts"),
                loadStore: false
            )
        )
        defer { fixture.cleanup() }

        XCTAssertThrowsError(try load(fixture)) { error in
            guard case ProjectEvidenceError.factsMismatch(let targetId, _, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(targetId, "App-Debug")
        }
    }

    func testIncompleteTargetWrongFactKindAndOutOfRangeLocationAreRejected() throws {
        XCTAssertThrowsError(try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [],
            options: .init(extractionComplete: false)
        ))

        XCTAssertThrowsError(try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [
                ProjectDiagnosticEvidence(
                    ruleId: "apple-target-capability",
                    targetId: "App-Debug",
                    factKind: .privacyMetadata,
                    checkIdentifier: "wrong-family",
                    message: "wrong fact kind",
                    file: "Sources/App.swift",
                    line: 1,
                    column: 1
                )
            ]
        ))

        XCTAssertThrowsError(try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [
                ProjectDiagnosticEvidence(
                    ruleId: "apple-target-capability",
                    targetId: "App-Debug",
                    factKind: .targetCapability,
                    checkIdentifier: "bad-location",
                    message: "outside source",
                    file: "Sources/App.swift",
                    line: 20,
                    column: 1
                )
            ]
        ))
    }

    func testOldSchemaAndUnknownKeysAreRejected() throws {
        let fixture = try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [],
            options: .init(loadStore: false)
        )
        defer { fixture.cleanup() }

        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: readTestArtifact(from: fixture.manifestURL)
            ) as? [String: Any]
        )
        object["schema"] = 1
        try JSONSerialization.data(withJSONObject: object).write(to: fixture.manifestURL)
        XCTAssertThrowsError(try load(fixture)) { error in
            XCTAssertEqual(error as? ProjectEvidenceError, .unsupportedSchema(1))
        }

        object["schema"] = 2
        object["mystery"] = true
        try JSONSerialization.data(withJSONObject: object).write(to: fixture.manifestURL)
        XCTAssertThrowsError(try load(fixture)) { error in
            guard case ProjectEvidenceError.invalidManifest(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(detail.contains("manifest.mystery"))
        }
    }

    func testProjectEvidenceStoreValidateJSONShapeRejectsDuplicateKeys() throws {
        let fixture = try makeFixture(
            coverageRuleIds: ["apple-target-capability"],
            findings: [],
            options: .init(loadStore: false)
        )
        defer { fixture.cleanup() }

        let object = try JSONSerialization.jsonObject(
            with: readTestArtifact(from: fixture.manifestURL)
        )
        let canonical = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let source = try XCTUnwrap(String(data: canonical, encoding: .utf8))
        let duplicateSchema = source.replacingOccurrences(
            of: "\"schema\":2",
            with: "\"schema\":2,\"schema\":2"
        )
        XCTAssertNotEqual(duplicateSchema, source)
        try Data(duplicateSchema.utf8).write(to: fixture.manifestURL)

        XCTAssertThrowsError(try load(fixture)) { error in
            guard case ProjectEvidenceError.invalidJSON(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertFalse(detail.isEmpty)
        }
    }

    func testConfigurationRoundTripsProjectEvidencePath() throws {
        let configuration = Configuration(projectEvidence: ".strictswift/project-evidence.json")
        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(Configuration.self, from: data)
        XCTAssertEqual(decoded.projectEvidence, ".strictswift/project-evidence.json")
    }

    private func enabledConfiguration(ruleId: String = "apple-target-capability") -> Configuration {
        Configuration(
            advanced: AdvancedConfiguration(ruleSettings: [
                ruleId: RuleSpecificConfiguration(
                    ruleId: ruleId,
                    enabled: true,
                    severity: .error
                )
            ])
        )
    }

    private struct FixtureOptions {
        var sourceSHA256: String? = nil
        var inputSHA256: String? = nil
        var factsSHA256: String? = nil
        var extractionComplete = true
        var includeSecondTarget = false
        var coveredTargetIds = ["App-Debug"]
        var targetFacts = ProjectTargetFacts(buildSettings: ["SWIFT_VERSION": "6"])
        var loadStore = true
    }

    private func makeFixture(
        coverageRuleIds: [String],
        findings: [ProjectDiagnosticEvidence],
        options: FixtureOptions = FixtureOptions()
    ) throws -> Fixture {
        let source = "import Foundation\n"
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-project-evidence-\(UUID().uuidString)")
        let sourceURL = root.appendingPathComponent("Sources/App.swift")
        let inputURL = root.appendingPathComponent("Project/project.json")
        try FileManager.default.createDirectory(
            at: sourceURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: inputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        let projectInput = "{\"target\":\"App\"}\n"
        try projectInput.write(to: inputURL, atomically: true, encoding: .utf8)
        let sourceFile = try SourceFile(url: sourceURL, moduleName: "App")

        let evidenceSource = ProjectEvidenceSource(
            path: "Sources/App.swift",
            sha256: options.sourceSHA256 ?? sourceFile.contentSHA256
        )
        let input = ProjectEvidenceInput(
            kind: .xcodeProject,
            path: "Project/project.json",
            sha256: options.inputSHA256 ?? SHA256Digest.hexDigest(projectInput)
        )
        let appFacts = options.targetFacts
        let widgetFacts = options.targetFacts
        let appFactsSHA256 = try appFacts.canonicalSHA256()
        let widgetFactsSHA256 = try widgetFacts.canonicalSHA256()
        var targets = [
            ProjectTargetEvidence(
                id: "App-Debug",
                name: "App",
                productType: "com.apple.product-type.application",
                platform: "iOS",
                configuration: "Debug",
                extractionComplete: options.extractionComplete,
                factsSHA256: options.factsSHA256 ?? appFactsSHA256,
                facts: appFacts,
                sources: [evidenceSource],
                inputs: [input]
            )
        ]
        if options.includeSecondTarget {
            targets.append(ProjectTargetEvidence(
                id: "Widget-Debug",
                name: "Widget",
                productType: "com.apple.product-type.app-extension",
                platform: "iOS",
                configuration: "Debug",
                extractionComplete: options.extractionComplete,
                factsSHA256: widgetFactsSHA256,
                facts: widgetFacts,
                sources: [evidenceSource],
                inputs: [input]
            ))
        }
        let manifest = ProjectEvidenceManifest(
            producer: "strictswift-test-project-adapter",
            targets: targets,
            coverage: coverageRuleIds.map {
                ProjectRuleCoverage(ruleId: $0, targetIds: options.coveredTargetIds)
            },
            findings: findings
        )
        let manifestURL = try writeManifest(manifest, in: root)

        let store: ProjectEvidenceStore?
        if options.loadStore {
            store = try ProjectEvidenceStore.load(
                from: manifestURL,
                projectRoot: root,
                sourceFiles: [sourceFile],
                projectEvidenceRuleIds: Set(projectRuleFactKinds.keys)
            )
        } else {
            store = nil
        }
        return Fixture(
            root: root,
            sourceFile: sourceFile,
            manifestURL: manifestURL,
            store: store
        )
    }

    private func writeManifest(_ manifest: ProjectEvidenceManifest, in root: URL) throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = root.appendingPathComponent("project-evidence.json")
        try encoder.encode(manifest).write(to: url)
        return url
    }

    private func load(_ fixture: Fixture) throws -> ProjectEvidenceStore {
        try ProjectEvidenceStore.load(
            from: fixture.manifestURL,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            projectEvidenceRuleIds: Set(projectRuleFactKinds.keys)
        )
    }

    private var projectRuleFactKinds: [String: ProjectEvidenceFactKind] {
        [
            "apple-build-configuration": .buildConfiguration,
            "apple-bundle-resource": .bundleResource,
            "apple-persistence-configuration": .persistenceConfiguration,
            "apple-privacy-metadata": .privacyMetadata,
            "apple-target-capability": .targetCapability,
        ]
    }

    private func makeProjectRule(_ ruleId: String) throws -> Rule {
        switch ruleId {
        case "apple-build-configuration": return AppleBuildConfigurationRule()
        case "apple-bundle-resource": return AppleBundleResourceRule()
        case "apple-persistence-configuration": return ApplePersistenceConfigurationRule()
        case "apple-privacy-metadata": return ApplePrivacyMetadataRule()
        case "apple-target-capability": return AppleTargetCapabilityRule()
        default:
            throw ProjectEvidenceError.invalidManifest("unknown test project rule \(ruleId)")
        }
    }

    private struct Fixture {
        let root: URL
        let sourceFile: SourceFile
        let manifestURL: URL
        private let optionalStore: ProjectEvidenceStore?

        init(
            root: URL,
            sourceFile: SourceFile,
            manifestURL: URL,
            store: ProjectEvidenceStore?
        ) {
            self.root = root
            self.sourceFile = sourceFile
            self.manifestURL = manifestURL
            self.optionalStore = store
        }

        var store: ProjectEvidenceStore {
            get throws {
                guard let optionalStore else {
                    throw ProjectEvidenceError.invalidManifest("fixture store was not loaded")
                }
                return optionalStore
            }
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
