import XCTest
@testable import SwiftAssistCore

final class ForceCastRuleTests: XCTestCase {

    func testDetectsForceCast() async throws {
        let source = """
        class MyClass {
            func process(_ value: Any) {
                let result = value as! String
                print(result)
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: ForceCastRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "force-cast")
        XCTAssertTrue(violations.first?.message.contains("Force cast") ?? false)
    }

    func testAppliesExplicitForceCastPolicyToTestFiles() async throws {
        let source = """
        class MyTests {
            func testSomething() {
                let result = someValue as! String
                XCTAssertEqual(result, "test")
            }
        }
        """

        let violations = try await analyzeTemporarySource(
            with: ForceCastRule(),
            source: source,
            fileName: "Tests/MyTests.swift"
        )

        XCTAssertEqual(violations.count, 1, "Explicit syntax policy also applies to test targets")
    }

    func testOrdinaryCommentDoesNotDisableExplicitForceCastPolicy() async throws {
        let source = """
        class MyClass {
            func process(_ value: Any) {
                // Guaranteed: This value is always a String due to design invariant
                let result = value as! String
                print(result)
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: ForceCastRule(), source: source)

        XCTAssertEqual(violations.count, 1, "Only an explicit StrictSwift suppression may disable the rule")
        XCTAssertEqual(violations.first?.evidence, .advisory)
        XCTAssertEqual(violations.first?.context["documentationStatus"], "documented")
    }

    func testDetectsMultipleForceCasts() async throws {
        let source = """
        class MyClass {
            func process(_ value1: Any, _ value2: Any) {
                let result1 = value1 as! String
                let result2 = value2 as! Int
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: ForceCastRule(), source: source)

        XCTAssertEqual(violations.count, 2, "Should detect both force casts")
    }
}
