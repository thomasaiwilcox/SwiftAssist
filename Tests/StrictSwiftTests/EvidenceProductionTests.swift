import Foundation
import XCTest
@testable import SwiftAssistCore

final class EvidenceProductionTests: XCTestCase {
    func testProjectProducerExtractsAndBindsEverySupportedFactFamily() throws {
        let fixture = try ProjectProductionFixture()
        defer { fixture.cleanup() }

        let spec = ProjectEvidenceGenerationSpec(
            producer: "strictswift-tests/project-exporter",
            targets: [
                ProjectEvidenceGenerationTarget(
                    id: "App-Debug-iphoneos",
                    name: "App",
                    productType: "com.apple.product-type.application",
                    platform: "iOS",
                    configuration: "Debug",
                    sources: ["Sources/App.swift"],
                    coveredRuleIds: projectRuleIds.sorted(),
                    buildSettings: "Exports/build-settings.json",
                    entitlements: "Exports/App.entitlements",
                    infoPlist: "Exports/Info.plist",
                    privacyManifest: "Exports/PrivacyInfo.xcprivacy",
                    resources: "Exports/resources.json",
                    persistence: "Exports/persistence.json",
                    additionalInputs: [
                        ProjectEvidenceGenerationInput(
                            kind: .xcodeProject,
                            path: "Exports/project-description.json"
                        )
                    ]
                )
            ]
        )
        let manifest = try ProjectEvidenceProducer.generate(spec: spec, projectRoot: fixture.root)
        let target = try XCTUnwrap(manifest.targets.first)

        XCTAssertEqual(manifest.coverage.map(\.ruleId), projectRuleIds.sorted())
        XCTAssertEqual(target.facts.buildSettings["SWIFT_VERSION"], "6")
        XCTAssertEqual(
            target.facts.entitlements["com.apple.security.app-sandbox"],
            .booleanValue(true)
        )
        XCTAssertEqual(target.facts.infoPlist["FixtureInteger"], .integerValue(1))
        XCTAssertEqual(
            target.facts.iCloudContainers,
            ["iCloud.example.App"]
        )
        XCTAssertEqual(target.facts.appGroups, ["group.example.shared"])
        XCTAssertEqual(target.facts.backgroundModes, ["remote-notification"])
        XCTAssertEqual(
            target.facts.privacyAccessedAPITypes,
            ["NSPrivacyAccessedAPICategoryFileTimestamp"]
        )
        XCTAssertEqual(target.facts.resources, ["Assets.xcassets", "Localizable.xcstrings"])
        XCTAssertEqual(target.facts.persistence["cloudKitDatabase"], "private")
        XCTAssertEqual(target.inputs.count, 7)
        XCTAssertEqual(target.factsSHA256, try target.facts.canonicalSHA256())

        let manifestURL = fixture.root.appendingPathComponent("project-evidence.json")
        try encoded(manifest).write(to: manifestURL)
        let source = try SourceFile(url: fixture.root.appendingPathComponent("Sources/App.swift"))
        _ = try ProjectEvidenceStore.load(
            from: manifestURL,
            projectRoot: fixture.root,
            sourceFiles: [source],
            projectEvidenceRuleIds: projectRuleIds
        )
    }

    func testProjectProducerRefusesCoverageWithoutAuthoritativeArtifact() throws {
        let fixture = try ProjectProductionFixture()
        defer { fixture.cleanup() }
        let spec = ProjectEvidenceGenerationSpec(
            producer: "strictswift-tests/project-exporter",
            targets: [
                ProjectEvidenceGenerationTarget(
                    id: "App-Debug",
                    name: "App",
                    productType: "application",
                    platform: "iOS",
                    configuration: "Debug",
                    sources: ["Sources/App.swift"],
                    coveredRuleIds: ["apple-privacy-metadata"],
                    infoPlist: "Exports/Info.plist"
                )
            ]
        )

        XCTAssertThrowsError(try ProjectEvidenceProducer.generate(spec: spec, projectRoot: fixture.root)) {
            XCTAssertTrue($0.localizedDescription.contains("privacyManifest"))
        }
    }

