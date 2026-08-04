import Foundation
@testable import SwiftAssistCore
import XCTest

final class MemoryInspectorTests: XCTestCase {
    func testKeepsSourceCompilerAndRuntimeEvidenceSeparated() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-memory-inspector-\(UUID().uuidString)")
        let sourceURL = root.appendingPathComponent("Sources/App/Owner.swift")
        try FileManager.default.createDirectory(
            at: sourceURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try """
        final class Owner {
            var task: Task<Void, Never>?
            func start() { task = Task { self.finish() } }
            func finish() { task = nil }
        }
        """.write(to: sourceURL, atomically: true, encoding: .utf8)
        let workspace = try await WorkspaceLoader().load(projectRoot: root)
        let sourceHash = try XCTUnwrap(workspace.sources.first?.sha256)

        let compilerManifest = CompilerOwnershipEvidenceManifest(
            producer: "adapter/0.1",
            invocations: [
                CompilerOwnershipInvocation(
                    id: "compile-App",
                    moduleName: "App",
                    compilerVersion: "Swift 6.2",
                    toolchainIdentity: hash("toolchain"),
                    targetTriple: "arm64-apple-macosx",
                    optimisationMode: "O",
                    wholeModule: true,
                    argumentsSHA256: hash("arguments"),
                    artifactSHA256: hash("artifact"),
                    producerVersion: "0.1",
                    normalisationVersion: "1",
                    completed: true,
                    factsComplete: true,
                    sources: [
                        CompilerEvidenceSource(
                            path: "Sources/App/Owner.swift",
                            sha256: sourceHash
                        ),
                    ]
                ),
            ],
            coverage: [
                CompilerOwnershipInvocationCoverage(
                    invocationId: "compile-App",
                    functions: [
                        CompilerOwnershipFunctionCoverage(
                            identity: "Owner",
                            factKinds: [.closureContextAllocationSite]
                        ),
                    ]
                ),
            ],
            facts: [
                CompilerOwnershipFact(
                    invocationId: "compile-App",
                    functionIdentity: "Owner",
                    factKind: .closureContextAllocationSite,
                    siteIdentity: hash("site"),
                    file: "Sources/App/Owner.swift",
                    line: 3,
                    column: 20
                ),
            ]
        )
        let compiler = try CompilerOwnershipEvidenceStore(
            manifest: compilerManifest,
            manifestSHA256: hash("compiler-manifest"),
            projectRoot: root,
            sourceFiles: workspace.sourceFiles
        )
        let samples = [100.0, 110.0, 105.0]
        let runtimeManifest = RuntimeMemoryEvidenceManifest(
            producer: "scenario-producer",
            producerVersion: "0.1",
            scenario: RuntimeMemoryScenarioIdentity(
                id: "owner-cycle",
                version: 1,
                fixtureSHA256: hash("fixture"),
                sourceSnapshotSHA256: workspace.sourceSnapshotSHA256,
                buildArtifactSHA256: hash("build"),
                configuration: "Release",
                operatingSystem: "macOS",
                architecture: "arm64",
                deviceClass: "test-device",
                launchState: "cold",
                cacheState: "empty",
                warmupIterations: 1,
                measuredIterations: samples.count
            ),
            metrics: [
                RuntimeMemoryMetric(
                    id: "peak-footprint-bytes",
                    unit: "bytes",
                    samples: samples,
                    summary: RuntimeMemoryMetricSummary(statistic: .median, value: 105)
                ),
            ],
            outcome: RuntimeMemoryOutcome(
                completed: true,
                memoryPressureEvents: 0,
                processTerminated: false
            ),
            rawArtifacts: [
                RuntimeMemoryRawArtifact(kind: "fixture", sha256: hash("raw")),
            ],
            privacy: RuntimeMemoryPrivacyDeclaration(
                redacted: true,
                containsUserData: false,
                containsRawMemoryAddresses: false,
                containsEnvironmentDump: false
            )
        )
        let runtime = try RuntimeMemoryEvidenceStore(
            manifest: runtimeManifest,
            manifestSHA256: hash("runtime-manifest")
        )
        let overlay = compiler.workspaceOverlay.merging(runtime.workspaceOverlay)
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace, overlay: overlay)

        let packet = try MemoryInspector().inspect(
            subject: "Owner",
            ownershipSnapshot: snapshot,
            compilerOwnership: compiler,
            runtimeMemory: runtime,
            policy: nil
        )

        XCTAssertEqual(packet.ownership.retentionPaths.count, 1)
        XCTAssertEqual(packet.compiled.factCounts["closure-context-allocation-site"], 1)
        XCTAssertEqual(packet.runtime.metrics[0].sampleCount, 3)
        XCTAssertEqual(packet.runtime.metrics[0].value, 105)
        XCTAssertFalse(packet.ownership.authority.gateable)
        XCTAssertTrue(packet.performanceClaim.contains("No performance benefit is established"))
    }

    private func hash(_ value: String) -> String {
        SHA256Digest.hexDigest(value)
    }
}
