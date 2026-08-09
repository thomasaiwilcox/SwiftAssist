import XCTest
@testable import SwiftAssistCore

final class NonSendableCaptureRuleTests: XCTestCase {

    func testNonSendableCaptureRuleDetectsTaskCapture() async throws {
        // Create test source with Task capturing non-Sendable type
        let source = """
        import Foundation

        class ViewController: UIViewController {
            func processAsync() {
                Task {
                    self.updateView() // Potential non-Sendable capture
                }
            }

            func updateView() {
                // Update UI
            }
        }
        """

        let violations = try await analyze(source)
        try assertFirstViolation(violations, messageContains: "UIView")
    }

    func testNonSendableCaptureRuleIgnoresSendableTypes() async throws {
        // Create test source with Task capturing Sendable types (should not trigger)
        let source = """
        import Foundation

        struct SendableData: Sendable {
            let value: Int
            let message: String
        }

        func processSendable() {
            let data = SendableData(value: 42, message: "test")
            Task {
                processData(data) // Sendable capture, should not trigger
            }
        }

        func processData(_ data: SendableData) {
            print("Processing: \\(data.value)")
        }
        """

        let violations = try await analyze(source)

        // Verify no violations (Sendable types should be safe)
        XCTAssertEqual(violations.count, 0)
    }

    func testNonSendableCaptureRuleDetectsDispatchQueueCapture() async throws {
        // Create test source with DispatchQueue capturing non-Sendable types
        let source = """
        import Foundation

        class DataManager {
            let mutableArray = NSMutableArray()

            func processOnBackground() {
                DispatchQueue.global().async {
                    self.mutableArray.add("value") // Non-Sendable capture
                }
            }
        }
        """

        let violations = try await analyze(source)
        try assertFirstViolation(violations, messageContains: "non-Sendable")
    }

    func testNonSendableCaptureRuleDifferentContexts() async throws {
        // Create test source with various async contexts
        let source = """
        import Foundation

        class UIComponent: UIView {
            let dataStore = NSMutableDictionary()

            func taskExample() {
                Task {
                    self.dataStore.setObject("test", forKey: "key")
                }
            }

            func asyncFunctionExample() async {
                Task {
                    self.updateLayer() // UIView is non-Sendable
                }
            }

            func dispatchExample() {
                DispatchQueue.main.async {
                    self.setNeedsDisplay() // UIView method
                }
            }

            func updateLayer() {
                // Update layer
            }
        }
        """

        let violations = try await analyze(source)

        // Should detect multiple non-Sendable captures
        XCTAssertGreaterThan(violations.count, 0)

        // All violations should be non-Sendable capture violations
        for violation in violations {
            XCTAssertEqual(violation.ruleId, "non-sendable-capture")
            XCTAssertEqual(violation.category, .concurrency)
            XCTAssertEqual(violation.severity, .error)
            XCTAssertTrue(violation.message.contains("non-Sendable"))
        }
    }

    func testNonSendableCaptureRuleLocationAccuracy() async throws {
        // Create test source with specific line numbers
        let source = """
        class TestClass: NSObject {
            func method() {
                Task {
                    self.doSomething() // Should be detected
                }
            }

            func doSomething() {
                // Implementation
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

    func testNonSendableCaptureRuleMultipleNonSendableTypes() async throws {
        // Create test source with multiple non-Sendable types
        let source = """
        import Foundation

        class ComplexClass {
            let array = NSMutableArray()
            let dictionary = NSMutableDictionary()
            let timer = Timer()

            func processMultiple() {
                Task {
                    self.array.add("item")
                    self.dictionary.setObject("value", forKey: "key")
                    self.timer.invalidate()
                }
            }
        }
        """

        let violations = try await analyze(source)

        // Should detect multiple non-Sendable types
        XCTAssertGreaterThan(violations.count, 0)

        // All violations should have correct properties
        for violation in violations {
            XCTAssertEqual(violation.ruleId, "non-sendable-capture")
            XCTAssertEqual(violation.category, .concurrency)
            XCTAssertEqual(violation.severity, .error)
        }
    }

    func testNonSendableCaptureRuleSeverity() async throws {
        // Verify that non-Sendable captures are errors
        let source = """
        class UnsafeClass: NSObject {
            func method() {
                Task {
                    self.performAction()
                }
            }

            func performAction() {
                // Action
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertGreaterThan(violations.count, 0)
        for violation in violations {
            XCTAssertEqual(violation.severity, .error)
        }
    }

    private func analyze(_ source: String) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: NonSendableCaptureRule(),
            source: source,
            configuration: .default
        )
    }

    private func assertFirstViolation(
        _ violations: [Violation],
        messageContains expectedMessage: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let violation = try XCTUnwrap(violations.first, file: file, line: line)
        XCTAssertEqual(violation.ruleId, "non-sendable-capture", file: file, line: line)
        XCTAssertEqual(violation.category, .concurrency, file: file, line: line)
        XCTAssertEqual(violation.severity, .error, file: file, line: line)
        XCTAssertTrue(violation.message.contains(expectedMessage), file: file, line: line)
    }
}
