import Foundation
import XCTest
@testable import SwiftAssistCore

extension CompilerEvidenceTests {
    func testCompilerEvidenceBundleCombinesDisjointNativeAuthorities() throws {
        let fixture = try makeFixture(
            source: "@MainActor func run() {}\n",
            coverageRuleIds: ["deprecated-api"],
            findings: [
                CompilerDiagnosticEvidence(
                    ruleId: "deprecated-api",
                    invocationId: "compile-app",
                    factKind: .diagnostic,
                    diagnosticId: "availability_deprecated",
                    message: "run() is deprecated",
                    file: "Sources/App.swift",
                    line: 1,
                    column: 1
                ),
            ],
            loadStore: false
        )
        defer { fixture.cleanup() }
        let manifestData = try readTestArtifact(from: fixture.manifestURL)
        let manifest = try JSONDecoder().decode(CompilerEvidenceManifest.self, from: manifestData)
        let artifact = schema3ResolvedCallArtifact(
            sourceFile: fixture.sourceFile,
            calls: [
                CompilerResolvedCall(
                    ruleId: "main-actor-blocking",
                    declarationUSR: "s:10Foundation6ThreadC5sleep8forTimeIntervalySd_tFZ",
                    message: "Thread.sleep blocks the main actor",
                    file: "Sources/App.swift",
                    line: 1,
                    column: 1,
                    supportingContext: [
                        "isMainActorIsolated": "true",
                        "knownBlockingAPI": "true",
                    ]
                ),
            ]
        )
        let bundle = try EvidenceManifestMerger.bundleCompiler(
            manifests: [manifest],
            resolvedCallArtifacts: [artifact]
        )
        let bundleData = try encoded(bundle)
        let store = try CompilerEvidenceStore.loadBundle(
            bundleData,
            path: fixture.root.appendingPathComponent("compiler-bundle.json").path,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds,
            currentSwiftVersion: "6.3.3",
            currentBuildMetadataSHA256: String(repeating: "a", count: 64)
        )

        XCTAssertTrue(store.covers(ruleId: "deprecated-api", sourceFile: fixture.sourceFile))
        XCTAssertTrue(store.covers(ruleId: "main-actor-blocking", sourceFile: fixture.sourceFile))
        let diagnostic = try XCTUnwrap(store.violations(
            ruleId: "deprecated-api",
            sourceFile: fixture.sourceFile,
            category: .safety,
            severity: .warning
        ).first)
        let resolvedCall = try XCTUnwrap(store.violations(
            ruleId: "main-actor-blocking",
            sourceFile: fixture.sourceFile,
            category: .concurrency,
            severity: .error
        ).first)
        XCTAssertEqual(diagnostic.supportingContext["compilerDiagnosticId"], "availability_deprecated")
        XCTAssertEqual(
            resolvedCall.supportingContext["compilerEvidenceKind"],
            CompilerResolvedCallArtifact.formatIdentifier
        )
        XCTAssertEqual(
            diagnostic.supportingContext["compilerEvidenceBundleSHA256"],
            store.manifestSHA256
        )
        XCTAssertEqual(
            resolvedCall.supportingContext["compilerEvidenceBundleSHA256"],
            store.manifestSHA256
        )
        XCTAssertNotEqual(
            diagnostic.supportingContext["compilerEvidenceSHA256"],
            resolvedCall.supportingContext["compilerEvidenceSHA256"]
        )
    }

    func testCompilerEvidenceBundleRejectsOverlappingRuleSourceAuthority() throws {
        let fixture = try makeFixture(
            source: "@MainActor func run() {}\n",
            coverageRuleIds: ["deprecated-api"],
            findings: [],
            loadStore: false
        )
        defer { fixture.cleanup() }
        let first = schema3ResolvedCallArtifact(sourceFile: fixture.sourceFile, calls: [])
        let second = schema3ResolvedCallArtifact(
            sourceFile: fixture.sourceFile,
            calls: [
                CompilerResolvedCall(
                    ruleId: "main-actor-blocking",
                    declarationUSR: "s:10Foundation6ThreadC5sleep8forTimeIntervalySd_tFZ",
                    message: "Thread.sleep blocks the main actor",
                    file: "Sources/App.swift",
                    line: 1,
                    column: 1,
                    supportingContext: [
                        "isMainActorIsolated": "true",
                        "knownBlockingAPI": "true",
                    ]
                ),
            ]
        )
        let bundle = try EvidenceManifestMerger.bundleCompiler(
            manifests: [],
            resolvedCallArtifacts: [first, second]
        )
        let data = try encoded(bundle)

        XCTAssertThrowsError(try CompilerEvidenceStore.loadBundle(
            data,
            path: fixture.root.appendingPathComponent("overlap.json").path,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds,
            currentSwiftVersion: "6.3.3",
            currentBuildMetadataSHA256: String(repeating: "a", count: 64)
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains(
                "overlaps coverage for rule 'main-actor-blocking'"
            ))
        }
    }

    func testCompilerEvidenceBundleRejectsUnknownNestedManifestKeys() throws {
        let fixture = try makeFixture(
            source: "func run() {}\n",
            coverageRuleIds: ["deprecated-api"],
            findings: [],
            loadStore: false
        )
        defer { fixture.cleanup() }
        let manifest = try JSONDecoder().decode(
            CompilerEvidenceManifest.self,
            from: readTestArtifact(from: fixture.manifestURL)
        )
        let artifact = schema3ResolvedCallArtifact(sourceFile: fixture.sourceFile, calls: [])
        let bundle = try EvidenceManifestMerger.bundleCompiler(
            manifests: [manifest],
            resolvedCallArtifacts: [artifact]
        )
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded(bundle)) as? [String: Any]
        )
        var manifests = try XCTUnwrap(object["manifests"] as? [[String: Any]])
        manifests[0]["unexpected"] = true
        object["manifests"] = manifests
        let malformed = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])

        XCTAssertThrowsError(try CompilerEvidenceStore.loadBundle(
            malformed,
            path: fixture.root.appendingPathComponent("unknown-key.json").path,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds,
            currentSwiftVersion: "6.3.3",
            currentBuildMetadataSHA256: String(repeating: "a", count: 64)
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("unknown key 'manifest.unexpected'"))
        }
    }

    func testConfigurationRoundTripsCompilerEvidencePath() throws {
        let configuration = Configuration(compilerEvidence: ".strictswift/compiler-evidence.json")
        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(Configuration.self, from: data)
        XCTAssertEqual(decoded.compilerEvidence, ".strictswift/compiler-evidence.json")
    }
}
