import XCTest
import StrictSwiftCore

final class CompatibilityModuleTests: XCTestCase {
    func testLegacyModuleReexportsSwiftAssistCore() {
        XCTAssertEqual(SwiftAssistVersion.current, "3.0.0")
        XCTAssertEqual(TransformationPlan.currentSchema, 2)
    }
}
