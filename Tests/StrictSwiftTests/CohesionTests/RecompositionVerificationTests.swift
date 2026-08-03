import Foundation
@testable import SwiftAssistCore
import XCTest

final class RecompositionVerificationTests: XCTestCase {
    func testVerifiedApplicationPublishesWholeCampaignAndIsIdempotent() async throws {
        let fixture = try RecompositionFixture(verificationEnabled: false)
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])

        let engine = RecompositionEngine()
        let plan = try await engine.plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let proof = try await engine.verifyAndApply(
            plan,
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(
            proof.status,
            .passed,
            proof.checks.filter { $0.status == .failed }
                .map { "\($0.name): \($0.detail)" }
                .joined(separator: "\n")
        )
        XCTAssertEqual(
            proof.toolVersions["strictswift"],
            RecompositionEngine.toolVersion
        )
        XCTAssertEqual(proof.appliedOperations.count, 3)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent(
                    "Sources/Example/OwnerActions.swift"
                ).path
            )
        )
        let output = try String(
            contentsOf: fixture.root.appendingPathComponent("Sources/Example/Owner.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(output.contains("func action()"))
        XCTAssertTrue(output.contains("func state()"))

        let replanned = try await engine.plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        XCTAssertTrue(
            replanned.families.first(where: { $0.id == plan.families.first?.id })?
                .operationIDs.isEmpty ?? true
        )
    }

    func testVerificationRejectsUndeclaredWorkspaceChanges() async throws {
        let verification = RecompositionVerificationConfiguration(
            requireBuild: false,
            requireTests: false,
            requireAPIStability: false,
            requireStrictSwift: false,
            commands: [
                .init(
                    name: "workspace-mutator",
                    executable: "/usr/bin/touch",
                    arguments: ["undeclared-verification-output.txt"]
                ),
            ]
        )
        let fixture = try RecompositionFixture(
            recomposition: RecompositionConfiguration(verification: verification)
        )
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])

        let engine = RecompositionEngine()
        let plan = try await engine.plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let proof = try await engine.verifyAndApply(
            plan,
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(proof.status, .failed)
        XCTAssertEqual(
            proof.checks.first(where: { $0.name == "declared-diff" })?.status,
            .failed
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent(
                    "undeclared-verification-output.txt"
                ).path
            )
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent(
                    "Sources/Example/OwnerActions.swift"
                ).path
            )
        )
    }

    func testVerificationRejectsEscapingRelativeExecutable() async throws {
        let verification = RecompositionVerificationConfiguration(
            requireBuild: false,
            requireTests: false,
            requireAPIStability: false,
            requireStrictSwift: false,
            commands: [
                .init(
                    name: "escaping-command",
                    executable: "../outside-workspace"
                ),
            ]
        )
        let fixture = try RecompositionFixture(
            recomposition: RecompositionConfiguration(verification: verification)
        )
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])

        let engine = RecompositionEngine()
        let plan = try await engine.plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let proof = try await engine.verifyAndApply(
            plan,
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(proof.status, .failed)
        XCTAssertTrue(proof.checks.contains {
            $0.status == .failed &&
                $0.detail.contains("custom executable escapes the shadow workspace")
        })
    }

    func testVerificationRejectsEscapingWorkingDirectory() async throws {
        let verification = RecompositionVerificationConfiguration(
            requireBuild: false,
            requireTests: false,
            requireAPIStability: false,
            requireStrictSwift: false,
            commands: [
                .init(
                    name: "escaping-working-directory",
                    executable: "/usr/bin/true",
                    workingDirectory: "../outside-workspace"
                ),
            ]
        )
        let fixture = try RecompositionFixture(
            recomposition: RecompositionConfiguration(verification: verification)
        )
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])

        let engine = RecompositionEngine()
        let plan = try await engine.plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let proof = try await engine.verifyAndApply(
            plan,
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(proof.status, .failed)
        XCTAssertTrue(proof.checks.contains {
            $0.status == .failed &&
                $0.detail.contains("working directory escapes the shadow workspace")
        })
    }

    func testSavedPlanOperationsMustMatchFreshDeterministicPlanning() async throws {
        let fixture = try RecompositionFixture(verificationEnabled: false)
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])
        let engine = RecompositionEngine()
        let plan = try await engine.plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let tamperedOperations = plan.operations.map { operation in
            guard operation.kind == .replace, let content = operation.newContent else {
                return operation
            }
            let tampered = content + "// Undeclared plan edit.\n"
            return RecompositionOperation(
                id: operation.id,
                familyID: operation.familyID,
                kind: operation.kind,
                path: operation.path,
                expectedSHA256: operation.expectedSHA256,
                outputSHA256: SHA256Digest.hexDigest(tampered),
                newContent: tampered
            )
        }
        let tamperedPlan = RecompositionPlan(
            toolVersion: plan.toolVersion,
            projectRootSHA256: plan.projectRootSHA256,
            configurationSHA256: plan.configurationSHA256,
            topologySHA256: plan.topologySHA256,
            sourceSnapshotSHA256: plan.sourceSnapshotSHA256,
            createdAt: plan.createdAt,
            sources: plan.sources,
            families: plan.families,
            operations: tamperedOperations,
            warnings: plan.warnings
        )

        do {
            _ = try await engine.verifyAndApply(
                tamperedPlan,
                projectRoot: fixture.root,
                configuration: fixture.configuration
            )
            XCTFail("Expected a non-canonical saved plan to be rejected.")
        } catch RecompositionError.invalidPlan(let detail) {
            XCTAssertTrue(detail.contains("fresh deterministic planning pass"))
        }
    }

    func testStalePlanIsRejectedBeforeShadowVerification() async throws {
        let fixture = try RecompositionFixture(verificationEnabled: false)
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])
        let engine = RecompositionEngine()
        let plan = try await engine.plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "import Foundation\n\nextension Owner { func changed() {} }\n"
        )

        do {
            _ = try await engine.verifyAndApply(
                plan,
                projectRoot: fixture.root,
                configuration: fixture.configuration
            )
            XCTFail("Expected stale plan rejection")
        } catch let error as RecompositionError {
            guard case .staleSource("Sources/Example/OwnerActions.swift") = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testTransactionRestoresEarlierWritesWhenPublicationFails() throws {
        let fixture = try RecompositionFixture()
        defer { fixture.remove() }
        try fixture.write("Sources/Example/First.swift", "let first = 1\n")
        try fixture.write("Sources/Example/Second.swift", "let second = 2\n")
        let firstURL = fixture.root.appendingPathComponent("Sources/Example/First.swift")
        let secondURL = fixture.root.appendingPathComponent("Sources/Example/Second.swift")
        let firstBefore = try Data(contentsOf: firstURL)
        let secondBefore = try Data(contentsOf: secondURL)
        let operations = [
            RecompositionOperation(
                id: "campaign:replace:first",
                familyID: "campaign",
                kind: .replace,
                path: "Sources/Example/First.swift",
                expectedSHA256: SHA256Digest.hexDigest(firstBefore),
                outputSHA256: SHA256Digest.hexDigest("let first = 3\n"),
                newContent: "let first = 3\n"
            ),
            RecompositionOperation(
                id: "campaign:replace:second",
                familyID: "campaign",
                kind: .replace,
                path: "Sources/Example/Second.swift",
                expectedSHA256: SHA256Digest.hexDigest(secondBefore),
                outputSHA256: "incorrect",
                newContent: "let second = 4\n"
            ),
        ]
        XCTAssertThrowsError(
            try RecompositionTransaction.commit(
                operations: operations,
                projectRoot: fixture.root
            )
        )
        XCTAssertEqual(try Data(contentsOf: firstURL), firstBefore)
        XCTAssertEqual(try Data(contentsOf: secondURL), secondBefore)
    }
}
