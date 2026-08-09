import Foundation
@testable import SwiftAssistCore
import XCTest

final class CompilerOwnershipEvidenceTests: XCTestCase {
    func testProducerBindsNormalizedArtifactArgumentsAndSources() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let exports = fixture.root.appendingPathComponent("Exports")
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        let argumentsURL = exports.appendingPathComponent("arguments.json")
        let arguments = Data(#"["swiftc","-O","Sources/App/App.swift"]"#.utf8)
        try arguments.write(to: argumentsURL)
        let artifact = CompilerOwnershipNormalizedArtifact(
            invocationId: "compile-App-release-arm64",
            functions: [
                CompilerOwnershipFunctionCoverage(
                    identity: "compiler-function:run",
                    declarationUSR: "s:App3runyyF",
                    factKinds: [.heapObjectAllocationSite]
                ),
            ],
            facts: [
                CompilerOwnershipFact(
                    invocationId: "compile-App-release-arm64",
                    functionIdentity: "compiler-function:run",
                    declarationUSR: "s:App3runyyF",
                    factKind: .heapObjectAllocationSite,
                    siteIdentity: hash("generated-site"),
                    file: "Sources/App/App.swift",
                    line: 1,
                    column: 1
                ),
            ]
        )
        let artifactURL = exports.appendingPathComponent("ownership.json")
        try encode(artifact, to: artifactURL)
        let spec = CompilerOwnershipEvidenceGenerationSpec(
            producer: "fixture-adapter/0.1",
            invocations: [
                CompilerOwnershipGenerationInvocation(
                    id: "compile-App-release-arm64",
                    moduleName: "App",
                    compilerVersion: "Swift 6.2",
                    toolchainIdentity: hash("toolchain"),
                    targetTriple: "arm64-apple-macosx",
                    optimisationMode: "O",
                    wholeModule: true,
                    argumentsArtifact: "Exports/arguments.json",
                    ownershipArtifact: "Exports/ownership.json",
                    producerVersion: "0.1",
                    normalisationVersion: "1",
                    completed: true,
                    factsComplete: true,
                    sources: ["Sources/App/App.swift"]
                ),
            ]
        )

        let manifest = try CompilerOwnershipEvidenceProducer.generate(
            spec: spec,
            projectRoot: fixture.root
        )

        XCTAssertEqual(manifest.invocations[0].argumentsSHA256, SHA256Digest.hexDigest(arguments))
        XCTAssertEqual(
            manifest.invocations[0].artifactSHA256,
            try SHA256Digest.hexDigest(contentsOf: artifactURL)
        )
        XCTAssertEqual(manifest.invocations[0].sources[0].sha256, fixture.sourceHash)
        XCTAssertEqual(manifest.facts.count, 1)
    }

    func testStrictManifestLoadsAndProducesCapabilityOverlay() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let manifest = makeManifest(sourceHash: fixture.sourceHash)
        let url = fixture.root.appendingPathComponent("ownership.json")
        try encode(manifest, to: url)

        let store = try CompilerOwnershipEvidenceStore.load(
            from: url,
            projectRoot: fixture.root
        )