    func testProjectProducerSelectsOneXcodeBuildSettingsTarget() throws {
        let fixture = try ProjectProductionFixture()
        defer { fixture.cleanup() }
        try #"[{"target":"Other","buildSettings":{"SWIFT_VERSION":"5"}},{"target":"App","buildSettings":{"SWIFT_VERSION":"6"}}]"#
            .write(
                to: fixture.root.appendingPathComponent("Exports/xcode-settings.json"),
                atomically: true,
                encoding: .utf8
            )
        let spec = ProjectEvidenceGenerationSpec(
            producer: "strictswift-tests/project-exporter",
            targets: [
                ProjectEvidenceGenerationTarget(
                    id: "App-Debug",
                    name: "App",
                    productType: "application",
                    platform: "iOS",
                    configuration: "Debug",
                    sources: ["Sources/App.swift"],
                    coveredRuleIds: ["apple-build-configuration"],
                    buildSettings: "Exports/xcode-settings.json"
                )
            ]
        )

        let manifest = try ProjectEvidenceProducer.generate(spec: spec, projectRoot: fixture.root)
        XCTAssertEqual(manifest.targets.first?.facts.buildSettings["SWIFT_VERSION"], "6")
    }

    func testProjectSpecRejectsUnknownKeys() throws {
        let fixture = try ProjectProductionFixture()
        defer { fixture.cleanup() }
        let specURL = fixture.root.appendingPathComponent("invalid-project-spec.json")
        try #"{"schema":2,"format":"strictswift-project-evidence-spec","producer":"test","targets":[],"typo":true}"#
            .write(to: specURL, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try ProjectEvidenceProducer.loadSpec(from: specURL)) {
            XCTAssertTrue($0.localizedDescription.contains("spec.typo"))
        }
    }

    func testProjectSpecRejectsDuplicateKeys() throws {
        let fixture = try ProjectProductionFixture()
        defer { fixture.cleanup() }
        let specURL = fixture.root.appendingPathComponent("duplicate-project-spec.json")
        try #"{"schema":2,"schema":2,"format":"strictswift-project-evidence-spec","producer":"test","targets":[]}"#
            .write(to: specURL, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try ProjectEvidenceProducer.loadSpec(from: specURL))
    }

    func testProjectEvidenceProducerGenerateRejectsDuplicateArtifactKeys() throws {
        let fixture = try ProjectProductionFixture()
        defer { fixture.cleanup() }
        try #"{"cloudKitDatabase":"private","cloudKitDatabase":"public"}"#.write(
            to: fixture.root.appendingPathComponent("Exports/persistence.json"),
            atomically: true,
            encoding: .utf8
        )
        let spec = ProjectEvidenceGenerationSpec(
            producer: "strictswift-tests/project-exporter",
            targets: [
                ProjectEvidenceGenerationTarget(
                    id: "App-Debug",
                    name: "App",
                    productType: "application",
                    platform: "iOS",
                    configuration: "Debug",
                    sources: ["Sources/App.swift"],
                    coveredRuleIds: ["apple-persistence-configuration"],
                    persistence: "Exports/persistence.json"
                )
            ]
        )

