import XCTest
@testable import SwiftAssistCore

final class TaskDetachedRuleTests: XCTestCase {

    func testTaskDetachedWithoutJustification() async throws {
        let source = """
        func fetchData() async {
            Task.detached {
                await performWork()
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: TaskDetachedRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "task-detached")
        XCTAssertTrue(violations.first?.message.contains("Task.detached") ?? false)
    }

    func testTaskDetachedWithJustification() async throws {
        let source = """
        func fetchData() async {
            // Task.detached is necessary here for background processing
            Task.detached {
                await performWork()
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: TaskDetachedRule(), source: source)

        XCTAssertEqual(violations.count, 0)
    }

    func testRegularTaskIsAllowed() async throws {
        let source = """
        func fetchData() async {
            Task {
                await performWork()
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: TaskDetachedRule(), source: source)

        XCTAssertEqual(violations.count, 0)
    }
}
