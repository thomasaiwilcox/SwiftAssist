import Foundation
import XCTest
@testable import SwiftAssistCore

final class ImplementedRecipeScenarioTests: XCTestCase {
    func testAllCurrentRecipeScenarioVariantsMatchCanonicalArtifacts() async throws {
        let catalogURL = repositoryRoot.appendingPathComponent("Acceptance/Scenarios/catalog.yml")
        let catalogManifest = try ScenarioCatalogManifest.load(from: catalogURL)
        let manifests = try catalogManifest.loadAndValidateScenarios(
            catalogURL: catalogURL,
            against: .builtIn
        )
        let recipeManifests = manifests.filter { $0.kind == .recipe }
        XCTAssertEqual(recipeManifests.count, 20)

        let selectedReference = ProcessInfo.processInfo.environment["SWIFTASSIST_SCENARIO_FILTER"]
        for manifest in recipeManifests where selectedReference == nil || selectedReference == manifest.proposalReference {
            let scenarioDirectory = try scenarioDirectory(for: manifest, catalogManifest: catalogManifest)
            let descriptor = try XCTUnwrap(
                EngineeringScenarioCatalog.builtIn.descriptor(for: manifest.proposalReference)
            )
            for variant in manifest.variants {
                let variantDescriptor = try XCTUnwrap(
                    descriptor.variants.first(where: { $0.id == variant.id }),
                    "Missing catalog variant \(manifest.proposalReference)/\(variant.id)"
                )
                try await run(
                    manifest: manifest,
                    variant: variant,
                    expected: variantDescriptor.expectedOutcome,
                    scenarioDirectory: scenarioDirectory
                )
            }
        }
    }

    private func run(
        manifest: ScenarioManifest,
        variant: ScenarioManifestVariant,
        expected: ScenarioExpectedOutcome,
        scenarioDirectory: URL
    ) async throws {
        let label = "\(manifest.proposalReference)/\(variant.id)"
        let fixture = try XCTUnwrap(manifest.fixture, "\(label) requires a fixture")
        let intent = try XCTUnwrap(variant.intent, "\(label) requires an intent")
        let expectation = try XCTUnwrap(variant.expected, "\(label) requires an expected artifact")
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-scenario-\(manifest.id)-\(variant.id)-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }
        try FileManager.default.copyItem(
            at: scenarioDirectory.appendingPathComponent(fixture),
            to: temporaryRoot
        )
        if let overlay = variant.overlay {
            try overlayDirectory(
                scenarioDirectory.appendingPathComponent(overlay),
                onto: temporaryRoot
            )
        }
        let intentURL = scenarioDirectory.appendingPathComponent(intent)
        let expectedURL = scenarioDirectory.appendingPathComponent(expectation)
        let firstPlanURL = temporaryRoot.appendingPathComponent(".swiftassist/scenario-runs/first/plan.json")
        let secondPlanURL = temporaryRoot.appendingPathComponent(".swiftassist/scenario-runs/second/plan.json")
        let engine = TransformationEngine()

        if expected.kind == .planError {
            try await assertPlanError(
                engine: engine,
                intentURL: intentURL,
                projectRoot: temporaryRoot,
                planURL: firstPlanURL,
                expected: expected.value,
                artifactURL: expectedURL,
                label: label
            )
            return
        }

        let first = try await assertDeterministicPlanning(
            engine: engine,
            intentURL: intentURL,
            projectRoot: temporaryRoot,
            firstPlanURL: firstPlanURL,
            secondPlanURL: secondPlanURL,
            label: label
        )

