import Foundation
import XCTest
@testable import SwiftAssistCore

final class EvidenceProductionTests: XCTestCase {
    func testEvidenceProducersRejectOversizedSpecsBeforeDecoding() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-oversized-spec-\(UUID().uuidString)")
        let url = directory.appendingPathComponent("spec.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeSparseFile(
            at: url,
            byteCount: StructuredDocumentLimits.evidenceGenerationSpec + 1
        )

        XCTAssertThrowsError(try CompilerEvidenceProducer.loadSpec(from: url)) { error in
            XCTAssertEqual(
                error as? EvidenceProductionError,
                .invalidSpec("spec exceeds 16 MiB")
            )
        }
        XCTAssertThrowsError(try ProjectEvidenceProducer.loadSpec(from: url)) { error in
            XCTAssertEqual(
                error as? EvidenceProductionError,
                .invalidSpec("spec exceeds 16 MiB")
            )
        }
    }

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
}
