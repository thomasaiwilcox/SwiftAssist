import Foundation
@testable import SwiftAssistCore
import XCTest

final class RecompositionBoundaryTests: XCTestCase {
    func testExplicitFamilyCannotOverrideOutputLimitOrPathContainment() async throws {
        let baseFamily = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "Example",
            owner: "Owner",
            destination: "Sources/Example/Owner.swift",
            include: ["Sources/Example/Owner*.swift"]
        )
        let fixture = try RecompositionFixture(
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

        let escaping = try RecompositionFixture(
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

    func testExplicitFamilyCannotMoveDeclarationThatCollidesWithDestinationSibling() async throws {
        let family = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "Example",
            owner: "Owner",
            destination: "Sources/Example/Owner.swift",
            include: ["Sources/Example/Owner*.swift"]
        )
        let fixture = try RecompositionFixture(
            recomposition: RecompositionConfiguration(families: [family])
        )
        defer { fixture.remove() }
        try fixture.write(
            "Sources/Example/Owner.swift",
            "struct Owner {}\nstruct Duplicate {}\n"
        )
        try fixture.write(
            "Sources/Example/OwnerActions.swift",
            "extension Owner { func action() {} }\n"
        )
        try fixture.write(
            "Sources/Example/OwnerState.swift",
            "struct Duplicate {}\n"
        )

        let plan = try await RecompositionEngine().plan(
            paths: [fixture.sources],
            projectRoot: fixture.root,
            configuration: fixture.configuration
        )

        let familyPlan = try XCTUnwrap(plan.families.first)
        XCTAssertEqual(familyPlan.assessment, .blocked)
        XCTAssertTrue(familyPlan.blockers.contains {
            $0.contains("top-level name collision")
        })
        XCTAssertTrue(familyPlan.operationIDs.isEmpty)
    }

    func testExplicitFamilyCannotOverrideAuthoritativeTargetMembership() async throws {
        let family = RecompositionFamilyConfiguration(
            id: "owner-family",
            target: "DifferentTarget",
            owner: "Owner",
            destination: "Sources/Example/Owner.swift",
            include: ["Sources/Example/Owner*.swift"]
        )
        let fixture = try RecompositionFixture(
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
        let fixture = try RecompositionFixture(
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
        let fixture = try RecompositionFixture(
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
}