        XCTAssertEqual(store.availability, .available)
        XCTAssertEqual(store.facts(functionIdentity: "compiler-function:run").count, 1)
        XCTAssertEqual(
            store.workspaceOverlay.capabilityStatuses.first?.capability,
            .compilerOwnership
        )
        XCTAssertEqual(store.workspaceOverlay.supportingArtifactSHA256, [store.manifestSHA256])
    }

    func testPartialCoverageRemainsDegradedRatherThanRejectedOrPromoted() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let complete = makeManifest(sourceHash: fixture.sourceHash)
        let invocation = makeInvocation(sourceHash: fixture.sourceHash, factsComplete: false)
        let manifest = CompilerOwnershipEvidenceManifest(
            producer: complete.producer,
            invocations: [invocation],
            coverage: complete.coverage,
            facts: complete.facts
        )

        let store = try CompilerOwnershipEvidenceStore(
            manifest: manifest,
            manifestSHA256: hash("manifest"),
            projectRoot: fixture.root
        )

        XCTAssertEqual(store.availability, .degraded)
        XCTAssertFalse(store.workspaceOverlay.capabilityStatuses[0].authoritative)
    }

    func testRejectsStaleSourceAndUnknownNestedKey() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let stale = makeManifest(sourceHash: hash("stale"))
        let staleURL = fixture.root.appendingPathComponent("stale.json")
        try encode(stale, to: staleURL)
        XCTAssertThrowsError(
            try CompilerOwnershipEvidenceStore.load(from: staleURL, projectRoot: fixture.root)
        ) { error in
            guard case CompilerOwnershipEvidenceError.sourceMismatch = error else {
                return XCTFail("Expected sourceMismatch, got \(error)")
            }
        }

        let validURL = fixture.root.appendingPathComponent("unknown.json")
        let data = try JSONEncoder().encode(makeManifest(sourceHash: fixture.sourceHash))
        var root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        var facts = try XCTUnwrap(root["facts"] as? [[String: Any]])
        facts[0]["inventedCount"] = 9
        root["facts"] = facts
        try JSONSerialization.data(withJSONObject: root).write(to: validURL)
        XCTAssertThrowsError(
            try CompilerOwnershipEvidenceStore.load(from: validURL, projectRoot: fixture.root)
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("facts[0].inventedCount"))
        }
    }

    func testRejectsUnboundCoverageAndFactLocationsAtTrustBoundaries() throws {
        let projectRoot = URL(fileURLWithPath: "/virtual/Project")
        let sourceFile = SourceFile(
            url: projectRoot.appendingPathComponent("Sources/App/App.swift"),
            source: "func run() {}\n"
        )
        let valid = makeManifest(sourceHash: sourceFile.contentSHA256)
        let unknownInvocationCoverage = CompilerOwnershipEvidenceManifest(
            producer: valid.producer,
            invocations: valid.invocations,
            coverage: [
                CompilerOwnershipInvocationCoverage(
                    invocationId: "compile-Unknown-release-arm64",
                    functions: valid.coverage[0].functions
                ),
            ],
            facts: []
        )
        let factWithoutCoverage = CompilerOwnershipEvidenceManifest(
            producer: valid.producer,
            invocations: valid.invocations,
            coverage: [],
            facts: valid.facts
        )
        let fact = valid.facts[0]
        let factOutsideInvocation = CompilerOwnershipEvidenceManifest(
            producer: valid.producer,
            invocations: valid.invocations,
            coverage: valid.coverage,
            facts: [
                CompilerOwnershipFact(
                    invocationId: fact.invocationId,
                    functionIdentity: fact.functionIdentity,
                    declarationUSR: fact.declarationUSR,
                    factKind: fact.factKind,
                    siteIdentity: fact.siteIdentity,
                    file: "Sources/Other/Other.swift",
                    line: fact.line,
                    column: fact.column
                ),
            ]
        )

        let errors = [unknownInvocationCoverage, factWithoutCoverage, factOutsideInvocation].map {
            validationError($0, projectRoot: projectRoot, sourceFiles: [sourceFile])
        }
        XCTAssertEqual(errors, [
            .invalidManifest(
                "coverage references unknown invocation 'compile-Unknown-release-arm64'"
            ),
            .invalidManifest("fact is not backed by declared invocation/function coverage"),
            .invalidManifest(
                "fact source 'Sources/Other/Other.swift' is outside invocation "
                    + "'compile-App-release-arm64'"
            ),
        ])
    }

    func testComparisonRequiresMatchedBuildIdentityAndReportsSiteDeltas() {
        let sourceHash = hash("source")
        let baseline = makeManifest(sourceHash: sourceHash)
        let added = CompilerOwnershipFact(
            invocationId: "compile-App-release-arm64",
            functionIdentity: "compiler-function:run",
            declarationUSR: "s:App3runyyF",
            factKind: .heapObjectAllocationSite,
            siteIdentity: hash("allocation-2"),
            file: "Sources/App/App.swift",
            line: 2,
            column: 1
        )
        let candidate = CompilerOwnershipEvidenceManifest(
            producer: baseline.producer,
            invocations: baseline.invocations,
            coverage: baseline.coverage,
            facts: baseline.facts + [added]
        )

        let comparison = CompilerOwnershipEvidenceComparator.compare(
            baseline: baseline,
            candidate: candidate
        )

        XCTAssertEqual(comparison.outcome, .comparable)
        let allocation = comparison.deltas.first { $0.factKind == .heapObjectAllocationSite }
        XCTAssertEqual(allocation?.delta, 1)
        XCTAssertEqual(allocation?.addedSiteIdentities.count, 1)

        let mismatchedInvocation = makeInvocation(
            sourceHash: sourceHash,
            optimisationMode: "Onone"
        )
        let mismatched = CompilerOwnershipEvidenceManifest(
            producer: baseline.producer,
            invocations: [mismatchedInvocation],
            coverage: baseline.coverage,
            facts: baseline.facts
        )
        let refused = CompilerOwnershipEvidenceComparator.compare(
            baseline: baseline,
            candidate: mismatched
        )
        XCTAssertEqual(refused.outcome, .unassessable)
        XCTAssertEqual(refused.reason, "compiler-ownership-toolchain-or-build-mismatch")
    }

    private func makeFixture() throws -> (root: URL, sourceHash: String) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-compiler-ownership-\(UUID().uuidString)")
        let source = root.appendingPathComponent("Sources/App/App.swift")
        try FileManager.default.createDirectory(
            at: source.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = Data("func run() {}\n".utf8)
        try data.write(to: source)
        return (root, SHA256Digest.hexDigest(data))
    }

    private func makeManifest(sourceHash: String) -> CompilerOwnershipEvidenceManifest {
        CompilerOwnershipEvidenceManifest(
            producer: "swiftassist-swift-ownership-adapter/0.1",
            invocations: [makeInvocation(sourceHash: sourceHash)],
            coverage: [
                CompilerOwnershipInvocationCoverage(
                    invocationId: "compile-App-release-arm64",
                    functions: [
                        CompilerOwnershipFunctionCoverage(
                            identity: "compiler-function:run",
                            declarationUSR: "s:App3runyyF",
                            factKinds: [.heapObjectAllocationSite]
                        ),
                    ]
                ),
            ],
            facts: [
                CompilerOwnershipFact(
                    invocationId: "compile-App-release-arm64",
                    functionIdentity: "compiler-function:run",
                    declarationUSR: "s:App3runyyF",
                    factKind: .heapObjectAllocationSite,
                    siteIdentity: hash("allocation-1"),
                    file: "Sources/App/App.swift",
                    line: 1,
                    column: 1
                ),
            ]
        )
    }

    private func makeInvocation(
        sourceHash: String,
        optimisationMode: String = "O",
        factsComplete: Bool = true
    ) -> CompilerOwnershipInvocation {
        CompilerOwnershipInvocation(
            id: "compile-App-release-arm64",
            moduleName: "App",
            compilerVersion: "Swift 6.2",
            toolchainIdentity: hash("toolchain"),
            targetTriple: "arm64-apple-macosx15.0",
            optimisationMode: optimisationMode,
            wholeModule: true,
            argumentsSHA256: hash("arguments"),
            artifactSHA256: hash("artifact"),
            producerVersion: "0.1",
            normalisationVersion: "1",
            completed: true,
            factsComplete: factsComplete,
            sources: [
                CompilerEvidenceSource(path: "Sources/App/App.swift", sha256: sourceHash),
            ]
        )
    }

    private func hash(_ value: String) -> String {
        SHA256Digest.hexDigest(value)
    }

    private func validationError(
        _ manifest: CompilerOwnershipEvidenceManifest,
        projectRoot: URL,
        sourceFiles: [SourceFile]
    ) -> CompilerOwnershipEvidenceError? {
        do {
            _ = try CompilerOwnershipEvidenceStore(
                manifest: manifest,
                manifestSHA256: hash("manifest"),
                projectRoot: projectRoot,
                sourceFiles: sourceFiles
            )
            return nil
        } catch let error as CompilerOwnershipEvidenceError {
            return error
        } catch {
            return .invalidManifest("unexpected error: \(error)")
        }
    }

    private func encode<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url)
    }
}
