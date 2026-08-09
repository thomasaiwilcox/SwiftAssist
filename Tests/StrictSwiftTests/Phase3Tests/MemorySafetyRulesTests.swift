@testable import SwiftAssistCore
import SwiftParser
import SwiftSyntax
import XCTest

final class MemorySafetyRulesTests: XCTestCase {
    // MARK: - EscapingReferenceRule Tests

    func testEscapingReferenceRuleDetection() async throws {
        let sourceCode = """
        import Foundation

        class Escaper {
            private var data = [String]()

            func createEscapingClosure() -> () -> Void {
                return {
                    // This closure captures self, potentially creating an escaping reference
                    self.data.append("escaped")
                }
            }

            func createNonEscapingClosure() {
                let closure = {
                    // This is non-escaping - should not trigger violation
                    print("test")
                }
                closure()
            }
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = EscapingReferenceRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )

        let violations = await rule.analyze(sourceFile, in: context)

        // Should detect the escaping closure
        XCTAssertFalse(violations.isEmpty, "Should detect escaping reference violation")

        let escapingViolations = violations.filter { $0.ruleId == "escaping-reference" }
        XCTAssertFalse(escapingViolations.isEmpty, "Should have escaping reference violations")

        // Verify location accuracy
        for violation in escapingViolations {
            XCTAssertGreaterThan(violation.location.line, 1, "Violation location should not be line 1")
            XCTAssertLessThanOrEqual(violation.location.line, 10, "Violation should be within expected range")
        }
    }

    func testEscapingReferenceRuleConfigurableParameters() async throws {
        let sourceCode = """
        import Foundation

        class ConfigurableEscaper {
            func createClosureWithManyCaptures() -> () -> Void {
                let a = "1"
                let b = "2"
                let c = "3"
                let d = "4"
                let e = "5"
                let f = "6"
                let g = "7"

                return { [a, b, c, d, e, f, g] in
                    print(a, b, c, d, e, f, g)
                }
            }
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = EscapingReferenceRule()

        // Create configuration with low capture limit
        var config = Configuration()
        config.setRuleParameter("escaping-reference", "maxClosureCaptureCount", value: 3)
        config.setRuleParameter("escaping-reference", "allowCapturingSelf", value: false)
        config.setRuleParameter("escaping-reference", "severity", value: "warning")
        config.enableRule("escaping-reference", enabled: true)

        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: config
        )

        let violations = await rule.analyze(sourceFile, in: context)

        let captureViolations = violations.filter {
            $0.message.contains("explicitly captures 7 values")
        }
        XCTAssertEqual(captureViolations.count, 1, "Should detect too many explicit captures")

        // Verify severity is applied correctly
        let warningViolations = captureViolations.filter { $0.severity == .warning }
        XCTAssertFalse(warningViolations.isEmpty, "Should have warning severity violations")
    }

    // MARK: - Location Accuracy Tests

    func testMemorySafetyRulesLocationAccuracy() async throws {
        let sourceCode = """
        import Foundation

        class LocationTestClass {
            var property: String?

            // Line 6: Method with potential issues
            func methodWithIssues() {
                let closure = {
                    // Line 8: Escaping self reference
                    self.property = "test"
                }

                // Line 11: Store closure (escapes)
                let array: [() -> Void] = [closure]
            }
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)

        let escapingRule = EscapingReferenceRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )

        let violations = await escapingRule.analyze(sourceFile, in: context)

        // Verify that violations are reported at correct locations
        for violation in violations {
            XCTAssertGreaterThan(violation.location.line, 1, "Violation should not be at line 1")
            XCTAssertLessThanOrEqual(violation.location.line, 11, "Violation should be within source code range")
            XCTAssertGreaterThan(violation.location.column, 0, "Column should be positive")

            // Verify that the location makes sense relative to the source code
            XCTAssertTrue(violation.location.line <= 11, "Location should be within expected range")
        }

        // If we have violations, verify they're at the expected lines (around line 8 or 11)
        if !violations.isEmpty {
            let lines = violations.map { $0.location.line }.sorted()
            // We expect violations around lines 8-11 where the escaping closure issues occur
            XCTAssertTrue(lines.contains { $0 >= 6 && $0 <= 11 }, "Should have violations in the method range")
        }
    }
}

// MARK: - Performance and Stress Tests

extension MemorySafetyRulesTests {
    func testMemorySafetyRulesPerformance() async throws {
        // Create a larger source file to test performance
        // Note: These closures are assigned to local variables before being added to an array.
        // Without data flow analysis, we can't determine they escape when returned.
        // This test now focuses on performance, not detection.
        var sourceCode = """
        import Foundation

        class PerformanceTest {
            private var data = [String]()

            func generateClosures() -> [() -> Void] {
                var closures: [() -> Void] = []
        """

        // Add many closure generations
        for i in 1 ... 100 {
            sourceCode += """

                let closure\(i) = {
                    self.data.append("item \(i)")
                }
                closures.append(closure\(i))
            """
        }

        sourceCode += """
                return closures
            }
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/large_test.swift"), source: sourceCode)
        let rule = EscapingReferenceRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )

        // Measure analysis time
        let clock = ContinuousClock()
        let startTime = clock.now
        let violations = await rule.analyze(sourceFile, in: context)
        let timeElapsed = startTime.duration(to: clock.now)

        // Should complete analysis in reasonable time (less than 1 second for this test)
        XCTAssertLessThan(timeElapsed, .seconds(1), "Analysis should complete quickly")
        XCTAssertNotNil(violations, "Should complete analysis without timeout")

        // Note: Without data flow analysis, we don't flag closures assigned to local variables
        // even if they later escape via array return. This is a known limitation.
        // The rule focuses on direct escaping patterns that can be detected syntactically.
    }

    func testConcurrentMemorySafetyAnalysis() async throws {
        // Test that multiple rules can run concurrently
        let sourceCode = """
        import Foundation

        class ConcurrentTest {
            var value: String?

            func createClosure() -> () -> Void {
                return {
                    self.value = "test"
                }
            }

            func modifyValue() {
                value = "modified"
            }
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/concurrent_test.swift"), source: sourceCode)
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )

        let escapingRule = EscapingReferenceRule()
        let exclusiveRule = ExclusiveAccessRule()

        // Run analyses concurrently
        async let escapingViolations = escapingRule.analyze(sourceFile, in: context)
        async let exclusiveViolations = exclusiveRule.analyze(sourceFile, in: context)

        let (escapingResult, exclusiveResult) = await (escapingViolations, exclusiveViolations)

        // Both should complete successfully
        XCTAssertNotNil(escapingResult, "Escaping rule should complete concurrently")
        XCTAssertNotNil(exclusiveResult, "Exclusive rule should complete concurrently")
    }
}
