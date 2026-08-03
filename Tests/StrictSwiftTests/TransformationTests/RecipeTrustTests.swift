import Foundation
import XCTest
@testable import SwiftAssistCore

final class RecipeTrustTests: XCTestCase {
    func testOpportunityDecisionBindsPoliciesExpiryRoleAndExactMeaning() throws {
        let keys = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: keys) }
        let reviewerKey = try generateKey(at: keys.appendingPathComponent("opportunity-reviewer"))
        let recipePolicy = RecipeTrustPolicy(
            repositoryIdentity: "fixture-repository",
            identities: [
                .init(id: "reviewer", sshPublicKey: reviewerKey.publicKey, roles: [.reviewer]),
                .init(id: "maintainer", sshPublicKey: reviewerKey.publicKey, roles: [.maintainer]),
            ]
        )
        let opportunityPolicy = OpportunityAuthorityPolicy(
            observer: .init(identities: ["observer"], permissions: [.recordObservation]),
            reviewer: .init(
                identities: ["reviewer"],
                permissions: [.classifyOpportunity, .approveCandidateDesign]
            ),
            maintainer: .init(
                identities: ["maintainer"],
                permissions: [.admitRecipe, .scaffoldTrustedRecipe, .deprecateRecipe]
            ),
            requirements: .init(maximumDecisionLifetimeSeconds: 3_600)
        )
        let now = Date(timeIntervalSince1970: 1_786_000_000)
        let payload = OpportunityEventPayload(
            id: "NORTHSTAR-DECISION-1",
            kind: .opportunityClassified,
            topic: "selection-command",
            actor: "reviewer",
            role: .reviewer,
            occurredAt: now,
            validUntil: now.addingTimeInterval(3_600),
            opportunityPolicySHA256: opportunityPolicy.sha256,
            recipeTrustPolicySHA256: recipePolicy.sha256,
            classification: .newRecipe,
            rationale: "The bounded mechanics and independent verifier support a repository recipe."
        )
        let signature = try RecipeTrustSigner.sign(
            payload,
            namespace: "swiftassist-opportunity-decision",
            identity: "reviewer",
            keyURL: reviewerKey.privateKey
        )
        let event = OpportunityLedgerEvent(payload: payload, signatures: [signature])
        try OpportunityEventDocument.validateAuthority(
            event,
            opportunityPolicy: opportunityPolicy,
            recipePolicy: recipePolicy,
            now: now
        )
        XCTAssertThrowsError(try OpportunityEventDocument.validateAuthority(
            event,
            opportunityPolicy: opportunityPolicy,
            recipePolicy: recipePolicy,
            now: now.addingTimeInterval(-1)
        ))
        XCTAssertThrowsError(try OpportunityEventDocument.validateAuthority(
            event,
            opportunityPolicy: opportunityPolicy,
            recipePolicy: recipePolicy,
            now: now.addingTimeInterval(3_601)
        ))

        let changedMeaning = OpportunityEventPayload(
            id: payload.id,
            kind: payload.kind,
            topic: payload.topic,
            actor: payload.actor,
            role: payload.role,
            occurredAt: payload.occurredAt,
            validUntil: payload.validUntil,
            opportunityPolicySHA256: payload.opportunityPolicySHA256,
            recipeTrustPolicySHA256: payload.recipeTrustPolicySHA256,
            classification: .bespoke,
            rationale: payload.rationale
        )
        XCTAssertThrowsError(try OpportunityEventDocument.validateAuthority(
            OpportunityLedgerEvent(payload: changedMeaning, signatures: [signature]),
            opportunityPolicy: opportunityPolicy,
            recipePolicy: recipePolicy,
            now: now
        ))
    }

    func testSSHSignedRoleThresholdBindsExactCandidatePayload() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let reviewerKey = try generateKey(at: root.appendingPathComponent("reviewer"))
        let maintainerKey = try generateKey(at: root.appendingPathComponent("maintainer"))
        let policy = RecipeTrustPolicy(
            repositoryIdentity: "fixture-repository",
            identities: [
                .init(id: "reviewer", sshPublicKey: reviewerKey.publicKey, roles: [.reviewer]),
                .init(id: "maintainer", sshPublicKey: maintainerKey.publicKey, roles: [.maintainer]),
            ]
        )
        try policy.validate()
        let approvedAt = Date(timeIntervalSince1970: 1_786_000_000)
        let validUntil = approvedAt.addingTimeInterval(3_600)
        let payload = RecipeCandidateApprovalPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            candidateAssessmentSHA256: String(repeating: "a", count: 64),
            approvedAt: approvedAt,
            validUntil: validUntil
        )
        let signature = try RecipeTrustSigner.sign(
            payload,
            namespace: "swiftassist-candidate-approval",
            identity: "reviewer",
            keyURL: reviewerKey.privateKey
        )
        try RecipeCandidateApproval(payload: payload, signatures: [signature]).validate(
            policy: policy,
            now: approvedAt
        )

        let altered = RecipeCandidateApprovalPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            candidateAssessmentSHA256: String(repeating: "b", count: 64),
            approvedAt: approvedAt,
            validUntil: validUntil
        )
        XCTAssertThrowsError(
            try RecipeCandidateApproval(payload: altered, signatures: [signature]).validate(policy: policy)
        )
        let wrongRole = try RecipeTrustSigner.sign(
            payload,
            namespace: "swiftassist-candidate-approval",
            identity: "maintainer",
            keyURL: maintainerKey.privateKey
        )
        XCTAssertThrowsError(
            try RecipeCandidateApproval(payload: payload, signatures: [wrongRole]).validate(policy: policy)
        )
    }

    func testCandidateApprovalRejectsFutureAndOverlongAuthorityWindows() throws {
        let policy = RecipeTrustPolicy(
            repositoryIdentity: "fixture-repository",
            identities: [
                .init(id: "reviewer", sshPublicKey: "ssh-ed25519 fixture", roles: [.reviewer]),
                .init(id: "maintainer", sshPublicKey: "ssh-ed25519 fixture", roles: [.maintainer]),
            ],
            requirements: .init(maximumCandidateApprovalLifetimeSeconds: 3_600)
        )
        let now = Date(timeIntervalSince1970: 1_786_000_000)
        let future = RecipeCandidateApprovalPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            candidateAssessmentSHA256: String(repeating: "a", count: 64),
            approvedAt: now.addingTimeInterval(60),
            validUntil: now.addingTimeInterval(3_600)
        )
        XCTAssertThrowsError(
            try RecipeCandidateApproval(payload: future, signatures: []).validate(
                policy: policy,
                now: now
            )
        )

        let overlong = RecipeCandidateApprovalPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            candidateAssessmentSHA256: String(repeating: "a", count: 64),
            approvedAt: now,
            validUntil: now.addingTimeInterval(3_601)
        )
        XCTAssertThrowsError(
            try RecipeCandidateApproval(payload: overlong, signatures: []).validate(
                policy: policy,
                now: now
            )
        )
    }

    func testTrustedJSONRejectsUnknownAndDuplicateKeys() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let unknown = root.appendingPathComponent("unknown.json")
        try write(
            """
            {"schema":1,"format":"swiftassist-recipe-trust-policy","repositoryIdentity":"fixture","identities":[],"requirements":{"candidateReviewerSignatures":1,"admissionMaintainerSignatures":1,"registryMaintainerSignatures":1},"unexpected":true}
            """,
            to: unknown
        )
        XCTAssertThrowsError(try TrustedJSON.load(from: unknown) as (RecipeTrustPolicy, Data))
        let duplicate = root.appendingPathComponent("duplicate.json")
        try write(
            """
            {"schema":1,"schema":1,"format":"swiftassist-recipe-trust-policy","repositoryIdentity":"fixture","identities":[],"requirements":{"candidateReviewerSignatures":1,"admissionMaintainerSignatures":1,"registryMaintainerSignatures":1}}
            """,
            to: duplicate
        )
        XCTAssertThrowsError(try TrustedJSON.load(from: duplicate) as (RecipeTrustPolicy, Data))
    }

    func testDeclarativeRecipePlansAppliesVerifiesAndRefusesCollision() async throws {
        let root = try swiftPackage()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(
            try DeclarativeRecipe(manifest: fixtureManifest(requiresTests: false))
        )
        let manifest = fixtureManifest()
        let recipe = try DeclarativeRecipe(manifest: manifest)
        let registry = try TransformationRegistry.builtIn.adding([recipe])
        let intent = root.appendingPathComponent("intent.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: create-greeting
            recipe: fixture-declarative@1
            type: Greeting
            title: Hello
            """ + "\n",
            to: intent
        )
        let engine = TransformationEngine(registry: registry)
        let planURL = root.appendingPathComponent(".swiftassist/run/plan.json")
        let (plan, _) = try await engine.plan(
            intentURL: intent,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.operations.map(\.path), ["Sources/App/Greeting.swift"])
        XCTAssertTrue(plan.gapPackets.isEmpty)
        let proof = try await engine.verifyAndApply(
            planURL: planURL,
            projectRoot: root,
            approvals: [],
            approvalProvenance: [:]
        )
        XCTAssertEqual(proof.status, .passed, "\(proof.checks)")
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("Sources/App/Greeting.swift"), encoding: .utf8),
            "public struct Greeting { public let title = \"Hello\" }\n"
        )
        let secondURL = root.appendingPathComponent(".swiftassist/second/plan.json")
        let (second, _) = try await engine.plan(
            intentURL: intent,
            projectRoot: root,
            outputPlanURL: secondURL
        )
        XCTAssertTrue(second.operations.isEmpty)

        try write(
            "public struct Different {}\n",
            to: root.appendingPathComponent("Sources/App/Greeting.swift")
        )
        let collisionURL = root.appendingPathComponent(".swiftassist/collision/plan.json")
        let (collision, _) = try await engine.plan(
            intentURL: intent,
            projectRoot: root,
            outputPlanURL: collisionURL
        )
        XCTAssertEqual(collision.assessment, .blocked)
        XCTAssertTrue(collision.operations.isEmpty)
        XCTAssertEqual(collision.gapPackets.map(\.category), [.unsupportedSourceShape])
    }

    func testSignedRegistryLoadsOnlyExactActiveArtifacts() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let reviewerKey = try generateKey(at: root.appendingPathComponent("reviewer"))
        let maintainerKey = try generateKey(at: root.appendingPathComponent("maintainer"))
        let policy = RecipeTrustPolicy(
            repositoryIdentity: "fixture-repository",
            identities: [
                .init(id: "reviewer", sshPublicKey: reviewerKey.publicKey, roles: [.reviewer]),
                .init(id: "maintainer", sshPublicKey: maintainerKey.publicKey, roles: [.maintainer]),
            ]
        )
        try writeJSON(policy, to: root.appendingPathComponent(".swiftassist/recipe-trust-policy.json"))
        let package = root.appendingPathComponent(".swiftassist/recipes/packages/fixture-declarative@1")
        let manifest = fixtureManifest()
        let manifestURL = package.appendingPathComponent("recipe.json")
        try writeJSON(manifest, to: manifestURL)
        try write("bound scenario bundle\n", to: package.appendingPathComponent("Scenarios/evidence.txt"))

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let publishedAt = now.addingTimeInterval(-5_000)
        let admittedAt = now.addingTimeInterval(-5_400)
        let approvalPayload = RecipeCandidateApprovalPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            candidateAssessmentSHA256: manifest.candidateAssessmentSHA256,
            approvedAt: now.addingTimeInterval(-7_200),
            validUntil: now.addingTimeInterval(-3_600)
        )
        let approvalSignature = try RecipeTrustSigner.sign(
            approvalPayload,
            namespace: "swiftassist-candidate-approval",
            identity: "reviewer",
            keyURL: reviewerKey.privateKey
        )
        let approval = RecipeCandidateApproval(payload: approvalPayload, signatures: [approvalSignature])
        let approvalURL = root.appendingPathComponent(".swiftassist/opportunities/approvals/fixture.json")
        try writeJSON(approval, to: approvalURL)
        let approvalData = try Data(contentsOf: approvalURL)
        let manifestData = try Data(contentsOf: manifestURL)
        let scenarioSHA = try DeclarativeRecipeScenarioBundle.sha256(at: package.appendingPathComponent("Scenarios"))
        let admissionPayload = RecipeAdmissionPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            recipe: manifest.descriptor.versionedID,
            manifestSHA256: SHA256Digest.hexDigest(manifestData),
            scenarioBundleSHA256: scenarioSHA,
            candidateApprovalSHA256: SHA256Digest.hexDigest(approvalData),
            admittedAt: admittedAt
        )
        let admissionSignature = try RecipeTrustSigner.sign(
            admissionPayload,
            namespace: "swiftassist-recipe-admission",
            identity: "maintainer",
            keyURL: maintainerKey.privateKey
        )
        let admission = RecipeAdmissionRecord(payload: admissionPayload, signatures: [admissionSignature])
        let admissionURL = root.appendingPathComponent(".swiftassist/recipes/admissions/fixture-declarative@1.json")
        try writeJSON(admission, to: admissionURL)
        let admissionData = try Data(contentsOf: admissionURL)
        let entry = TrustedRecipeRegistryEntry(
            recipe: manifest.descriptor.versionedID,
            packagePath: ".swiftassist/recipes/packages/fixture-declarative@1",
            manifestSHA256: admissionPayload.manifestSHA256,
            scenarioBundleSHA256: scenarioSHA,
            admissionPath: ".swiftassist/recipes/admissions/fixture-declarative@1.json",
            admissionSHA256: SHA256Digest.hexDigest(admissionData),
            candidateApprovalPath: ".swiftassist/opportunities/approvals/fixture.json",
            candidateApprovalSHA256: admissionPayload.candidateApprovalSHA256,
            publishedAt: publishedAt
        )
        let registryPayload = TrustedRecipeRegistryPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            version: 1,
            previousRegistrySHA256: nil,
            publishedAt: publishedAt,
            entries: [entry]
        )
        let registrySignature = try RecipeTrustSigner.sign(
            registryPayload,
            namespace: "swiftassist-recipe-registry",
            identity: "maintainer",
            keyURL: maintainerKey.privateKey
        )
        try writeJSON(
            TrustedRecipeRegistryDocument(payload: registryPayload, signatures: [registrySignature]),
            to: root.appendingPathComponent(TrustedRecipeRegistryLoader.registryPath)
        )
        let loaded = try TransformationRegistry.discover(in: root)
        XCTAssertNotNil(loaded.descriptor(for: manifest.descriptor.versionedID))

        try write("tampered\n", to: manifestURL)
        XCTAssertThrowsError(try TransformationRegistry.discover(in: root))
    }

    func testDeclarativeAcceptanceRequiresSuccessRefusalAndIdempotence() async throws {
        let packageRoot = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: packageRoot) }
        let manifest = fixtureManifest()
        try writeJSON(manifest, to: packageRoot.appendingPathComponent("recipe.json"))
        let scenarios = packageRoot.appendingPathComponent("Scenarios")
        try FileManager.default.createDirectory(at: scenarios, withIntermediateDirectories: true)
        let success = try swiftPackage()
        defer { try? FileManager.default.removeItem(at: success) }
        try FileManager.default.copyItem(at: success, to: scenarios.appendingPathComponent("Success"))
        let refusal = try swiftPackage()
        defer { try? FileManager.default.removeItem(at: refusal) }
        try write(
            "public struct Existing {}\n",
            to: refusal.appendingPathComponent("Sources/App/Greeting.swift")
        )
        try FileManager.default.copyItem(at: refusal, to: scenarios.appendingPathComponent("Refusal"))
        let intent = """
        schema: 1
        format: swiftassist-transformation-intent
        id: scenario-greeting
        recipe: fixture-declarative@1
        type: Greeting
        title: Hello
        """ + "\n"
        try write(intent, to: scenarios.appendingPathComponent("success.yml"))
        try write(intent, to: scenarios.appendingPathComponent("refusal.yml"))
        let set = DeclarativeRecipeScenarioSet(
            recipe: manifest.descriptor.versionedID,
            cases: [
                .init(
                    id: "success",
                    kind: .success,
                    fixturePath: "Success",
                    intentPath: "success.yml",
                    expectedAssessment: .review,
                    expectedOperationPaths: ["Sources/App/Greeting.swift"]
                ),
                .init(
                    id: "refusal",
                    kind: .refusal,
                    fixturePath: "Refusal",
                    intentPath: "refusal.yml",
                    expectedAssessment: .blocked,
                    expectedOperationPaths: [],
                    expectedGapCategories: [.unsupportedSourceShape]
                ),
            ]
        )
        try writeJSON(set, to: scenarios.appendingPathComponent("scenario-set.json"))
        let digest = try await DeclarativeRecipeAcceptance.validate(
            packageURL: packageRoot,
            manifest: manifest
        )
        XCTAssertEqual(digest, try DeclarativeRecipeScenarioBundle.sha256(at: scenarios))
    }

    func testSchemaTwoPlanStillDecodesAndSchemaThreeValidatesTypedGaps() throws {
        let plan = TransformationPlan(
            toolVersion: "test",
            recipe: "fixture@1",
            recipeRegistrySHA256: String(repeating: "a", count: 64),
            intentID: "fixture",
            intentSHA256: String(repeating: "b", count: 64),
            projectRootSHA256: String(repeating: "c", count: 64),
            sourceSnapshotSHA256: String(repeating: "d", count: 64),
            topologySHA256: String(repeating: "e", count: 64),
            sources: [],
            assessment: .blocked,
            changeContract: .additive,
            ownership: .inPlace,
            operations: [],
            decisions: [],
            approvals: [],
            manualExtensionPoints: [],
            warnings: [],
            blockers: ["Missing evidence."],
            gaps: [.init(
                id: "gap-missing-evidence",
                category: .missingPlanningCapability,
                source: .engine,
                summary: "Missing evidence.",
                potentiallyRecipeAddressable: false,
                missingEvidence: ["project-graph"],
                recommendedAction: .updateRepositoryDeclaration
            )],
            budgets: ArchitectureBudgets(),
            metrics: .init(filesCreated: 0, filesReplaced: 0, filesDeleted: 0, generatedLines: 0, generatedBytes: 0, typesIntroduced: 0, protocolsIntroduced: 0, intentBytes: 1)
        )
        try plan.validateContract()
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: TrustedJSON.canonicalData(plan)) as? [String: Any]
        )
        var invalidCurrent = object
        invalidCurrent.removeValue(forKey: "gaps")
        let planDecoder = JSONDecoder()
        planDecoder.dateDecodingStrategy = .iso8601
        let currentWithoutGaps = try planDecoder.decode(
            TransformationPlan.self,
            from: JSONSerialization.data(withJSONObject: invalidCurrent)
        )
        XCTAssertThrowsError(try currentWithoutGaps.validateContract())

        object["schema"] = 2
        object.removeValue(forKey: "gaps")
        let decoded = try planDecoder.decode(
            TransformationPlan.self,
            from: JSONSerialization.data(withJSONObject: object)
        )
        try decoded.validateContract()
        XCTAssertTrue(decoded.gapPackets.isEmpty)

        let unsafeDecisionPlan = TransformationPlan(
            toolVersion: "test",
            recipe: "fixture@1",
            recipeRegistrySHA256: String(repeating: "a", count: 64),
            intentID: "fixture",
            intentSHA256: String(repeating: "b", count: 64),
            projectRootSHA256: String(repeating: "c", count: 64),
            sourceSnapshotSHA256: String(repeating: "d", count: 64),
            topologySHA256: String(repeating: "e", count: 64),
            sources: [],
            assessment: .decisionsRequired,
            changeContract: .additive,
            ownership: .inPlace,
            operations: [.init(
                id: "write-source",
                kind: .create,
                path: "Sources/App/Generated.swift",
                expectedSHA256: nil,
                outputSHA256: String(repeating: "f", count: 64),
                blobSHA256: String(repeating: "f", count: 64),
                affectedSymbols: ["Generated"]
            )],
            decisions: [],
            approvals: [],
            manualExtensionPoints: [],
            warnings: [],
            blockers: [],
            budgets: ArchitectureBudgets(),
            metrics: .init(
                filesCreated: 1,
                filesReplaced: 0,
                filesDeleted: 0,
                generatedLines: 1,
                generatedBytes: 1,
                typesIntroduced: 1,
                protocolsIntroduced: 0,
                intentBytes: 1
            )
        )
        XCTAssertThrowsError(try unsafeDecisionPlan.validateContract())
    }

    func testRecipeCLILifecycleAdmitsPublishesDeprecatesAndRevokes() async throws {
        let root = try temporaryDirectory()
        let keys = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: keys)
        }
        let reviewerKey = try generateKey(at: keys.appendingPathComponent("reviewer"))
        let maintainerKey = try generateKey(at: keys.appendingPathComponent("maintainer"))
        let policy = RecipeTrustPolicy(
            repositoryIdentity: "cli-fixture",
            identities: [
                .init(id: "reviewer", sshPublicKey: reviewerKey.publicKey, roles: [.reviewer]),
                .init(id: "maintainer", sshPublicKey: maintainerKey.publicKey, roles: [.maintainer]),
            ]
        )
        try writeJSON(policy, to: root.appendingPathComponent(".swiftassist/recipe-trust-policy.json"))
        let package = root.appendingPathComponent(".swiftassist/recipes/packages/fixture-declarative@1")
        let manifest = fixtureManifest()
        try writeJSON(manifest, to: package.appendingPathComponent("recipe.json"))
        try makeScenarioBundle(at: package.appendingPathComponent("Scenarios"), manifest: manifest)
        // strictswift:ignore deterministic-code -- CLI subprocess intentionally validates against its real wall clock.
        let approvalNow = Date()
        let approvalPayload = RecipeCandidateApprovalPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            candidateAssessmentSHA256: manifest.candidateAssessmentSHA256,
            approvedAt: approvalNow,
            validUntil: approvalNow.addingTimeInterval(3_600)
        )
        let approval = RecipeCandidateApproval(
            payload: approvalPayload,
            signatures: [try RecipeTrustSigner.sign(
                approvalPayload,
                namespace: "swiftassist-candidate-approval",
                identity: "reviewer",
                keyURL: reviewerKey.privateKey
            )]
        )
        let approvalURL = root.appendingPathComponent(".swiftassist/opportunities/approvals/fixture.json")
        try writeJSON(approval, to: approvalURL)
        let packagePath = ".swiftassist/recipes/packages/fixture-declarative@1"
        var result = try runCLI(["recipes", "validate", packagePath], in: root)
        XCTAssertEqual(result.status, 0, result.stderr)
        result = try runCLI([
            "recipes", "admit", packagePath,
            "--approval", ".swiftassist/opportunities/approvals/fixture.json",
            "--signer", "maintainer=\(maintainerKey.privateKey.path)",
        ], in: root)
        XCTAssertEqual(result.status, 0, result.stderr)
        result = try runCLI([
            "recipes", "publish", packagePath,
            "--approval", ".swiftassist/opportunities/approvals/fixture.json",
            "--admission", ".swiftassist/recipes/admissions/fixture-declarative@1.json",
            "--signer", "maintainer=\(maintainerKey.privateKey.path)",
        ], in: root)
        XCTAssertEqual(result.status, 0, result.stderr)
        XCTAssertNotNil(try TransformationRegistry.discover(in: root).descriptor(for: "fixture-declarative@1"))

        result = try runCLI([
            "recipes", "deprecate", "fixture-declarative@1",
            "--reason", "Superseded by a reviewed successor.",
            "--signer", "maintainer=\(maintainerKey.privateKey.path)",
        ], in: root)
        XCTAssertEqual(result.status, 0, result.stderr)
        XCTAssertNil(try TransformationRegistry.discover(in: root).descriptor(for: "fixture-declarative@1"))
        result = try runCLI([
            "recipes", "revoke", "fixture-declarative@1",
            "--reason", "The admitted source shape is no longer safe.",
            "--signer", "maintainer=\(maintainerKey.privateKey.path)",
        ], in: root)
        XCTAssertEqual(result.status, 0, result.stderr)
        let document = try XCTUnwrap(TrustedRecipeRegistryLoader.loadDocument(in: root)?.0)
        XCTAssertEqual(document.payload.version, 3)
        XCTAssertEqual(document.payload.entries.first?.status, .revoked)
    }

    func testScaffoldRecipeRequiresAndValidatesExactSignedCandidateApproval() async throws {
        let root = try swiftPackage()
        let keys = try temporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: keys)
        }
        let reviewer = try generateKey(at: keys.appendingPathComponent("scaffold-reviewer"))
        let maintainer = try generateKey(at: keys.appendingPathComponent("scaffold-maintainer"))
        let policy = RecipeTrustPolicy(
            repositoryIdentity: "scaffold-fixture",
            identities: [
                .init(id: "reviewer", sshPublicKey: reviewer.publicKey, roles: [.reviewer]),
                .init(id: "maintainer", sshPublicKey: maintainer.publicKey, roles: [.maintainer]),
            ]
        )
        try writeJSON(policy, to: root.appendingPathComponent(".swiftassist/recipe-trust-policy.json"))
        let assessmentHash = String(repeating: "a", count: 64)
        // strictswift:ignore deterministic-code -- CLI subprocess intentionally validates against its real wall clock.
        let approvalNow = Date()
        let approvalPayload = RecipeCandidateApprovalPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            candidateAssessmentSHA256: assessmentHash,
            approvedAt: approvalNow,
            validUntil: approvalNow.addingTimeInterval(3_600)
        )
        let approval = RecipeCandidateApproval(
            payload: approvalPayload,
            signatures: [try RecipeTrustSigner.sign(
                approvalPayload,
                namespace: "swiftassist-candidate-approval",
                identity: "reviewer",
                keyURL: reviewer.privateKey
            )]
        )
        let approvalURL = root.appendingPathComponent(
            ".swiftassist/opportunities/approvals/scaffold.json"
        )
        try writeJSON(approval, to: approvalURL)
        let approvalHash = SHA256Digest.hexDigest(try Data(contentsOf: approvalURL))
        let intentURL = root.appendingPathComponent("scaffold.yml")
        try write(
            """
            schema: 1
            format: swiftassist-transformation-intent
            id: scaffold-reviewed-candidate
            recipe: scaffold-declarative-recipe@1
            candidateAssessmentSHA256: \(assessmentHash)
            candidateApprovalSHA256: \(approvalHash)
            candidate:
              id: fixture-reviewed-recipe
              version: 1
              title: Fixture reviewed recipe
              summary: Exercises exact signed candidate scaffolding.
              transformationClass: T1-explicit-policy
            """ + "\n",
            to: intentURL
        )
        let planURL = root.appendingPathComponent(".swiftassist/runs/scaffold/plan.json")
        let (plan, _) = try await TransformationEngine().plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL
        )
        XCTAssertEqual(plan.assessment, .review)
        XCTAssertEqual(plan.operations.count, 4)
        let proof = try await TransformationEngine().verifyAndApply(
            planURL: planURL,
            projectRoot: root,
            approvals: ["approved-candidate-assessment"],
            approvalProvenance: ["approved-candidate-assessment": "test-review"]
        )
        XCTAssertEqual(proof.status, .passed)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent(
                ".swiftassist/recipes/packages/fixture-reviewed-recipe@1/recipe.json"
            ).path
        ))
    }

    private func fixtureManifest(requiresTests: Bool = true) -> DeclarativeRecipeManifest {
        DeclarativeRecipeManifest(
            incomplete: false,
            candidateAssessmentSHA256: String(repeating: "a", count: 64),
            descriptor: TransformationDescriptor(
                id: "fixture-declarative",
                version: 1,
                title: "Fixture declarative recipe",
                summary: "Creates one bounded Swift declaration.",
                transformationClass: .explicitPolicy,
                requiredPlanningCapabilities: [.syntax, .projectGraph],
                supportedOwnershipModes: [.inPlace],
                defaultAssessment: .review,
                supportedSourceRoles: [.production],
                intentSchema: TransformationIntentSchemaDescriptor(fields: [
                    .string("title", required: true),
                    .string("type", required: true),
                ]),
                verificationContract: VerificationContractDescriptor(
                    changeContract: .additive,
                    recipeVerifier: "external-declarative-output",
                    requiresParse: true,
                    requiresBuild: true,
                    requiresTests: requiresTests,
                    requiresIdempotence: true
                ),
                intentExample: "recipe: fixture-declarative@1"
            ),
            operations: [.init(
                kind: .create,
                pathTemplate: "Sources/App/{{TYPE_PATH}}.swift",
                contentTemplate: "public struct {{TYPE_NAME}} { public let title = {{TITLE}} }\n",
                bindings: [
                    .init(token: "TITLE", intentPath: "title", encoding: .swiftStringLiteral),
                    .init(token: "TYPE_NAME", intentPath: "type", encoding: .swiftIdentifier),
                    .init(token: "TYPE_PATH", intentPath: "type", encoding: .pathComponent),
                ],
                affectedSymbols: ["generated-type"]
            )]
        )
    }

    private func swiftPackage() throws -> URL {
        let root = try temporaryDirectory()
        try write(
            """
            // swift-tools-version:6.0
            import PackageDescription
            let package = Package(name: "Fixture", targets: [
                .target(name: "App"),
                .testTarget(name: "AppTests", dependencies: ["App"]),
            ])
            """ + "\n",
            to: root.appendingPathComponent("Package.swift")
        )
        try write("public enum Placeholder {}\n", to: root.appendingPathComponent("Sources/App/Placeholder.swift"))
        try write(
            "import Testing\n@Test func placeholder() { #expect(true) }\n",
            to: root.appendingPathComponent("Tests/AppTests/PlaceholderTests.swift")
        )
        return root
    }

    private func makeScenarioBundle(
        at scenarios: URL,
        manifest: DeclarativeRecipeManifest
    ) throws {
        try FileManager.default.createDirectory(at: scenarios, withIntermediateDirectories: true)
        let success = try swiftPackage()
        defer { try? FileManager.default.removeItem(at: success) }
        try FileManager.default.copyItem(at: success, to: scenarios.appendingPathComponent("Success"))
        let refusal = try swiftPackage()
        defer { try? FileManager.default.removeItem(at: refusal) }
        try write("public struct Existing {}\n", to: refusal.appendingPathComponent("Sources/App/Greeting.swift"))
        try FileManager.default.copyItem(at: refusal, to: scenarios.appendingPathComponent("Refusal"))
        let intent = """
        schema: 1
        format: swiftassist-transformation-intent
        id: scenario-greeting
        recipe: fixture-declarative@1
        type: Greeting
        title: Hello
        """ + "\n"
        try write(intent, to: scenarios.appendingPathComponent("success.yml"))
        try write(intent, to: scenarios.appendingPathComponent("refusal.yml"))
        try writeJSON(
            DeclarativeRecipeScenarioSet(
                recipe: manifest.descriptor.versionedID,
                cases: [
                    .init(
                        id: "success", kind: .success, fixturePath: "Success",
                        intentPath: "success.yml", expectedAssessment: .review,
                        expectedOperationPaths: ["Sources/App/Greeting.swift"]
                    ),
                    .init(
                        id: "refusal", kind: .refusal, fixturePath: "Refusal",
                        intentPath: "refusal.yml", expectedAssessment: .blocked,
                        expectedOperationPaths: [], expectedGapCategories: [.unsupportedSourceShape]
                    ),
                ]
            ),
            to: scenarios.appendingPathComponent("scenario-set.json")
        )
    }

    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-recipe-trust-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func generateKey(at url: URL) throws -> (privateKey: URL, publicKey: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        process.arguments = ["-q", "-t", "ed25519", "-N", "", "-f", url.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw RecipeTrustError.commandFailed("key generation failed") }
        let publicKey = try String(contentsOf: URL(fileURLWithPath: url.path + ".pub"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (url, publicKey)
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try write(Data(encoder.encode(value)), to: url)
    }

    private func write(_ value: String, to url: URL) throws {
        try write(Data(value.utf8), to: url)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func runCLI(
        _ arguments: [String],
        in workingDirectory: URL
    ) throws -> (status: Int32, stdout: String, stderr: String) {
        let executable = Bundle(for: Self.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("swiftassist")
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        return (
            process.terminationStatus,
            String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
            String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        )
    }
}