        XCTAssertThrowsError(try ProjectEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root
        ))
    }

    func testProjectProducerRejectsNonRelativeResourceMembership() throws {
        let fixture = try ProjectProductionFixture()
        defer { fixture.cleanup() }
        try #"["../Outside.asset"]"#.write(
            to: fixture.root.appendingPathComponent("Exports/resources.json"),
            atomically: true,
            encoding: .utf8
        )
        let spec = ProjectEvidenceGenerationSpec(
            producer: "strictswift-tests/project-exporter",
            targets: [
                ProjectEvidenceGenerationTarget(
                    id: "App-Debug",
                    name: "App",
                    productType: "application",
                    platform: "iOS",
                    configuration: "Debug",
                    sources: ["Sources/App.swift"],
                    coveredRuleIds: ["apple-bundle-resource"],
                    resources: "Exports/resources.json"
                )
            ]
        )

        XCTAssertThrowsError(try ProjectEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root
        )) {
            XCTAssertTrue($0.localizedDescription.contains("resource paths"))
        }
    }

    func testEvidenceInputRejectsSymlinkEscape() throws {
        let fixture = try ProjectProductionFixture()
        let outside = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-outside-\(UUID().uuidString).json")
        defer {
            fixture.cleanup()
            try? FileManager.default.removeItem(at: outside)
        }
        try "{}".write(to: outside, atomically: true, encoding: .utf8)
        let link = fixture.root.appendingPathComponent("Exports/escape.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        XCTAssertThrowsError(try EvidenceInputPath.read(
            "Exports/escape.json",
            projectRoot: fixture.root
        )) {
            XCTAssertTrue($0.localizedDescription.contains("escapes the project root"))
        }
    }

    func testCompilerProducerNormalizesOnlyStableMappedDiagnosticIDs() throws {
        let fixture = try CompilerProductionFixture()
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                ),
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "unrelated_diagnostic",
                    ruleId: "actor-isolation"
                ),
            ],
            invocations: [fixture.invocation]
        )
        let manifest = try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )
        let invocation = try XCTUnwrap(manifest.invocations.first)
        let finding = try XCTUnwrap(manifest.findings.first)

        XCTAssertEqual(manifest.findings.count, 1)
        XCTAssertEqual(finding.ruleId, "deprecated-api")
        XCTAssertEqual(finding.diagnosticId, "availability_deprecated")
        XCTAssertEqual(finding.message, "'oldAPI()' is deprecated: use currentAPI")
        XCTAssertEqual(finding.matchedConstruct, "oldAPI()")
        XCTAssertEqual(finding.supportingContext["compilerDiagnosticSeverity"], "warning")
        XCTAssertEqual(
            invocation.argumentsSHA256,
            SHA256Digest.hexDigest(try Data(contentsOf: fixture.argumentsURL))
        )
        XCTAssertEqual(
            invocation.diagnosticsSHA256,
            SHA256Digest.hexDigest(try Data(contentsOf: fixture.diagnosticsURL))
        )

        let manifestURL = fixture.root.appendingPathComponent("compiler-evidence.json")
        try encoded(manifest).write(to: manifestURL)
        let source = try SourceFile(url: fixture.sourceURL)
        _ = try CompilerEvidenceStore.load(
            from: manifestURL,
            projectRoot: fixture.root,
            sourceFiles: [source],
            compilerRuleIds: compilerRuleIds
        )
    }

    func testCompilerProducerRejectsDiagnosticWithoutStableID() throws {
        let fixture = try CompilerProductionFixture(
            diagnostics: "Sources/App.swift:5:5: warning: oldAPI is deprecated\n"
        )
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                )
            ],
            invocations: [fixture.invocation]
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) {
            XCTAssertTrue($0.localizedDescription.contains("lacks a stable diagnostic ID"))
        }
    }

    func testCompilerProducerRejectsMissingDeterministicFlags() throws {
        let fixture = try CompilerProductionFixture(
            arguments: ["swiftc", "-typecheck", "Sources/App.swift"]
        )
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                )
            ],
            invocations: [fixture.invocation]
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) {
            XCTAssertTrue($0.localizedDescription.contains("-debug-diagnostic-names"))
        }
    }

    func testCompilerProducerUsesEffectiveLastDiagnosticOption() throws {
        let fixture = try CompilerProductionFixture(arguments: [
            "swiftc", "-typecheck", "Sources/App.swift", "-debug-diagnostic-names",
            "-diagnostic-style=llvm", "-locale=en", "-locale", "fr",
        ])
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                )
            ],
            invocations: [fixture.invocation]
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )) {
            XCTAssertTrue($0.localizedDescription.contains("-locale en"))
        }
    }

    func testCompilerProducerLeavesUnmappedShadowedNameClean() throws {
        let fixture = try CompilerProductionFixture(
            diagnostics: "Sources/App.swift:2:1: warning: fixture warning [fixture_warning]\n"
        )
        defer { fixture.cleanup() }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "availability_deprecated",
                    ruleId: "deprecated-api"
                )
            ],
            invocations: [fixture.invocation]
        )

        let manifest = try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )
        XCTAssertTrue(manifest.findings.isEmpty)
        XCTAssertEqual(manifest.coverage.map(\.ruleId), ["deprecated-api"])
    }

    func testCompilerProducerAndMergerUseTheSameInvocationFirstFindingOrder() throws {
        let fixture = try CompilerProductionFixture(
            diagnostics: "Sources/App.swift:5:5: warning: first [a_diagnostic]\n"
        )
        defer { fixture.cleanup() }
        let secondDiagnostics = fixture.root.appendingPathComponent("Exports/second-diagnostics.txt")
        try "Sources/App.swift:5:5: warning: second [z_diagnostic]\n".write(
            to: secondDiagnostics,
            atomically: true,
            encoding: .utf8
        )
        func invocation(id: String, diagnostics: String) -> CompilerEvidenceGenerationInvocation {
            CompilerEvidenceGenerationInvocation(
                id: id,
                moduleName: "App",
                compilerVersion: "Swift 6.3",
                arguments: "Exports/arguments.json",
                diagnostics: diagnostics,
                exitStatus: 0,
                diagnosticsComplete: true,
                sources: ["Sources/App.swift"],
                coveredRuleIds: ["deprecated-api"]
            )
        }
        let spec = CompilerEvidenceGenerationSpec(
            producer: "strictswift-tests/compiler-exporter",
            diagnosticMappings: [
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "a_diagnostic",
                    ruleId: "deprecated-api"
                ),
                CompilerDiagnosticRuleMapping(
                    diagnosticId: "z_diagnostic",
                    ruleId: "deprecated-api"
                ),
            ],
            invocations: [
                invocation(id: "z-invocation", diagnostics: "Exports/diagnostics.txt"),
                invocation(id: "a-invocation", diagnostics: "Exports/second-diagnostics.txt"),
            ]
        )

        let produced = try CompilerEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root,
            compilerRuleIds: compilerRuleIds
        )
        let merged = try EvidenceManifestMerger.mergeCompiler([produced])

        XCTAssertEqual(produced.findings.map(\.invocationId), ["a-invocation", "z-invocation"])
        XCTAssertEqual(merged.findings.map(\.invocationId), produced.findings.map(\.invocationId))
    }

    func testMergeCombinesCoverageAndRejectsDuplicateIdentity() throws {
        let fixture = try CompilerProductionFixture()
        defer { fixture.cleanup() }
        let source = CompilerEvidenceSource(
            path: "Sources/App.swift",
            sha256: SHA256Digest.hexDigest(try Data(contentsOf: fixture.sourceURL))
        )
        func manifest(
            id: String,
            ruleId: String,
            findings: [CompilerDiagnosticEvidence] = []
        ) -> CompilerEvidenceManifest {
            CompilerEvidenceManifest(
                producer: "fixture",
                invocations: [
                    CompilerInvocationEvidence(
                        id: id,
                        moduleName: "App",
                        compilerVersion: "Swift 6",
                        argumentsSHA256: SHA256Digest.hexDigest(id + "-args"),
                        diagnosticsSHA256: SHA256Digest.hexDigest(id + "-diagnostics"),
                        exitStatus: 0,
                        diagnosticsComplete: true,
                        sources: [source]
                    )
                ],
                coverage: [CompilerRuleCoverage(ruleId: ruleId, invocationIds: [id])],
                findings: findings
            )
        }

        let firstFinding = CompilerDiagnosticEvidence(
            ruleId: "deprecated-api",
            invocationId: "one",
            factKind: .diagnostic,
            diagnosticId: "fixture",
            message: "fixture",
            file: "Sources/App.swift",
            line: 1,
            column: 1,
            supportingContext: ["detail": "one"]
        )
        let distinctContext = CompilerDiagnosticEvidence(
            ruleId: "deprecated-api",
            invocationId: "one",
            factKind: .diagnostic,
            diagnosticId: "fixture",
            message: "fixture",
            file: "Sources/App.swift",
            line: 1,
            column: 1,
            supportingContext: ["detail": "two"]
        )
        let first = manifest(
            id: "one",
            ruleId: "deprecated-api",
            findings: [firstFinding, firstFinding, distinctContext]
        )
        let second = manifest(id: "two", ruleId: "deprecated-api")
        let merged = try EvidenceManifestMerger.mergeCompiler([second, first])
        XCTAssertEqual(merged.invocations.map(\.id), ["one", "two"])
        XCTAssertEqual(merged.coverage.first?.invocationIds, ["one", "two"])
        XCTAssertEqual(merged.findings.count, 2)

        XCTAssertThrowsError(try EvidenceManifestMerger.mergeCompiler([first, first])) {
            XCTAssertTrue($0.localizedDescription.contains("duplicate compiler evidence invocation ID"))
        }
    }

    private var projectRuleIds: Set<String> {
        [
            "apple-build-configuration", "apple-bundle-resource",
            "apple-persistence-configuration", "apple-privacy-metadata",
            "apple-target-capability",
        ]
    }

    private var compilerRuleIds: Set<String> {
        ["actor-isolation", "deprecated-api"]
    }

    private func encoded<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }
}

