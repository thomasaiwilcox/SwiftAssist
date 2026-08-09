import Foundation
@testable import SwiftAssistCore

extension CompilerEvidenceTests {
    func makeFixture(
        source: String,
        coverageRuleIds: [String],
        findings: [CompilerDiagnosticEvidence],
        sourceSHA256: String? = nil,
        diagnosticsComplete: Bool = true,
        exitStatus: Int32 = 0,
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

        let hasResolvedCallCoverage = !Set(coverageRuleIds).isDisjoint(with: [
            "main-actor-blocking", "critical-section-await",
        ])
        let invocation = CompilerInvocationEvidence(
            id: "compile-app",
            moduleName: "App",
            compilerVersion: "Swift 6.3",
            argumentsSHA256: SHA256Digest.hexDigest("swiftc -typecheck Sources/App.swift"),
            diagnosticsSHA256: SHA256Digest.hexDigest("complete diagnostics"),
            exitStatus: exitStatus,
            diagnosticsComplete: diagnosticsComplete,
            resolvedCallsSHA256: hasResolvedCallCoverage
                ? SHA256Digest.hexDigest("complete resolved-call export")
                : nil,
            resolvedCallsComplete: hasResolvedCallCoverage ? true : nil,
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

    func load(_ fixture: Fixture) throws -> CompilerEvidenceStore {
        try CompilerEvidenceStore.load(
            from: fixture.manifestURL,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: ["deprecated-api"]
        )
    }

    func makeResolvedCallArtifactFixture(
        schema: Int = 2,
        coveredRuleIds: [String]? = nil,
        calls: [CompilerResolvedCall]
    ) throws -> ResolvedCallArtifactFixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-direct-resolved-calls-\(UUID().uuidString)")
        let sourceURL = root.appendingPathComponent("Sources/App.swift")
        try FileManager.default.createDirectory(
            at: sourceURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "@MainActor func run() {}\n".write(
            to: sourceURL,
            atomically: true,
            encoding: .utf8
        )
        let sourceFile = try SourceFile(url: sourceURL, moduleName: "App")
        let buildHash = String(repeating: "a", count: 64)
        let swiftVersion = "6.3.3"
        let artifact = CompilerResolvedCallArtifact(
            schema: schema,
            provenance: CompilerResolvedCallExportProvenance(
                swiftVersion: swiftVersion,
                buildMetadataSHA256: buildHash
            ),
            sources: [CompilerEvidenceSource(
                path: "Sources/App.swift",
                sha256: sourceFile.contentSHA256
            )],
            coveredRuleIds: coveredRuleIds,
            calls: calls
        )
        let artifactData = try JSONEncoder().encode(artifact)
        let artifactURL = root.appendingPathComponent("resolved-calls.json")
        try artifactData.write(to: artifactURL)
        return ResolvedCallArtifactFixture(
            root: root,
            sourceFile: sourceFile,
            artifactURL: artifactURL,
            artifactData: artifactData,
            swiftVersion: swiftVersion,
            buildHash: buildHash
        )
    }

    func schema3ResolvedCallArtifact(
        sourceFile: SourceFile,
        calls: [CompilerResolvedCall]
    ) -> CompilerResolvedCallArtifact {
        CompilerResolvedCallArtifact(
            provenance: CompilerResolvedCallExportProvenance(
                swiftVersion: "6.3.3",
                buildMetadataSHA256: String(repeating: "a", count: 64)
            ),
            sources: [CompilerEvidenceSource(
                path: "Sources/App.swift",
                sha256: sourceFile.contentSHA256
            )],
            coveredRuleIds: ["main-actor-blocking"],
            calls: calls
        )
    }

    func encoded<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }

    func loadResolvedCallArtifact(
        _ fixture: ResolvedCallArtifactFixture
    ) throws -> CompilerEvidenceStore {
        try CompilerEvidenceStore.loadResolvedCallArtifact(
            fixture.artifactData,
            path: fixture.artifactURL.path,
            projectRoot: fixture.root,
            sourceFiles: [fixture.sourceFile],
            compilerRuleIds: compilerRuleIds,
            currentSwiftVersion: fixture.swiftVersion,
            currentBuildMetadataSHA256: fixture.buildHash
        )
    }

    var compilerRuleIds: Set<String> {
        [
            "actor-isolation", "api-availability", "app-extension-api",
            "critical-section-await", "data-race", "deprecated-api",
            "exclusive-access", "global-state", "main-actor-blocking", "main-thread-ui",
            "mutable-static", "non-sendable-capture",
        ]
    }

    func makeCompilerRule(_ ruleId: String) throws -> Rule {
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

    struct Fixture {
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
            // best-effort: fixture teardown must not replace the test result
            // strictswift:ignore test-isolation -- makeFixture supplies only its UUID-scoped temporary root.
            try? FileManager.default.removeItem(at: root)
        }
    }

    struct ResolvedCallArtifactFixture {
        let root: URL
        let sourceFile: SourceFile
        let artifactURL: URL
        let artifactData: Data
        let swiftVersion: String
        let buildHash: String

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
