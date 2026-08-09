import Foundation
@testable import SwiftAssistCore
import XCTest

final class RuntimeMemoryEvidenceTests: XCTestCase {
    func testStrictRuntimeManifestLoadsAndBindsExpectedSnapshot() throws {
        let manifest = makeManifest(samples: [181, 184, 183, 185, 182, 184, 186])
        let url = try write(manifest)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = try RuntimeMemoryEvidenceStore.load(
            from: url,
            expectedSourceSnapshotSHA256: manifest.scenario.sourceSnapshotSHA256
        )

        XCTAssertEqual(store.metric(id: "peak-footprint-bytes")?.summary.value, 184)
        XCTAssertEqual(store.workspaceOverlay.capabilityStatuses[0].capability, .runtimeMemory)
        XCTAssertFalse(store.workspaceOverlay.capabilityStatuses[0].authoritative)
        XCTAssertTrue(store.workspaceOverlay.capabilityStatuses[0].detail.contains("not universal"))
    }

    func testRejectsIncorrectSummaryPrivacyAndStaleSnapshot() throws {
        let valid = makeManifest(samples: [10, 20, 30])
        let invalidSummary = RuntimeMemoryEvidenceManifest(
            producer: valid.producer,
            producerVersion: valid.producerVersion,
            scenario: valid.scenario,
            metrics: [
                RuntimeMemoryMetric(
                    id: "peak-footprint-bytes",
                    unit: "bytes",
                    samples: [10, 20, 30],
                    summary: RuntimeMemoryMetricSummary(statistic: .median, value: 99)
                ),
            ],
            outcome: valid.outcome,
            rawArtifacts: valid.rawArtifacts,
            privacy: valid.privacy
        )
        XCTAssertEqual(
            validationError(invalidSummary),
            .invalidManifest(
                "metric 'peak-footprint-bytes' summary does not match raw samples"
            )
        )

        let unsafePrivacy = RuntimeMemoryEvidenceManifest(
            producer: valid.producer,
            producerVersion: valid.producerVersion,
            scenario: valid.scenario,
            metrics: valid.metrics,
            outcome: valid.outcome,
            rawArtifacts: valid.rawArtifacts,
            privacy: RuntimeMemoryPrivacyDeclaration(
                redacted: false,
                containsUserData: true,
                containsRawMemoryAddresses: true,
                containsEnvironmentDump: true
            )
        )
        XCTAssertEqual(
            validationError(unsafePrivacy),
            .invalidManifest(
                "durable runtime evidence must be redacted and contain no user data, "
                    + "raw addresses, or environment dump"
            )
        )

        let url = try write(valid)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertThrowsError(
            try RuntimeMemoryEvidenceStore.load(
                from: url,
                expectedSourceSnapshotSHA256: hash("different")
            )
        ) { error in
            guard case RuntimeMemoryEvidenceError.sourceSnapshotMismatch = error else {
                return XCTFail("Expected sourceSnapshotMismatch, got \(error)")
            }
        }
    }

    func testRejectsUnknownNestedKeys() throws {
        let manifest = makeManifest(samples: [1, 2, 3])
        let data = try JSONEncoder().encode(manifest)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var scenario = try XCTUnwrap(root["scenario"] as? [String: Any])
        scenario["serialNumber"] = "private"
        root["scenario"] = scenario
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-runtime-unknown-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("runtime.json")
        try JSONSerialization.data(withJSONObject: root).write(to: url)

        XCTAssertThrowsError(try RuntimeMemoryEvidenceStore.load(from: url)) { error in
            XCTAssertTrue(error.localizedDescription.contains("scenario.serialNumber"))
        }
    }

    func testRejectsInvalidScenarioRootOutcomeAndArtifactTrustBoundaries() {
        let valid = makeManifest(samples: [1, 2, 3])
        let scenario = valid.scenario
        let invalidScenario = RuntimeMemoryScenarioIdentity(
            id: scenario.id,
            version: 0,
            fixtureSHA256: scenario.fixtureSHA256,
            sourceSnapshotSHA256: scenario.sourceSnapshotSHA256,
            buildArtifactSHA256: scenario.buildArtifactSHA256,
            configuration: scenario.configuration,
            operatingSystem: scenario.operatingSystem,
            architecture: scenario.architecture,
            deviceClass: scenario.deviceClass,
            launchState: scenario.launchState,
            cacheState: scenario.cacheState,
            warmupIterations: scenario.warmupIterations,
            measuredIterations: scenario.measuredIterations
        )
        let invalidRoot = RuntimeRetainedRootObservation(
            id: "retained-root",
            typeNameSHA256: "unhashed-type",
            rootKind: "global",
            retainedBytes: -1
        )
        let invalidOutcome = RuntimeMemoryOutcome(
            completed: true,
            memoryPressureEvents: -1,
            processTerminated: false
        )
        let invalidManifests = [
            replacing(valid, scenario: invalidScenario),
            replacing(valid, retainedRoots: [invalidRoot]),
            replacing(valid, outcome: invalidOutcome),
            replacing(valid, rawArtifacts: []),
        ]

        XCTAssertEqual(invalidManifests.map(validationError), [
            .invalidManifest("scenario version and iteration counts are invalid"),
            .invalidManifest(
                "retained-root records require hashed types and non-negative bytes"
            ),
            .invalidManifest("memoryPressureEvents must not be negative"),
            .invalidManifest("at least one bounded raw artifact identity is required"),
        ])
    }

