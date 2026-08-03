import Foundation
@testable import SwiftAssistCore
import XCTest

final class RecompositionRenderingTests: XCTestCase {
    func testRecognizedLayoutCommentIsRemovedButMeaningfulCommentIsPreserved() async throws {
        let fixture = try RecompositionFixture()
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
        let fixture = try RecompositionFixture()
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
        let fixture = try RecompositionFixture()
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
        let fixture = try RecompositionFixture(verificationEnabled: false)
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
        let fixture = try RecompositionFixture()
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
        let fixture = try RecompositionFixture()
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
        let fixture = try RecompositionFixture()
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
}
