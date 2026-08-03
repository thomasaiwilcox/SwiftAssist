import Foundation
@testable import SwiftAssistCore
import XCTest

final class RecompositionTests: XCTestCase {
    func testExactOwnerExtensionFamilyIsAutomaticAndDeterministic() async throws {
        let fixture = try RecompositionFixture()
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
        let actionRange = try XCTUnwrap(content.range(of: "func action()"))
        let stateRange = try XCTUnwrap(content.range(of: "func state()"))
        XCTAssertLessThan(
            actionRange.lowerBound,
            stateRange.lowerBound
        )
        XCTAssertEqual(content.components(separatedBy: "import Foundation").count - 1, 1)
    }

    func testDifferingImportSetsRequireReviewAndSemanticAdapter() async throws {
        let fixture = try RecompositionFixture()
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
        let conformance = try RecompositionFixture()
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

        let sourceLocation = try RecompositionFixture()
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
        let fixture = try RecompositionFixture()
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
        let fixture = try RecompositionFixture()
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
}
