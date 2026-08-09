@testable import SwiftAssistCore
import XCTest

final class MainThreadUIRuleLexicalLeadTests: XCTestCase {
    func testDetectsUIAccessFromBackground() async throws {
        let source = """
        import UIKit

        func loadData() {
            DispatchQueue.global().async {
                let label = UILabel()
                label.text = "Loading..."  // UI mutation from background
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: MainThreadUIRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "main-thread-ui")
        XCTAssertEqual(violations.first?.evidence, .advisory)
        XCTAssertEqual(violations.first?.provenance, .syntax)
        XCTAssertEqual(violations.first?.gateable, false)
    }

    func testAllowsMainActorUI() async throws {
        let source = """
        import UIKit

        @MainActor
        func updateUI() {
            let label = UILabel()
            label.text = "Updated"  // Safe - in @MainActor context
        }
        """

        let violations = try await analyzeTemporarySource(with: MainThreadUIRule(), source: source)

        XCTAssertEqual(violations.count, 0)
    }
}
