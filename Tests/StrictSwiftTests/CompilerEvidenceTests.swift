import Foundation
import XCTest
@testable import SwiftAssistCore

final class CompilerEvidenceTests: XCTestCase {
    func testSHA256UsesStandardDigest() {
        XCTAssertEqual(
            SHA256Digest.hexDigest("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            SHA256Digest.hexDigest(""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
    }

    func testValidatedCompilerFindingBecomesDeterministicAndGateable() async throws {
        let fixture = try makeFixture(
            source: "@available(*, deprecated)\nfunc oldAPI() {}\noldAPI()\n",
            coverageRuleIds: ["deprecated-api"],
            findings: [
                CompilerDiagnosticEvidence(
                    ruleId: "deprecated-api",
                    invocationId: "compile-app",
                    factKind: .diagnostic,
                    diagnosticId: "availability_deprecated",
                    message: "'oldAPI()' is deprecated",
                    file: "Sources/App.swift",
                    line: 3,
                    column: 1,
                    matchedConstruct: "oldAPI()"
                )
            ]
        )
        defer { fixture.cleanup() }

        let context = AnalysisContext(configuration: .default, projectRoot: fixture.root)
        context.addSourceFile(fixture.sourceFile)
        context.setCompilerEvidence(try fixture.store)
        XCTAssertTrue(context.promoteCompilerCapabilityIfFullyCovered(
            ruleIds: ["deprecated-api"],
            sourceFiles: [fixture.sourceFile]
        ))

        let engine = try RuleEngine(rules: [DeprecatedAPIRule()])
        let findings = await engine.analyze(
            fixture.sourceFile,
            in: context,
            configuration: .default
        )

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.ruleId, "deprecated-api")
        XCTAssertEqual(finding.evidence, .deterministic)
        XCTAssertEqual(finding.provenance, .compiler)
        XCTAssertTrue(finding.gateable)
        XCTAssertEqual(finding.matchedConstruct, "oldAPI()")
        XCTAssertEqual(finding.supportingContext["compilerDiagnosticId"], "availability_deprecated")
        XCTAssertEqual(finding.supportingContext["moduleName"], "App")
        XCTAssertTrue(context.capabilities.contains(.compiler))
        XCTAssertTrue(context.skippedRules.isEmpty)
    }

    func testEveryCompilerRuleConsumesOnlyItsCoveredEvidence() async throws {
        for ruleId in compilerRuleIds {
            let factKind: CompilerEvidenceFactKind = [
                "main-actor-blocking", "critical-section-await",
            ].contains(ruleId) ? .resolvedCall : .diagnostic
            var supportingContext: [String: String] = [:]
            if ruleId == "main-actor-blocking" {
                supportingContext = ["isMainActorIsolated": "true", "knownBlockingAPI": "true"]
            } else if ruleId == "critical-section-await" {
                supportingContext = [
                    "lockDeclarationUSR": "s:Foundation.NSLock",
                    "lockScope": "1:1-1:20",
                ]
            }
            let fixture = try makeFixture(
                source: "func value() {}\n",
                coverageRuleIds: [ruleId],
                findings: [
                    CompilerDiagnosticEvidence(
                        ruleId: ruleId,
                        invocationId: "compile-app",
                        factKind: factKind,
                        diagnosticId: factKind == .diagnostic ? "swift-\(ruleId)" : nil,
                        declarationUSR: factKind == .resolvedCall ? "s:4Test5valueyyF" : nil,
                        message: "compiler-backed \(ruleId)",
                        file: "Sources/App.swift",
                        line: 1,
                        column: 1,
                        supportingContext: supportingContext
                    )
                ]
            )
            defer { fixture.cleanup() }
            let configuration = Configuration(
                advanced: AdvancedConfiguration(ruleSettings: [
                    ruleId: RuleSpecificConfiguration(ruleId: ruleId, enabled: true)
                ])
            )
            let context = AnalysisContext(configuration: configuration, projectRoot: fixture.root)
            context.setCompilerEvidence(try fixture.store)
            let engine = try RuleEngine(rules: [try makeCompilerRule(ruleId)])
            let findings = await engine.analyze(
                fixture.sourceFile,
                in: context,
                configuration: configuration
            )

            XCTAssertEqual(findings.map(\.ruleId), [ruleId], "Missing evidence route for \(ruleId)")
            XCTAssertEqual(findings.first?.provenance, .compiler)
            XCTAssertTrue(findings.first?.gateable == true)
        }
    }

    func testPartialEvidenceSupportsOnlyCoveredRuleAndCannotPromoteCapability() async throws {
        let fixture = try makeFixture(
            source: "actor Store { nonisolated func read() { _ = self } }\n",
            coverageRuleIds: ["deprecated-api"],
            findings: []
        )
        defer { fixture.cleanup() }

        let context = AnalysisContext(configuration: .default, projectRoot: fixture.root)
        context.addSourceFile(fixture.sourceFile)
        context.setCompilerEvidence(try fixture.store)
        XCTAssertFalse(context.promoteCompilerCapabilityIfFullyCovered(
            ruleIds: ["actor-isolation", "deprecated-api"],
            sourceFiles: [fixture.sourceFile]
        ))

        let engine = try RuleEngine(rules: [ActorIsolationRule(), DeprecatedAPIRule()])
        await engine.recordCapabilityAbstentions(
            for: [fixture.sourceFile],
            in: context,
            configuration: .default
        )
        let findings = await engine.analyze(
            fixture.sourceFile,
            in: context,
            configuration: .default
        )

        XCTAssertTrue(findings.isEmpty, "Lexical actor heuristics must not run without compiler evidence")
        XCTAssertFalse(context.capabilities.contains(.compiler))
        XCTAssertEqual(context.skippedRules.map(\.ruleId), ["actor-isolation"])
    }

    func testCoveredShadowedNameWithNoCompilerFindingStaysClean() async throws {
        let fixture = try makeFixture(
            source: "func oldAPI() {}\noldAPI()\n",
            coverageRuleIds: ["deprecated-api"],
            findings: []
        )
        defer { fixture.cleanup() }
        let context = AnalysisContext(configuration: .default, projectRoot: fixture.root)
        context.addSourceFile(fixture.sourceFile)
        context.setCompilerEvidence(try fixture.store)

        let engine = try RuleEngine(rules: [DeprecatedAPIRule()])
        let findings = await engine.analyze(
            fixture.sourceFile,
            in: context,
            configuration: .default
        )
        XCTAssertTrue(findings.isEmpty)
    }

    func testAnalyzerRequiresCompleteEnabledCompilerCoverage() async throws {
        let fixture = try makeFixture(
            source: "@available(*, deprecated) func oldAPI() {}\noldAPI()\n",
            coverageRuleIds: ["deprecated-api"],
            findings: [
                CompilerDiagnosticEvidence(
                    ruleId: "deprecated-api",
                    invocationId: "compile-app",
                    factKind: .diagnostic,
                    diagnosticId: "availability_deprecated",
                    message: "'oldAPI()' is deprecated",
                    file: "Sources/App.swift",
                    line: 2,
                    column: 1
                )
            ]
        )
        defer { fixture.cleanup() }

        let compilerRuleIds = RuleEngine.defaultRegistry.descriptors
            .filter { $0.provenance == .compiler }
            .map(\.id)
        let settings = Dictionary(uniqueKeysWithValues: compilerRuleIds.map { ruleId in
            (
                ruleId,
                RuleSpecificConfiguration(
                    ruleId: ruleId,
                    enabled: ruleId == "deprecated-api",
                    severity: .error
                )
            )
        })
        let configuration = Configuration(
            advanced: AdvancedConfiguration(ruleSettings: settings),
            requiredCapabilities: [.compiler],
            compilerEvidence: fixture.manifestURL.path
        )
        let result = try await Analyzer(
            configuration: configuration,
            projectRoot: fixture.root
        ).analyzeDetailed(paths: [fixture.sourceFile.url.path])

        XCTAssertTrue(result.capabilities.contains(.compiler))
        XCTAssertEqual(result.violations.map(\.ruleId), ["deprecated-api"])
        XCTAssertTrue(result.skippedRules.allSatisfy { $0.ruleId != "deprecated-api" })
    }

    func testAddingCompilerCapabilityDirectlyCannotBypassEvidenceValidation() async throws {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/StrictSwiftCompilerEvidence.swift"),
            source: "@available(*, deprecated) func oldAPI() {}\noldAPI()\n"
        )
        let context = AnalysisContext(
            configuration: .default,
            projectRoot: URL(fileURLWithPath: "/tmp")
        )
        context.addCapabilities([.compiler])

        let engine = try RuleEngine(rules: [DeprecatedAPIRule()])
        let findings = await engine.analyze(sourceFile, in: context, configuration: .default)

        XCTAssertTrue(findings.isEmpty)
        XCTAssertFalse(context.capabilities.contains(.compiler))
        XCTAssertEqual(context.skippedRules.map(\.ruleId), ["deprecated-api"])
    }

