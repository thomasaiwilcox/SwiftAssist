import XCTest
@testable import SwiftAssistCore

final class DynamicCastRuleTests: XCTestCase {

    func testFrequentDynamicCasts() async throws {
        let source = """
        func process(_ items: [Any]) {
            for item in items {
                if let str = item as? String {
                    print(str)
                }
                if let num = item as? Int {
                    print(num)
                }
                if let dict = item as? [String: Any] {
                    print(dict)
                }
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: DynamicCastRule(), source: source)

        XCTAssertEqual(violations.count, 1, "One dispatch cluster should produce one finding")
        XCTAssertEqual(violations.first?.ruleId, "dynamic-cast")
        XCTAssertEqual(violations.first?.context["operation_count"], "3")
        XCTAssertEqual(violations.first?.context["operation_kinds"], "as?")
    }

    func testSingleCastIsAllowed() async throws {
        let source = """
        func getValue(_ value: Any) -> String? {
            return value as? String
        }
        """

        let violations = try await analyzeTemporarySource(with: DynamicCastRule(), source: source)

        XCTAssertEqual(violations.count, 0)
    }

    func testCastsInSeparateScopesDoNotFormACluster() async throws {
        let source = """
        func string(from value: Any) -> String? { value as? String }
        func integer(from value: Any) -> Int? { value as? Int }
        func boolean(from value: Any) -> Bool? { value as? Bool }
        """

        let violations = try await analyzeTemporarySource(with: DynamicCastRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testDifferentSubjectsInOneScopeDoNotFormACluster() async throws {
        let source = """
        func decode(_ first: Any, _ second: Any, _ third: Any) {
            _ = first as? String
            _ = second as? Int
            _ = third as? Bool
        }
        """

        let violations = try await analyzeTemporarySource(with: DynamicCastRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testTypeChecksAndCastsOnSameSubjectFormOneCluster() async throws {
        let source = """
        func classify(_ value: Any) {
            _ = value is String
            _ = value as? Int
            _ = value is Bool
        }
        """

        let violations = try await analyzeTemporarySource(with: DynamicCastRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.context["operation_count"], "3")
        XCTAssertEqual(violations.first?.context["operation_kinds"], "as?,is")
    }

    func testForcedCastsOnSameSubjectFormOneCluster() async throws {
        let source = """
        protocol Animal {}
        struct Cat: Animal {}
        struct Dog: Animal {}
        struct Bird: Animal {}
        func assumeKinds(_ value: any Animal) {
            _ = value as! Cat
            _ = value as! Dog
            _ = value as! Bird
        }
        """

        let violations = try await analyzeTemporarySource(with: DynamicCastRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.context["operation_kinds"], "as!")
    }
}
