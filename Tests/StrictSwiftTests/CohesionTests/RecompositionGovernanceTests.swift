import Foundation
@testable import SwiftAssistCore
import XCTest

final class RecompositionGovernanceTests: XCTestCase {
    func testRulesExposeTypedAgentPacketAndEnforceOnlyConfiguredFamilies() async throws {
        let fixture = try RecompositionFixture()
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
        let fixture = try RecompositionFixture(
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
        let fixture = try RecompositionFixture()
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
        let workspaceModel = try RecompositionFixture(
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

        let taskRow = try RecompositionFixture()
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

        let protocolSeam = try RecompositionFixture()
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
}