    func testSourceHashMismatchRejectsEntireManifest() throws {
        let fixture = try makeFixture(
            source: "func current() {}\n",
            coverageRuleIds: ["deprecated-api"],
            findings: [],
            sourceSHA256: SHA256Digest.hexDigest("func stale() {}\n"),
            loadStore: false
        )
        defer { fixture.cleanup() }

        XCTAssertThrowsError(
            try CompilerEvidenceStore.load(
                from: fixture.manifestURL,
                projectRoot: fixture.root,
                sourceFiles: [fixture.sourceFile],
                compilerRuleIds: ["deprecated-api"]
            )
        ) { error in
            guard case CompilerEvidenceError.sourceMismatch(let path, _, _) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(path, "Sources/App.swift")
        }
    }

    func testIncompleteInvocationAndOutOfRangeLocationAreRejected() throws {
        XCTAssertThrowsError(
            try makeFixture(
                source: "func value() {}\n",
                coverageRuleIds: ["deprecated-api"],
                findings: [],
                diagnosticsComplete: false
            )
        )

        XCTAssertThrowsError(
            try makeFixture(
                source: "func value() {}\n",
                coverageRuleIds: ["deprecated-api"],
                findings: [
                    CompilerDiagnosticEvidence(
                        ruleId: "deprecated-api",
                        invocationId: "compile-app",
                        factKind: .diagnostic,
                        diagnosticId: "availability_deprecated",
                        message: "deprecated",
                        file: "Sources/App.swift",
                        line: 8,
                        column: 1
                    )
                ]
            )
        )
    }

