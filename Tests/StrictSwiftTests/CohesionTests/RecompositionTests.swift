import Foundation
@testable import SwiftAssistCore
import XCTest

final class RecompositionTests: XCTestCase {
    func testExactOwnerExtensionFamilyIsAutomaticAndDeterministic() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.writeFamily(
            owner: "WorkspaceTaskMenuPresentation",
            imports: ["Foundation", "Foundation"]
        )

        let engine = RecompositionEngine()
        let first = try await engine.plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let second = try engine.plan(
            sourceFiles: Array(try fixture.sourceFiles().reversed()),
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        let family = try XCTUnwrap(first.families.first)
        XCTAssertEqual(family.owner, "WorkspaceTaskMenuPresentation")
        XCTAssertEqual(family.assessment, .automatic)
        XCTAssertEqual(family.members.count, 3)
        XCTAssertEqual(family.metrics.traversalReduction, 2)
        XCTAssertEqual(family.id, second.families.first?.id)
        XCTAssertEqual(
            first.operations.map(\.id),
            second.operations.map(\.id)
        )

        let replacement = try XCTUnwrap(
            first.operations.first(where: { $0.kind == .replace })
        )
        let content = try XCTUnwrap(replacement.newContent)
        XCTAssertLessThan(
            content.range(of: "func action()")!.lowerBound,
            content.range(of: "func state()")!.lowerBound
        )
        XCTAssertEqual(content.components(separatedBy: "import Foundation").count - 1, 1)
    }

    func testDifferingImportSetsRequireReviewAndSemanticAdapter() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.writeFamily(
            owner: "WorkspaceTaskMenuPresentation",
            imports: ["Foundation", "SwiftUI"]
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let family = try XCTUnwrap(plan.families.first)
        XCTAssertEqual(family.assessment, .review)
        XCTAssertTrue(family.cautions.contains { $0.hasPrefix("Import sets differ") })
        XCTAssertFalse(family.operationIDs.isEmpty)
    }

    func testConformanceAndSourceLocationFamiliesAbstain() async throws {
        let conformance = try Fixture()
        defer { conformance.remove() }
        try conformance.write(
            "Sources/Example/Owner.swift",
            "struct Owner {}\n"
        )
        try conformance.write(
            "Sources/Example/OwnerActions.swift",
            "extension Owner { func action() {} }\n"
        )
        try conformance.write(
            "Sources/Example/OwnerEquatable.swift",
            "extension Owner: Equatable { static func == (lhs: Owner, rhs: Owner) -> Bool { true } }\n"
        )
        let protectedPlan = try await RecompositionEngine().plan(
            paths: [conformance.sources],
            projectRoot: conformance.root,
            configuration: conformance.configuration
        )
        XCTAssertEqual(protectedPlan.families.first?.assessment, .protected)
        XCTAssertTrue(protectedPlan.families.first?.operationIDs.isEmpty == true)

        let sourceLocation = try Fixture()
        defer { sourceLocation.remove() }
        try sourceLocation.write(
            "Sources/Example/Owner.swift",
            "struct Owner {}\n"
        )
        try sourceLocation.write(
            "Sources/Example/OwnerActions.swift",
            "extension Owner { static let source = #fileID }\n"
        )
        try sourceLocation.write(
            "Sources/Example/OwnerState.swift",
            "extension Owner { static let state = 1 }\n"
        )
        let blockedPlan = try await RecompositionEngine().plan(
            paths: [sourceLocation.sources],
            projectRoot: sourceLocation.root,
            configuration: sourceLocation.configuration
        )
        XCTAssertEqual(blockedPlan.families.first?.assessment, .blocked)
        XCTAssertTrue(
            blockedPlan.families.first?.blockers.contains {
                $0.contains("source-location literal")
            } == true
        )
    }

