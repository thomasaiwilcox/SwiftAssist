import XCTest
@testable import SwiftAssistCore

final class FlakyTestSetupPatternRuleTests: XCTestCase {
    func testFlakyTestPatternRuleDetectsDiscardedSetupFailure() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            override func setUp() {
                try? FileManager.default.createDirectory(
                    at: fixtureURL,
                    withIntermediateDirectories: true
                )
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)

        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("setup error"))
    }

    func testFlakyTestPatternRuleAllowsHandledOptionalSetupFailure() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            override func setUp() {
                let result = try? FileManager.default.createDirectory(
                    at: fixtureURL,
                    withIntermediateDirectories: true
                )
                XCTAssertNotNil(result)
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)

        XCTAssertTrue(violations.isEmpty)
    }

    func testFlakyTestPatternRuleLeavesOrdinaryDiscardedTryOptionalToGenericRule() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testPersistence() {
                try? saveFixture()
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)

        XCTAssertTrue(violations.isEmpty)
    }

    private func analyzeWithRule(_ rule: Rule, code: String) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: rule,
            source: code,
            configuration: Configuration(),
            fileName: "FlakyTestSetupPatternRuleTests.swift"
        )
    }
}
