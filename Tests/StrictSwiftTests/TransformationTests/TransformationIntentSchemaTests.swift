import XCTest
@testable import SwiftAssistCore

final class TransformationIntentSchemaTests: XCTestCase {
    func testValidatorAcceptsEveryDeclaredValueKind() throws {
        let schema = TransformationIntentSchemaDescriptor(fields: [
            .init("boolean", kind: .boolean, required: true),
            .init("double", kind: .double, required: true),
            .init("integer", kind: .integer, required: true),
            .init("number", kind: .number, required: true),
            .object("object", required: true, fields: [
                .string("value", required: true),
            ]),
            .objects("objects", required: true, fields: [
                .string("value", required: true),
            ]),
            .string("string", required: true, allowed: ["accepted"]),
            .strings("strings", required: true),
        ])
        let intent = makeIntent(values: [
            "boolean": .boolean(true),
            "double": .double(1.5),
            "integer": .integer(1),
            "number": .integer(2),
            "object": .object(["value": .string("one")]),
            "objects": .array([
                .object(["value": .string("two")]),
                .object(["value": .string("three")]),
            ]),
            "string": .string("accepted"),
            "strings": .array([.string("four"), .string("five")]),
        ])

        XCTAssertNoThrow(try schema.validate(intent))
    }

    func testValidatorReportsTheExactInvalidObjectArrayElement() throws {
        let schema = TransformationIntentSchemaDescriptor(fields: [
            .objects("items", required: true, fields: [
                .string("name", required: true),
            ]),
        ])
        let intent = makeIntent(values: [
            "items": .array([
                .object(["name": .string("valid")]),
                .string("invalid"),
            ]),
        ])

        XCTAssertThrowsError(try schema.validate(intent)) { error in
            XCTAssertEqual(
                error as? TransformationError,
                .invalidIntent("items[1] must be object")
            )
        }
    }

    private func makeIntent(values: [String: IntentValue]) -> TransformationIntent {
        let metadata: [String: IntentValue] = [
            "schema": .integer(TransformationIntent.currentSchema),
            "format": .string("swiftassist-transformation-intent"),
            "id": .string("schema-test"),
            "recipe": .string("schema-test@1"),
        ]
        return TransformationIntent(
            schema: TransformationIntent.currentSchema,
            format: "swiftassist-transformation-intent",
            id: "schema-test",
            recipe: "schema-test@1",
            values: metadata.merging(values) { _, supplied in supplied }
        )
    }
}