    func testExternalOwnerExtensionsAreNotGrouped() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write("Sources/Example/ViewOne.swift", "extension View { func one() {} }\n")
        try fixture.write("Sources/Example/ViewTwo.swift", "extension View { func two() {} }\n")
        try fixture.write("Sources/Example/ViewThree.swift", "extension View { func three() {} }\n")

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        XCTAssertTrue(plan.families.isEmpty)
    }

    func testSwiftPackageLiteralCustomTargetPathIsAuthoritative() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(
            "Package.swift",
            """
            // swift-tools-version:6.0
            import PackageDescription
            let package = Package(
                name: "Fixture",
                targets: [
                    .target(
                        name: "Example",
                        path: "Implementation/Core",
                        exclude: ["Excluded"],
                        sources: ["Feature"]
                    )
                ]
            )
            """
        )
        try fixture.write(
            "Implementation/Core/Feature/Owner.swift",
            "struct Owner {}\n"
        )
        try fixture.write(
            "Implementation/Core/Feature/OwnerActions.swift",
            "extension Owner { func action() {} }\n"
        )
        try fixture.write(
            "Implementation/Core/Feature/OwnerState.swift",
            "extension Owner { func state() {} }\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.root.appendingPathComponent("Implementation/Core/Feature")],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let family = try XCTUnwrap(plan.families.first)
        XCTAssertEqual(family.target, "Example")
        XCTAssertEqual(family.module, "Example")
        XCTAssertEqual(family.topologyProvenance, .swiftPM)
        XCTAssertEqual(family.assessment, .automatic)
    }

    func testVerifiedApplicationPublishesWholeCampaignAndIsIdempotent() async throws {
        let fixture = try Fixture(verificationEnabled: false)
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
        let fixture = try Fixture(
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
        let fixture = try Fixture(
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

    func testSavedPlanOperationsMustMatchFreshDeterministicPlanning() async throws {
        let fixture = try Fixture(verificationEnabled: false)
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
        let fixture = try Fixture(verificationEnabled: false)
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

    func testRulesExposeTypedAgentPacketAndEnforceOnlyConfiguredFamilies() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])
        let sourceFiles = try fixture.sourceFiles()
        let context = AnalysisContext(
            sourceFiles: sourceFiles,
            workspace: fixture.root,
            configuration: fixture.configuration
        )
        let owner = try XCTUnwrap(context.canonicalSourceFile)
        let findings = await FileFragmentationRule().analyze(owner, in: context)
        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(finding.recomposition?.assessment, .automatic)
        XCTAssertFalse(finding.gateable)

        let report = try AgentReporter().generateReport(findings)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String: Any]
        )
        XCTAssertEqual(object["schemaVersion"] as? Int, 5)
        let reported = try XCTUnwrap(object["violations"] as? [[String: Any]])
        XCTAssertNotNil(reported.first?["recompositionPacket"])
        XCTAssertNil(reported.first?["decisionPacket"])
    }

    func testEnforcedFamilyDriftRemainsGateableWhenMechanicalApplyIsBlocked() async throws {
        let family = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "Example",
            owner: "Owner",
            destination: "Sources/Example/Owner.swift",
            include: ["Sources/Example/Owner*.swift"],
            policy: .enforce
        )
        let fixture = try Fixture(
            recomposition: RecompositionConfiguration(families: [family])
        )
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "struct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "extension Owner { static let source = #fileID }\n"
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "extension Owner { static let state = 1 }\n"
        )
        let sourceFiles = try fixture.sourceFiles()
        let context = AnalysisContext(
            sourceFiles: sourceFiles,
            workspace: fixture.root,
            configuration: fixture.configuration
        )
        let canonical = try XCTUnwrap(context.canonicalSourceFile)

        let findings = await FileFamilyDriftRule().analyze(canonical, in: context)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertTrue(finding.gateable)
        XCTAssertEqual(finding.recomposition?.assessment, .blocked)
        XCTAssertTrue(finding.message.contains("blocked by a mechanical safety gate"))
    }

    func testSchemaTwoRecompositionConfigurationIsTypedAndStrict() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let configurationURL = fixture.root.appendingPathComponent(".strictswift.yml")
        try """
        schema: 2
        recomposition:
          inference: explicit-only
          minimumFragments: 4
          maximumOutputLines: 1200
          rewriteLayoutComments: preserve
          protectedPaths:
            - Sources/Generated/**
          protectedSymbols:
            - CloudKitExecutor
          families:
            - id: owner-family
              target: Example
              owner: Owner
              destination: Sources/Example/Owner.swift
              include:
                - Sources/Example/Owner*.swift
              policy: enforce
          verification:
            requireBuild: false
            requireTests: false
            requireAPIStability: false
            requireStrictSwift: false
            commands:
              - name: semantic-reference
                executable: Scripts/semantic-reference
                arguments:
                  - --json
        """.write(to: configurationURL, atomically: true, encoding: .utf8)

        let configuration = try Configuration.load(from: configurationURL)
        XCTAssertEqual(configuration.recomposition.inference, .explicitOnly)
        XCTAssertEqual(configuration.recomposition.minimumFragments, 4)
        XCTAssertEqual(configuration.recomposition.families.first?.policy, .enforce)
        XCTAssertEqual(
            configuration.recomposition.verification.commands.first?.arguments,
            ["--json"]
        )
    }

    func testTaskManAcceptanceShapesStayConservativeAndBounded() async throws {
        let workspaceModel = try Fixture(
            recomposition: RecompositionConfiguration(maximumOutputLines: 20)
        )
        defer { workspaceModel.remove() }
        try workspaceModel.write(
            "Sources/Example/WorkspaceModel.swift",
            "final class WorkspaceModel {}\n"
        )
        for stem in [
            "WorkspaceModelQueryAlpha", "WorkspaceModelQueryBeta",
            "WorkspaceModelQueryGamma", "WorkspaceModelSyncAlpha",
            "WorkspaceModelSyncBeta", "WorkspaceModelSyncGamma",
        ] {
            try workspaceModel.write(
                "Sources/Example/\(stem).swift",
                """
                extension WorkspaceModel {
                    func \(stem.lowercased())() {
                        let value = 1
                        _ = value
                    }
                }
                """
            )
        }
        let workspacePlan = try await RecompositionEngine().plan(
            paths: [workspaceModel.sources],
            projectRoot: workspaceModel.root,
            configuration: workspaceModel.configuration
        )
        XCTAssertEqual(
            Set(workspacePlan.families.map(\.owner)),
            ["WorkspaceModel.Query", "WorkspaceModel.Sync"]
        )
        XCTAssertTrue(workspacePlan.families.allSatisfy {
            $0.assessment == .review && $0.operationIDs.isEmpty
        })
        XCTAssertFalse(workspacePlan.families.contains { $0.owner == "WorkspaceModel" })

        let taskRow = try Fixture()
        defer { taskRow.remove() }
        try taskRow.write("Sources/Example/TaskRow.swift", "struct TaskRow {}\n")
        try taskRow.write(
            "Sources/Example/TaskRowActions.swift",
            "enum TaskRowActions { case open }\n"
        )
        try taskRow.write(
            "Sources/Example/TaskRowPresentation.swift",
            "struct TaskRowPresentation { let title: String }\n"
        )
        let taskRowPlan = try await RecompositionEngine().plan(
            paths: [taskRow.sources],
            projectRoot: taskRow.root,
            configuration: taskRow.configuration
        )
        XCTAssertEqual(taskRowPlan.families.first?.owner, "TaskRow")
        XCTAssertEqual(taskRowPlan.families.first?.assessment, .review)

        let protocolSeam = try Fixture()
        defer { protocolSeam.remove() }
        try protocolSeam.write(
            "Sources/Example/CloudKitExecutor.swift",
            "protocol CloudKitExecutor { func run() }\n"
        )
        try protocolSeam.write(
            "Sources/Example/CloudKitExecutorFetch.swift",
            "struct CloudKitExecutorFetch {}\n"
        )
        try protocolSeam.write(
            "Sources/Example/CloudKitExecutorSave.swift",
            "struct CloudKitExecutorSave {}\n"
        )
        let protocolPlan = try await RecompositionEngine().plan(
            paths: [protocolSeam.sources],
            projectRoot: protocolSeam.root,
            configuration: protocolSeam.configuration
        )
        XCTAssertTrue(protocolPlan.families.isEmpty)
    }

    func testRecognizedLayoutCommentIsRemovedButMeaningfulCommentIsPreserved() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "import Foundation\n\nstruct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            """
            import Foundation

            // This file contains Owner extensions.
            // This action remains separate from persistence for a product reason.
            extension Owner { func action() {} }
            """
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "import Foundation\n\nextension Owner { func state() {} }\n"
        )
        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let output = try XCTUnwrap(
            plan.operations.first(where: { $0.kind == .replace })?.newContent
        )
        XCTAssertFalse(output.contains("This file contains Owner extensions"))
        XCTAssertTrue(output.contains("This action remains separate from persistence"))
    }

    func testMeaningfulEOFCommentTravelsWithMovedDeclaration() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "import Foundation\n\nstruct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            """
            import Foundation

            extension Owner { func action() {} }
            // Keep this rationale with the action extension.
            """
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "import Foundation\n\nextension Owner { func state() {} }\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        let output = try XCTUnwrap(
            plan.operations.first(where: { $0.kind == .replace })?.newContent
        )
        XCTAssertTrue(
            output.contains(
                "extension Owner { func action() {} }\n// Keep this rationale with the action extension."
            )
        )
    }

    func testImportAttachedMeaningfulCommentBlocksRatherThanBeingLost() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "import Foundation\n\nstruct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            """
            // Foundation is intentionally imported here for a tooling integration.
            import Foundation

            extension Owner { func action() {} }
            """
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "import Foundation\n\nextension Owner { func state() {} }\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(plan.families.first?.assessment, .blocked)
        XCTAssertTrue(plan.families.first?.blockers.contains {
            $0.contains("import-attached comment")
        } == true)
        XCTAssertTrue(plan.families.first?.operationIDs.isEmpty == true)
    }

    func testExplicitFamilyCannotDeleteStandaloneCommentAnchor() async throws {
        let family = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "Example",
            owner: "Owner",
            destination: "Sources/Example/Owner.swift",
            include: ["Sources/Example/Owner*.swift"]
        )
        let fixture = try Fixture(
            recomposition: RecompositionConfiguration(families: [family])
        )
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "struct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "extension Owner { func action() {} }\n"
        )
        try fixture.write(
            "Sources/Example/OwnerNotes.swift",
            "// This standalone rationale is not a movable declaration.\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(plan.families.first?.assessment, .blocked)
        XCTAssertTrue(plan.families.first?.blockers.contains {
            $0.contains("standalone import/comment anchor")
        } == true)
        XCTAssertTrue(plan.families.first?.operationIDs.isEmpty == true)
    }

    func testRendererPreservesOneLegalHeaderAndDeduplicatesExactImports() async throws {
        let fixture = try Fixture(verificationEnabled: false)
        defer { fixture.remove() }
        let header = "// Copyright 2026 Example. All rights reserved."
        try fixture.write(
            "Sources/Example/Owner.swift",
            """
            \(header)

            @_exported import Foundation
            @_exported import Foundation

            struct Owner {}
            """
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            """
            \(header)

            @_exported import Foundation

            // The text "#fileID" in a comment is not a source-location literal.
            extension Owner { func action() {} }
            """
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            """
            \(header)

            @_exported import Foundation

            extension Owner { static let explanatoryText = "#filePath" }
            """
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        let family = try XCTUnwrap(plan.families.first)
        XCTAssertEqual(
            family.assessment,
            .automatic,
            family.blockers.joined(separator: "\n")
        )
        let output = try XCTUnwrap(
            plan.operations.first(where: { $0.kind == .replace })?.newContent
        )
        XCTAssertEqual(output.components(separatedBy: header).count - 1, 1)
        XCTAssertEqual(
            output.components(separatedBy: "@_exported import Foundation").count - 1,
            1
        )
        XCTAssertLessThan(
            try XCTUnwrap(output.range(of: header)?.lowerBound),
            try XCTUnwrap(output.range(of: "@_exported import Foundation")?.lowerBound)
        )
        let proof = try await RecompositionEngine().verifyAndApply(
            plan,
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        XCTAssertEqual(proof.status, .passed)
    }

    func testDifferingLegalHeadersBlockTheFamily() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "// Copyright 2025 Example.\n\nstruct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "// Copyright 2026 Example.\n\nextension Owner { func action() {} }\n"
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "// Copyright 2025 Example.\n\nextension Owner { func state() {} }\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        XCTAssertEqual(plan.families.first?.assessment, .blocked)
        XCTAssertTrue(plan.families.first?.blockers.contains {
            $0.contains("Legal headers differ")
        } == true)
    }

    func testLegalHeaderFromFragmentsIsPreservedAsOneCompleteBlock() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let header = """
        // Copyright 2026 Example.
        // All rights reserved.
        """
        try fixture.write(
            "Sources/Example/Owner.swift",
            "import Foundation\n\nstruct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "\(header)\n\nimport Foundation\n\nextension Owner { func action() {} }\n"
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "\(header)\n\nimport Foundation\n\nextension Owner { func state() {} }\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        let family = try XCTUnwrap(plan.families.first)
        XCTAssertEqual(family.assessment, .automatic)
        let output = try XCTUnwrap(
            plan.operations.first(where: { $0.kind == .replace })?.newContent
        )
        XCTAssertEqual(output.components(separatedBy: header).count - 1, 1)
        XCTAssertTrue(output.hasPrefix(header))
    }

    func testNonMarkerLegalHeaderLinesParticipateInDifferenceCheck() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "// Copyright 2026 Example.\n// All rights reserved.\n\nstruct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "// Copyright 2026 Example.\n// Redistribution permitted.\n\nextension Owner { func action() {} }\n"
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "// Copyright 2026 Example.\n// All rights reserved.\n\nextension Owner { func state() {} }\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(plan.families.first?.assessment, .blocked)
        XCTAssertTrue(plan.families.first?.blockers.contains {
            $0.contains("Legal headers differ")
        } == true)
    }

    func testExplicitFamilyCannotOverrideOutputLimitOrPathContainment() async throws {
        let baseFamily = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "Example",
            owner: "Owner",
            destination: "Sources/Example/Owner.swift",
            include: ["Sources/Example/Owner*.swift"]
        )
        let fixture = try Fixture(
            recomposition: RecompositionConfiguration(
                maximumOutputLines: 2,
                families: [baseFamily]
            )
        )
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])
        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )
        XCTAssertEqual(plan.families.first?.assessment, .blocked)
        XCTAssertTrue(plan.families.first?.blockers.contains {
            $0.contains("line limit")
        } == true)

        let escaping = try Fixture(
            recomposition: RecompositionConfiguration(
                families: [
                    .init(
                        id: "escaping-family",
                        target: "Example",
                        owner: "Owner",
                        destination: "../Escaped.swift",
                        include: ["Sources/Example/Owner*.swift"]
                    ),
                ]
            )
        )
        defer { escaping.remove() }
        try escaping.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])
        let escapingPlan = try await RecompositionEngine().plan(
            paths: [escaping.sources],
            projectRoot: escaping.root,
            configuration: escaping.configuration
        )
        XCTAssertEqual(escapingPlan.families.first?.assessment, .blocked)
        XCTAssertTrue(escapingPlan.families.first?.operationIDs.isEmpty == true)
    }

    func testExplicitFamilyCannotMoveTopLevelExecutableStatements() async throws {
        let family = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "Example",
            owner: "Owner",
            destination: "Sources/Example/Owner.swift",
            include: ["Sources/Example/Owner*.swift"]
        )
        let fixture = try Fixture(
            recomposition: RecompositionConfiguration(families: [family])
        )
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "struct Owner {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "extension Owner { func action() {} }\n"
        )
        try fixture.write(
            "Sources/Example/OwnerMain.swift",
            "print(\"This statement must remain in its original file.\")\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(plan.families.first?.assessment, .blocked)
        XCTAssertTrue(plan.families.first?.blockers.contains {
            $0.contains("Top-level executable statements")
        } == true)
        XCTAssertTrue(plan.families.first?.operationIDs.isEmpty == true)
    }

    func testExplicitFamilyCannotOverrideAuthoritativeTargetMembership() async throws {
        let family = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "DifferentTarget",
            owner: "Owner",
            destination: "Sources/Example/Owner.swift",
            include: ["Sources/Example/Owner*.swift"]
        )
        let fixture = try Fixture(
            recomposition: RecompositionConfiguration(families: [family])
        )
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(plan.families.first?.assessment, .blocked)
        XCTAssertTrue(plan.families.first?.blockers.contains {
            $0.contains("does not match authoritative member target membership")
        } == true)
        XCTAssertTrue(plan.families.first?.operationIDs.isEmpty == true)
    }

    func testExplicitFamilyWithoutCanonicalOwnerDestinationRequiresReview() async throws {
        let family = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "Example",
            owner: "Owner",
            destination: "Sources/Example/Bucket.swift",
            include: [
                "Sources/Example/Bucket.swift",
                "Sources/Example/Owner*.swift",
            ]
        )
        let fixture = try Fixture(
            recomposition: RecompositionConfiguration(families: [family])
        )
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Bucket.swift",
            "import Foundation\n\nstruct Bucket {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "import Foundation\n\nextension Owner { func action() {} }\n"
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "import Foundation\n\nextension Owner { func state() {} }\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(plan.families.first?.assessment, .review)
        XCTAssertTrue(plan.families.first?.cautions.contains {
            $0.contains("destination does not declare the exact owner")
        } == true)
    }

    func testExplicitFamilyCannotCreateDestinationOutsideTargetSourceRoots() async throws {
        let family = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "Example",
            owner: "Owner",
            destination: "Generated/Owner.swift",
            include: ["Sources/Example/Owner*.swift"]
        )
        let fixture = try Fixture(
            recomposition: RecompositionConfiguration(families: [family])
        )
        defer { fixture.remove() }
        try fixture.writeFamily(owner: "Owner", imports: ["Foundation", "Foundation"])

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        XCTAssertEqual(plan.families.first?.assessment, .blocked)
        XCTAssertTrue(plan.families.first?.blockers.contains {
            $0.contains("membership is unavailable for the new destination")
        } == true)
        XCTAssertTrue(plan.families.first?.operationIDs.isEmpty == true)
    }

    func testTransactionRestoresEarlierWritesWhenPublicationFails() throws {
        let fixture = try Fixture()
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

private final class Fixture {
    let root: URL
    let sources: URL
    let configuration: Configuration

    init(
        verificationEnabled: Bool = true,
        recomposition: RecompositionConfiguration? = nil
    ) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "strictswift-recomposition-\(UUID().uuidString)",
            isDirectory: true
        )
        sources = root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources/Example"),
            withIntermediateDirectories: true
        )
        try """
        // swift-tools-version:6.0
        import PackageDescription
        let package = Package(
            name: "Fixture",
            targets: [.target(name: "Example")]
        )
        """.write(
            to: root.appendingPathComponent("Package.swift"),
            atomically: true,
            encoding: .utf8
        )
        configuration = Configuration(
            recomposition: recomposition ?? RecompositionConfiguration(
                verification: RecompositionVerificationConfiguration(
                    requireBuild: verificationEnabled,
                    requireTests: verificationEnabled,
                    requireAPIStability: verificationEnabled,
                    requireStrictSwift: verificationEnabled
                )
            )
        )
    }

    func writeFamily(owner: String, imports: [String]) throws {
        precondition(imports.count == 2)
        try write(
            "Sources/Example/\(owner).swift",
            "import \(imports[0])\n\nstruct \(owner) {}\n"
        )
        try write(
            "Sources/Example/\(owner)Actions.swift",
            "import \(imports[0])\n\nextension \(owner) { func action() {} }\n"
        )
        try write(
            "Sources/Example/\(owner)State.swift",
            "import \(imports[1])\n\nextension \(owner) { func state() {} }\n"
        )
    }

    func write(_ path: String, _ contents: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    func sourceFiles() throws -> [SourceFile] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Sources/Example"),
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "swift" }
        let classification = SourceClassification(
            role: .production,
            targetName: "Example",
            source: .authoritativeTarget
        )
        return try urls.map {
            try SourceFile(
                url: $0,
                moduleName: "Example",
                classification: classification
            )
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
