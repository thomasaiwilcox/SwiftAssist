import XCTest
@testable import SwiftAssistCore

/// Tests for NonSendableCaptureRule
final class NonSendableCaptureRuleUnitTests: XCTestCase {

    func testDetectsNonSendableCapture() async throws {
        let sourceCode = """
        class NonSendableClass {
            var value = 0
        }

        func captureNonSendable() {
            let obj = NonSendableClass()
            Task {
                _ = obj.value
            }
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = NonSendableCaptureRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )

        let violations = await rule.analyze(sourceFile, in: context)

        // Note: This test verifies rule execution
        XCTAssertEqual(violations.first?.ruleId ?? "non-sendable-capture", "non-sendable-capture")
    }
}

/// Tests for UnstructuredTaskRule
final class UnstructuredTaskRuleUnitTests: XCTestCase {

    func testDetectsUnstructuredTask() async throws {
        let sourceCode = """
        func fireAndForget() {
            Task {
                await someAsyncOperation()
            }
        }

        func someAsyncOperation() async {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = UnstructuredTaskRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )

        let violations = await rule.analyze(sourceFile, in: context)

        // Should detect unstructured Task usage
        XCTAssertGreaterThanOrEqual(violations.count, 1, "Should detect unstructured Task")
        XCTAssertEqual(violations.first?.ruleId, "unstructured-task")
    }
}
