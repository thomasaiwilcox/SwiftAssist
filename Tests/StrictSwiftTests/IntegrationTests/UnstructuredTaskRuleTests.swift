import XCTest
@testable import SwiftAssistCore

final class UnstructuredTaskRuleTests: XCTestCase {

    func testUnstructuredTaskRuleDetectsBasicTask() async throws {
        // Create test source with unstructured Task
        let source = """
        import Foundation

        func processAsync() {
            Task {
                print("Background work")
                await someAsyncWork()
            }
        }

        func someAsyncWork() async {
            // async work
        }
        """

        let violations = try await analyze(source)
        try assertFirstViolation(violations)
    }

    func testUnstructuredTaskRuleIgnoresStructuredConcurrency() async throws {
        // Create test source with structured concurrency
        let source = """
        import Foundation

        func processStructured() async {
            // TaskGroup - structured concurrency
            await withTaskGroup(of: Int.self) { group in
                group.addTask {
                    await computeValue()
                }
                group.addTask {
                    await computeAnotherValue()
                }
            }

            // async let - structured concurrency
            async let value1 = computeValue()
            async let value2 = computeAnotherValue()
            let result = await (value1, value2)
        }

        func computeValue() async -> Int { return 42 }
        func computeAnotherValue() async -> Int { return 24 }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testUnstructuredTaskRuleDetectsTaskInLoop() async throws {
        // Create test source with unstructured Tasks in loop
        let source = """
        import Foundation

        func processItems(_ items: [String]) {
            for item in items {
                Task {
                    await processItem(item)
                }
            }
        }

        func processItem(_ item: String) async {
            // Process item
        }
        """

        let violations = try await analyze(source)
        try assertFirstViolation(violations)
    }

    func testUnstructuredTaskRuleDifferentContexts() async throws {
        // Create test source with various unstructured Task contexts
        let source = """
        import Foundation

        class DataManager {
            var tasks: [Task<Void, Never>] = []

            func startWork() {
                // Unstructured task without proper management
                Task {
                    await loadData()
                }

                // Another unstructured task
                Task { @MainActor in
                    updateUI()
                }
            }

            func badLoopExample() {
                let items = [1, 2, 3]
                for item in items {
                    Task {
                        await processItem(item)
                    }
                }
            }

            func loadData() async {
                // Load data
            }

            func updateUI() {
                // Update UI
            }

            func processItem(_ item: Int) async {
                // Process item
            }
        }
        """

        let violations = try await analyze(source)

        // Should detect multiple unstructured tasks
        XCTAssertGreaterThan(violations.count, 0)

        // All violations should be unstructured task violations
        for violation in violations {
            XCTAssertEqual(violation.ruleId, "unstructured-task")
            XCTAssertEqual(violation.category, .concurrency)
            XCTAssertEqual(violation.severity, .warning)
            XCTAssertTrue(violation.message.contains("Unstructured Task"))
        }
    }

    func testUnstructuredTaskRuleIgnoresExplicitDetached() async throws {
        // Create test source with explicit detached task (should not trigger as it's intentional)
        let source = """
        import Foundation

        func startDetachedWork() {
            Task.detached {
                await longRunningBackgroundTask()
            }
        }

        func longRunningBackgroundTask() async {
            // Long running work
        }
        """

        let violations = try await analyze(source)

        // Verify no violations (Task.detached is explicit and intentional)
        XCTAssertEqual(violations.count, 0)
    }

    func testUnstructuredTaskRuleLocationAccuracy() async throws {
        // Create test source with specific line numbers
        let source = """
        func test() {
            Task {
                print("work")
            }
        }
        """

        let violations = try await analyze(source)

        // Verify location
        XCTAssertGreaterThan(violations.count, 0)
        let violation = violations[0]
        XCTAssertGreaterThan(violation.location.line, 0)
        XCTAssertTrue(violation.location.file.lastPathComponent.contains("test.swift"))
    }

    func testUnstructuredTaskRuleSeverity() async throws {
        // Verify that unstructured tasks are warnings, not errors
        let source = """
        func method() {
            Task {
                await work()
            }
        }

        func work() async {
            // work
        }
        """

        let violations = try await analyze(source)

        XCTAssertGreaterThan(violations.count, 0)
        for violation in violations {
            XCTAssertEqual(violation.severity, .warning)
        }
    }

    func testUnstructuredTaskRuleIgnoresAwaitTask() async throws {
        // Create test source with await Task (should not trigger as it's awaited)
        let source = """
        import Foundation

        func processWithAwait() async {
            await Task {
                return await computeValue()
            }.value
        }

        func computeValue() async -> Int {
            return 42
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testUnstructuredTaskRuleIgnoresBoundTaskHandle() async throws {
        let source = """
        func startTimeout() {
            let timeoutTask = Task {
                await waitForTimeout()
            }
            install(timeoutTask)
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    private func analyze(_ source: String) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: UnstructuredTaskRule(),
            source: source,
            configuration: .default
        )
    }

    private func assertFirstViolation(
        _ violations: [Violation],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let violation = try XCTUnwrap(violations.first, file: file, line: line)
        XCTAssertEqual(violation.ruleId, "unstructured-task", file: file, line: line)
        XCTAssertEqual(violation.category, .concurrency, file: file, line: line)
        XCTAssertEqual(violation.severity, .warning, file: file, line: line)
        XCTAssertTrue(violation.message.contains("Unstructured Task"), file: file, line: line)
    }
}