    func testComparisonIsMatchedAndRefusesEnvironmentDrift() {
        let baseline = makeManifest(samples: [100, 100, 100])
        let candidate = makeManifest(samples: [90, 90, 90], source: "candidate")

        let comparison = RuntimeMemoryEvidenceComparator.compare(
            baseline: baseline,
            candidate: candidate
        )

        XCTAssertEqual(comparison.outcome, .comparable)
        XCTAssertEqual(comparison.metricDeltas[0].absoluteDelta, -10)
        XCTAssertEqual(comparison.metricDeltas[0].relativeDelta, -0.1)

        let changedScenario = RuntimeMemoryScenarioIdentity(
            id: candidate.scenario.id,
            version: candidate.scenario.version,
            fixtureSHA256: candidate.scenario.fixtureSHA256,
            sourceSnapshotSHA256: candidate.scenario.sourceSnapshotSHA256,
            buildArtifactSHA256: candidate.scenario.buildArtifactSHA256,
            configuration: candidate.scenario.configuration,
            operatingSystem: candidate.scenario.operatingSystem,
            architecture: "x86_64",
            deviceClass: candidate.scenario.deviceClass,
            launchState: candidate.scenario.launchState,
            cacheState: candidate.scenario.cacheState,
            warmupIterations: candidate.scenario.warmupIterations,
            measuredIterations: candidate.scenario.measuredIterations
        )
        let mismatched = RuntimeMemoryEvidenceManifest(
            producer: candidate.producer,
            producerVersion: candidate.producerVersion,
            scenario: changedScenario,
            metrics: candidate.metrics,
            outcome: candidate.outcome,
            rawArtifacts: candidate.rawArtifacts,
            privacy: candidate.privacy
        )
        let refused = RuntimeMemoryEvidenceComparator.compare(
            baseline: baseline,
            candidate: mismatched
        )
        XCTAssertEqual(refused.outcome, .unassessable)
        XCTAssertEqual(refused.reason, "runtime-memory-scenario-or-environment-mismatch")
    }

    func testSummaryStatisticsAreDeterministic() {
        XCTAssertEqual(RuntimeMemoryEvidenceStore.summary([4, 1, 3, 2], statistic: .median), 2.5)
        XCTAssertEqual(RuntimeMemoryEvidenceStore.summary([1, 2, 3, 4], statistic: .p90), 4)
        XCTAssertEqual(RuntimeMemoryEvidenceStore.summary([1, 2, 3], statistic: .mean), 2)
    }

    private func makeManifest(
        samples: [Double],
        source: String = "baseline"
    ) -> RuntimeMemoryEvidenceManifest {
        RuntimeMemoryEvidenceManifest(
            producer: "northstar-memory-scenarios",
            producerVersion: "0.1",
            scenario: RuntimeMemoryScenarioIdentity(
                id: "northstar-availability-20000",
                version: 1,
                fixtureSHA256: hash("fixture"),
                sourceSnapshotSHA256: hash(source),
                buildArtifactSHA256: hash("build-\(source)"),
                configuration: "Release",
                operatingSystem: "macOS 27.0",
                architecture: "arm64",
                deviceClass: "recorded-device-class",
                launchState: "cold",
                cacheState: "empty",
                warmupIterations: 2,
                measuredIterations: samples.count
            ),
            metrics: [
                RuntimeMemoryMetric(
                    id: "peak-footprint-bytes",
                    unit: "bytes",
                    samples: samples,
                    summary: RuntimeMemoryMetricSummary(
                        statistic: .median,
                        value: RuntimeMemoryEvidenceStore.summary(samples, statistic: .median)
                    )
                ),
            ],
            outcome: RuntimeMemoryOutcome(
                completed: true,
                memoryPressureEvents: 0,
                processTerminated: false
            ),
            rawArtifacts: [
                RuntimeMemoryRawArtifact(kind: "profiler-export", sha256: hash("raw")),
            ],
            privacy: RuntimeMemoryPrivacyDeclaration(
                redacted: true,
                containsUserData: false,
                containsRawMemoryAddresses: false,
                containsEnvironmentDump: false
            )
        )
    }

    private func write(_ value: RuntimeMemoryEvidenceManifest) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-runtime-memory-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("runtime.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url)
        return url
    }

    private func replacing(
        _ manifest: RuntimeMemoryEvidenceManifest,
        scenario: RuntimeMemoryScenarioIdentity? = nil,
        retainedRoots: [RuntimeRetainedRootObservation]? = nil,
        outcome: RuntimeMemoryOutcome? = nil,
        rawArtifacts: [RuntimeMemoryRawArtifact]? = nil
    ) -> RuntimeMemoryEvidenceManifest {
        RuntimeMemoryEvidenceManifest(
            producer: manifest.producer,
            producerVersion: manifest.producerVersion,
            scenario: scenario ?? manifest.scenario,
            metrics: manifest.metrics,
            retainedRoots: retainedRoots ?? manifest.retainedRoots,
            outcome: outcome ?? manifest.outcome,
            rawArtifacts: rawArtifacts ?? manifest.rawArtifacts,
            privacy: manifest.privacy
        )
    }

    private func validationError(
        _ manifest: RuntimeMemoryEvidenceManifest
    ) -> RuntimeMemoryEvidenceError? {
        do {
            try RuntimeMemoryEvidenceStore.validate(manifest)
            return nil
        } catch let error as RuntimeMemoryEvidenceError {
            return error
        } catch {
            return .invalidManifest("unexpected error: \(error)")
        }
    }

    private func hash(_ value: String) -> String {
        SHA256Digest.hexDigest(value)
    }
}