    func testOldSchemaAndUnknownKeysAreRejected() throws {
        let fixture = try makeFixture(
            source: "func value() {}\n",
            coverageRuleIds: ["deprecated-api"],
            findings: [],
            loadStore: false
        )
        defer { fixture.cleanup() }

        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: fixture.manifestURL)) as? [String: Any]
        )
        object["schema"] = 1
        try JSONSerialization.data(withJSONObject: object).write(to: fixture.manifestURL)
        XCTAssertThrowsError(try load(fixture)) { error in
            XCTAssertEqual(error as? CompilerEvidenceError, .unsupportedSchema(1))
        }

        object["schema"] = 2
        object["mystery"] = true
        try JSONSerialization.data(withJSONObject: object).write(to: fixture.manifestURL)
        XCTAssertThrowsError(try load(fixture)) { error in
            guard case CompilerEvidenceError.invalidManifest(let detail) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(detail.contains("manifest.mystery"))
        }
    }

    func testResolvedCallRequiresACompilerDeclarationIdentity() throws {
        XCTAssertThrowsError(
            try makeFixture(
                source: "func run() async {}\n",
                coverageRuleIds: ["main-actor-blocking"],
                findings: [
                    CompilerDiagnosticEvidence(
                        ruleId: "main-actor-blocking",
                        invocationId: "compile-app",
                        factKind: .resolvedCall,
                        message: "blocking call on MainActor",
                        file: "Sources/App.swift",
                        line: 1,
                        column: 1
                    )
                ]
            )
        )
    }

    func testConfigurationRoundTripsCompilerEvidencePath() throws {
        let configuration = Configuration(compilerEvidence: ".strictswift/compiler-evidence.json")
        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(Configuration.self, from: data)
        XCTAssertEqual(decoded.compilerEvidence, ".strictswift/compiler-evidence.json")
    }

    private func makeFixture(
        source: String,
        coverageRuleIds: [String],
        findings: [CompilerDiagnosticEvidence],
        sourceSHA256: String? = nil,
        diagnosticsComplete: Bool = true,
        loadStore: Bool = true
    ) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-compiler-evidence-\(UUID().uuidString)")
        let sourceURL = root.appendingPathComponent("Sources/App.swift")
        try FileManager.default.createDirectory(
            at: sourceURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try source.write(to: sourceURL, atomically: true, encoding: .utf8)
        let sourceFile = try SourceFile(url: sourceURL, moduleName: "App")

        let invocation = CompilerInvocationEvidence(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            argumentsSHA256: SHA256Digest.hexDigest("swiftc -typecheck Sources/App.swift"),
            diagnosticsSHA256: SHA256Digest.hexDigest("complete diagnostics"),
            exitStatus: 0,
            diagnosticsComplete: diagnosticsComplete,
            sources: [
                CompilerEvidenceSource(
                    path: "Sources/App.swift",
                    sha256: sourceSHA256 ?? sourceFile.contentSHA256
                )
            ]
        )
        let manifest = CompilerEvidenceManifest(
            producer: "strictswift-test-compiler-adapter",
            invocations: [invocation],
            coverage: coverageRuleIds.map {
                CompilerRuleCoverage(ruleId: $0, invocationIds: [invocation.id])
            },
            findings: findings
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestURL = root.appendingPathComponent("compiler-evidence.json")
        try encoder.encode(manifest).write(to: manifestURL)

        let store: CompilerEvidenceStore?
        if loadStore {
            store = try CompilerEvidenceStore.load(
                from: manifestURL,
                projectRoot: root,
                sourceFiles: [sourceFile],
                compilerRuleIds: compilerRuleIds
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

    private func load(_ fixture: Fixture) throws -> CompilerEvidenceStore {
        try CompilerEvidenceStore.load(
            from: fixture.manifestURL,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: ["deprecated-api"]
        )
    }

    private var compilerRuleIds: Set<String> {
        [
            "actor-isolation", "api-availability", "app-extension-api",
            "critical-section-await", "data-race", "deprecated-api",
            "exclusive-access", "global-state", "main-actor-blocking", "main-thread-ui",
            "mutable-static", "non-sendable-capture",
        ]
    }

    private func makeCompilerRule(_ ruleId: String) throws -> Rule {
        switch ruleId {
        case "actor-isolation": return ActorIsolationRule()
        case "api-availability": return APIAvailabilityRule()
        case "app-extension-api": return AppExtensionAPIRule()
        case "critical-section-await": return CriticalSectionAwaitRule()
        case "data-race": return DataRaceRule()
        case "deprecated-api": return DeprecatedAPIRule()
        case "exclusive-access": return ExclusiveAccessRule()
        case "global-state": return GlobalStateRule()
        case "main-actor-blocking": return MainActorBlockingRule()
        case "main-thread-ui": return MainThreadUIRule()
        case "mutable-static": return MutableStaticRule()
        case "non-sendable-capture": return NonSendableCaptureRule()
        default:
            throw CompilerEvidenceError.invalidManifest("unknown test compiler rule \(ruleId)")
        }
    }

    private struct Fixture {
        let root: URL
        let sourceFile: SourceFile
        let manifestURL: URL
        private let optionalStore: CompilerEvidenceStore?

        init(
            root: URL,
            sourceFile: SourceFile,
            manifestURL: URL,
            store: CompilerEvidenceStore?
        ) {
            self.root = root
            self.sourceFile = sourceFile
            self.manifestURL = manifestURL
            self.optionalStore = store
        }

        var store: CompilerEvidenceStore {
            get throws {
                guard let optionalStore else {
                    throw CompilerEvidenceError.invalidManifest("fixture store was not loaded")
                }
                return optionalStore
            }
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
