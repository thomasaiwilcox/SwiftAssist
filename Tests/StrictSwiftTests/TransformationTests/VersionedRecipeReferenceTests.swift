import Foundation
import XCTest
@testable import SwiftAssistCore

final class VersionedRecipeReferenceTests: XCTestCase {
    func testTransformationIntentRejectsMalformedRecipeReferences() throws {
        let invalidRecipes = [
            "Add-Stored-Property@1",
            "add-stored-property@0",
            "add-stored-property@01",
            "add-stored-property@latest",
        ]

        for (index, recipe) in invalidRecipes.enumerated() {
            let document = try temporaryDocument(
                named: "intent-\(index).yml",
                contents: """
                schema: 1
                format: swiftassist-transformation-intent
                id: malformed-recipe-\(index)
                recipe: \(recipe)
                """
            )
            defer { try? FileManager.default.removeItem(at: document.root) }

            XCTAssertThrowsError(try TransformationIntent.load(from: document.url)) { error in
                guard case TransformationError.invalidIntent(let detail) = error else {
                    return XCTFail("Expected invalid intent for \(recipe), got \(error)")
                }
                XCTAssertTrue(detail.contains("exact recipe@version"))
            }
        }
    }

    func testOpportunityRequestRejectsNoncanonicalRecipeReference() throws {
        let document = try temporaryDocument(
            named: "observation.yml",
            contents: """
            schema: 1
            format: swiftassist-recipe-opportunity-request
            id: OBS-MALFORMED-RECIPE
            topic: selection-command-propagation
            review: .swiftassist/reviews/review.json
            gap:
              category: near-fit-recipe
              attemptedRecipe: add-stored-property@01
              recipesConsidered:
                - add-stored-property@01
              rationale: A bounded rationale.
            """
        )
        defer { try? FileManager.default.removeItem(at: document.root) }

        XCTAssertThrowsError(try OpportunityObservationRequest.load(from: document.url)) { error in
            XCTAssertTrue(error.localizedDescription.contains("exact recipe@version"))
        }
    }

    private func temporaryDocument(
        named name: String,
        contents: String
    ) throws -> (root: URL, url: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return (root, url)
    }
}