        switch expected.kind {
        case .planStatus:
            XCTAssertEqual(first.assessment.rawValue, expected.value, label)
            if [.blocked, .protected, .decisionsRequired].contains(first.assessment) {
                XCTAssertTrue(first.operations.isEmpty, "\(label) refusal carried operations")
            }
            try assertOrRecord(
                ScenarioCanonicalPlanArtifact(plan: first).canonicalData,
                at: expectedURL,
                label: label
            )
        case .proofStatus:
            let before = try sourceTreeHashes(temporaryRoot)
            let proof = try await engine.verifyAndApply(
                planURL: firstPlanURL,
                projectRoot: temporaryRoot,
                approvals: Set(variant.approvals.keys),
                approvalProvenance: variant.approvals
            )
            XCTAssertEqual(proof.status.rawValue, expected.value, label)
            if proof.status == .failed {
                XCTAssertEqual(try sourceTreeHashes(temporaryRoot), before, "\(label) published after failure")
            } else {
                XCTAssertFalse(
                    FileManager.default.fileExists(
                        atPath: temporaryRoot.appendingPathComponent(".swiftassist/transactions/active").path
                    ),
                    "\(label) left an active publication journal"
                )
            }
            try assertOrRecord(
                ScenarioCanonicalProofArtifact(proof: proof).canonicalData,
                at: expectedURL,
                label: label
            )
        case .planError, .applyError, .recoveryStatus:
            XCTFail("\(label) uses unsupported recipe-fixture outcome \(expected.kind.rawValue)")
        }
    }

    private func assertDeterministicPlanning(
        engine: TransformationEngine,
        intentURL: URL,
        projectRoot: URL,
        firstPlanURL: URL,
        secondPlanURL: URL,
        label: String
    ) async throws -> TransformationPlan {
        let (first, _) = try await engine.plan(
            intentURL: intentURL,
            projectRoot: projectRoot,
            outputPlanURL: firstPlanURL
        )
        let (second, _) = try await engine.plan(
            intentURL: intentURL,
            projectRoot: projectRoot,
            outputPlanURL: secondPlanURL
        )
        XCTAssertEqual(
            try Data(contentsOf: firstPlanURL),
            try Data(contentsOf: secondPlanURL),
            "\(label) planning is not byte-deterministic"
        )
        XCTAssertEqual(
            try engine.canonicalPlanSHA256(first),
            try engine.canonicalPlanSHA256(second),
            "\(label) plan identities differ"
        )
        return first
    }

    private func assertPlanError(
        engine: TransformationEngine,
        intentURL: URL,
        projectRoot: URL,
        planURL: URL,
        expected: String,
        artifactURL: URL,
        label: String
    ) async throws {
        do {
            _ = try await engine.plan(
                intentURL: intentURL,
                projectRoot: projectRoot,
                outputPlanURL: planURL
            )
            XCTFail("\(label) expected plan error \(expected)")
        } catch let error as TransformationError {
            let artifact = ScenarioCanonicalErrorArtifact(phase: .plan, error: error)
            XCTAssertEqual(artifact.code, expected, label)
            try assertOrRecord(artifact.canonicalData, at: artifactURL, label: label)
        }
    }

    private func assertOrRecord(_ data: Data, at url: URL, label: String) throws {
        if ProcessInfo.processInfo.environment["SWIFTASSIST_UPDATE_SCENARIO_ARTIFACTS"] == "1" {
            // strictswift:ignore test-isolation -- Opt-in recorder intentionally updates checked-in canonical artifacts.
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("\(label) is missing \(url.path)")
            return
        }
        XCTAssertEqual(try Data(contentsOf: url), data, "\(label) canonical artifact changed")
    }

    private func scenarioDirectory(
        for manifest: ScenarioManifest,
        catalogManifest: ScenarioCatalogManifest
    ) throws -> URL {
        let relative = try XCTUnwrap(
            catalogManifest.scenarios.first(where: { relative in
                relative.hasSuffix("/scenario.yml") &&
                    relative.contains(String(manifest.proposalReference.suffix(2)) + "-")
            })
        )
        return repositoryRoot.appendingPathComponent("Acceptance/Scenarios")
            .appendingPathComponent(relative)
            .deletingLastPathComponent()
    }

    private func overlayDirectory(_ overlay: URL, onto destination: URL) throws {
        guard FileManager.default.fileExists(atPath: overlay.path) else {
            throw ScenarioCatalogError.invalidManifest("overlay '\(overlay.path)' is missing")
        }
        guard let enumerator = FileManager.default.enumerator(
            at: overlay,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: []
        ) else { return }
        for case let source as URL in enumerator {
            let relative = String(source.path.dropFirst(overlay.path.count + 1))
            let target = destination.appendingPathComponent(relative)
            let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values.isDirectory == true {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            } else if values.isRegularFile == true {
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.removeItem(at: target)
                }
                try FileManager.default.copyItem(at: source, to: target)
            }
        }
    }

    private func sourceTreeHashes(_ root: URL) throws -> [String: String] {
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        guard let enumerator = FileManager.default.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: []
        ) else { return [:] }
        var hashes: [String: String] = [:]
        for case let url as URL in enumerator {
            let canonicalURL = url.standardizedFileURL.resolvingSymlinksInPath()
            let relative = String(canonicalURL.path.dropFirst(canonicalRoot.path.count + 1))
            if relative == ".build" || relative.hasPrefix(".build/") ||
                relative == ".swiftassist" || relative.hasPrefix(".swiftassist/") {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                hashes[relative] = SHA256Digest.hexDigest(try Data(contentsOf: canonicalURL))
            }
        }
        return hashes
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
