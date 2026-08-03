import XCTest
@testable import SwiftAssistCore

final class ViolationOrderingTests: XCTestCase {
    func testDeduplicationUsesTypedIdentityRatherThanDelimitedText() {
        let first = violation(ruleID: "a|/b", file: "/c.swift")
        let second = violation(ruleID: "a", file: "/b|/c.swift")

        let ordered = ViolationOrdering.deduplicated([first, second, first])

        XCTAssertEqual(ordered.count, 2)
        XCTAssertEqual(ordered.map(\.ruleId), ["a", "a|/b"])
    }

    private func violation(ruleID: String, file: String) -> Violation {
        Violation(
            ruleId: ruleID,
            category: .safety,
            severity: .warning,
            message: "message",
            location: Location(
                file: URL(fileURLWithPath: file),
                line: 1,
                column: 1
            )
        )
    }
}
