import Foundation
@testable import SwiftAssistCore
import XCTest

final class OwnershipChangeProofRecordTests: XCTestCase {
    func testReviewOnlyAndAppliedRecordsBindExistingProofArtifacts() throws {
        let report = makeReport()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let reportBytes = try encoder.encode(report)
        let reviewOnly = try OwnershipChangeProofRecord.make(
            intentID: "ownership-intent",
            contractIDs: ["contract-b", "contract-a"],
            report: report,
            reportBytes: reportBytes,
            decisionReferences: ["decision-1"]
        )

        XCTAssertEqual(reviewOnly.outcome, .reviewPassed)
        XCTAssertEqual(reviewOnly.contractIDs, ["contract-a", "contract-b"])
        XCTAssertEqual(reviewOnly.memoryReviewSHA256, SHA256Digest.hexDigest(reportBytes))
        XCTAssertNil(reviewOnly.transformationProofSHA256)

        let proof = TransformationProofBundle(
            schemaVersion: 1,
            format: "swiftassist-transformation-proof",
            planSHA256: hash("plan"),
            recipe: "example@1",
            intentID: "ownership-intent",
            approved: [:],
            checks: [],
            commands: [],
            appliedOperations: ["op-1"],
            beforeSourceSnapshotSHA256: report.baseSourceSnapshotSHA256,
            afterSourceSnapshotSHA256: report.candidateSourceSnapshotSHA256,
            status: .passed,
            metrics: TransformationMetrics(
                filesCreated: 0,
                filesReplaced: 1,
                filesDeleted: 0,
                generatedLines: 1,
                generatedBytes: 10,
                typesIntroduced: 0,
                protocolsIntroduced: 0,
                intentBytes: 10
            )
        )
        let proofBytes = try encoder.encode(proof)
        let applied = try OwnershipChangeProofRecord.make(
            intentID: "ownership-intent",
            contractIDs: ["contract-a"],
            report: report,
            reportBytes: reportBytes,
            transformationProofBytes: proofBytes
        )

        XCTAssertEqual(applied.outcome, .applied)
        XCTAssertEqual(applied.transformationPlanSHA256, proof.planSHA256)
        XCTAssertEqual(applied.transformationProofSHA256, SHA256Digest.hexDigest(proofBytes))
    }

    private func makeReport() -> MemoryReviewReport {
        let policy = hash("policy")
        return MemoryReviewReport(
            base: "baseline",
            baseSourceSnapshotSHA256: hash("before"),
            candidateSourceSnapshotSHA256: hash("after"),
            memoryPolicySHA256: policy,
            baselinePolicy: MemoryPolicyIdentity(
                present: true,
                path: ".swiftassist/memory.yml",
                schemaVersion: 2,
                sourceSHA256: policy,
                normalizedSHA256: hash("normalized-before")
            ),
            candidatePolicy: MemoryPolicyIdentity(
                present: true,
                path: ".swiftassist/memory.yml",
                schemaVersion: 2,
                sourceSHA256: policy,
                normalizedSHA256: hash("normalized-after")
            ),
            evaluationDate: "2026-08-09",
            changedPaths: ["Sources/App/File.swift"],
            changedSymbols: ["App.File"],
            ownershipDeltas: [],
            ownershipContractDeltas: [],
            ownershipZoneDeltas: [],
            contractEvaluationDeltas: [],
            ownershipSignatureDeltas: [],
            compilerComparison: nil,
            runtimeComparison: nil,
            dimensions: MemoryReviewDimensions(
                ownershipEdgesAdded: 0,
                ownershipEdgesRemoved: 0,
                staticCycleCandidateDelta: 0,
                compilerFactDeltas: [],
                runtimeMetricDeltas: [],
                unsafeCompilerSiteDelta: nil,
                ownershipContractsAdded: 0,
                ownershipContractsRemoved: 0,
                ownershipContractsModified: 0,
                ownershipZonesChanged: 0,
                ownershipSignatureChanges: 0,
                contractEvaluationChanges: 0
            ),
            findings: [],
            limitations: ["Scenario-specific evidence only."]
        )
    }

    private func hash(_ value: String) -> String {
        SHA256Digest.hexDigest(value)
    }
}
