import XCTest
@testable import SwiftAssistCore

final class UnownedCaptureRuleTests: XCTestCase {

    func testDetectsUnownedWithoutJustification() async throws {
        let source = """
        class MyClass {
            func setup() {
                timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [unowned self] _ in
                    self.update()
                }
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: UnownedCaptureRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unowned-capture")
    }

    func testAllowsJustifiedUnowned() async throws {
        let source = """
        class MyClass {
            func setup() {
                // unowned safe: timer is short-lived and invalidated before dealloc
                timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [unowned self] _ in
                    self.update()
                }
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: UnownedCaptureRule(), source: source)

        XCTAssertEqual(violations.count, 0)
    }
}