private struct ProjectProductionFixture {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-project-producer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Exports"),
            withIntermediateDirectories: true
        )
        try "import Foundation\n".write(
            to: root.appendingPathComponent("Sources/App.swift"),
            atomically: true,
            encoding: .utf8
        )
        let files: [String: String] = [
            "Exports/build-settings.json": #"{"SWIFT_VERSION":"6","SDKROOT":"iphoneos"}"#,
            "Exports/App.entitlements": Self.plist([
                "<key>com.apple.security.app-sandbox</key><true/>",
                "<key>com.apple.developer.icloud-container-identifiers</key><array><string>iCloud.example.App</string></array>",
                "<key>com.apple.security.application-groups</key><array><string>group.example.shared</string></array>",
            ]),
            "Exports/Info.plist": Self.plist([
                "<key>UIBackgroundModes</key><array><string>remote-notification</string></array>",
                "<key>NSCameraUsageDescription</key><string>Take project photos</string>",
                "<key>FixtureInteger</key><integer>1</integer>",
            ]),
            "Exports/PrivacyInfo.xcprivacy": Self.plist([
                "<key>NSPrivacyAccessedAPITypes</key><array><dict><key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryFileTimestamp</string><key>NSPrivacyAccessedAPITypeReasons</key><array><string>C617.1</string></array></dict></array>",
            ]),
            "Exports/resources.json": #"{"resources":["Localizable.xcstrings","Assets.xcassets","Assets.xcassets"]}"#,
            "Exports/persistence.json": #"{"cloudKitDatabase":"private","migrationOwner":"main-app"}"#,
            "Exports/project-description.json": #"{"target":"App"}"#,
        ]
        for (path, contents) in files {
            try contents.write(
                to: root.appendingPathComponent(path),
                atomically: true,
                encoding: .utf8
            )
        }
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }

    private static func plist(_ body: [String]) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>\(body.joined())</dict></plist>
        """
    }
}

private struct CompilerProductionFixture {
    let root: URL
    let sourceURL: URL
    let argumentsURL: URL
    let diagnosticsURL: URL
    let invocation: CompilerEvidenceGenerationInvocation

    init(
        arguments: [String] = [
            "swiftc", "-typecheck", "Sources/App.swift", "-debug-diagnostic-names",
            "-diagnostic-style", "llvm", "-locale", "en",
        ],
        diagnostics: String = "Sources/App.swift:5:5: warning: 'oldAPI()' is deprecated: use currentAPI [availability_deprecated] [#DeprecatedDeclaration]\n"
    ) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-compiler-producer-\(UUID().uuidString)")
        sourceURL = root.appendingPathComponent("Sources/App.swift")
        argumentsURL = root.appendingPathComponent("Exports/arguments.json")
        diagnosticsURL = root.appendingPathComponent("Exports/diagnostics.txt")
        try FileManager.default.createDirectory(
            at: sourceURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: argumentsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try """
        @available(*, deprecated, message: "use currentAPI")
        func oldAPI() {}

        func call() {
            oldAPI()
        }
        """.write(to: sourceURL, atomically: true, encoding: .utf8)
        try JSONSerialization.data(withJSONObject: arguments).write(to: argumentsURL)
        try diagnostics.write(to: diagnosticsURL, atomically: true, encoding: .utf8)
        invocation = CompilerEvidenceGenerationInvocation(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            arguments: "Exports/arguments.json",
            diagnostics: "Exports/diagnostics.txt",
            exitStatus: 0,
            diagnosticsComplete: true,
            sources: ["Sources/App.swift"],
            coveredRuleIds: ["deprecated-api"]
        )
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
