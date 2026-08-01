import Foundation
import XCTest
@testable import PluginConsumer

final class PluginConsumerTests: XCTestCase {
    func testValueIsConstructed() {
        _ = Date()
        XCTAssertEqual(PluginConsumerValue(value: 42).value, 42)
    }
}
