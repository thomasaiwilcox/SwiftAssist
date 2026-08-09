import XCTest
@testable import SwiftAssistCore

final class ConsolidatedAnnotationAwareAllocationTests: XCTestCase {

    func testDetectsAllocationInPerformanceCriticalCode() async throws {
        let source = """
        @PerformanceCritical
        func processItems() {
            for _ in 0..<3 {
                blackHole([1])
                blackHole([2])
            }
        }
        """

        let violations = try await analyzeTemporarySource(
            with: RepeatedAllocationRule(),
            source: source
        )

        let annotationAwareFindings = violations.filter {
            $0.message.contains("stricter threshold in @PerformanceCritical/@HotPath code")
        }
        XCTAssertFalse(annotationAwareFindings.isEmpty)
        XCTAssertTrue(annotationAwareFindings.allSatisfy { $0.ruleId == "repeated-allocation" })
    }

    func testIgnoresAllocationOutsideAnnotatedCode() async throws {
        let source = """
        func regularFunction() {
            for _ in 0..<3 {
                blackHole([1])
                blackHole([2])
            }
        }
        """

        let violations = try await analyzeTemporarySource(
            with: RepeatedAllocationRule(),
            source: source
        )

        XCTAssertFalse(violations.contains {
            $0.message.contains("stricter threshold in @PerformanceCritical/@HotPath code")
        })
    }
}
