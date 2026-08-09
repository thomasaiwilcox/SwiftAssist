import XCTest
@testable import SwiftAssistCore
import SwiftSyntax

final class UnsafeDocumentationDebugTests: XCTestCase {

    func testDebugTrivia() async throws {
        let source = """
        func example() {
            let value: Any = "hello"
            let result = value as! String
        }
        """

        let violations = try await analyzeTemporarySource(with: UnsafeDocumentationRule(), source: source)

        print("\n=== Rule Analysis Result ===")
        print("Violations count: \(violations.count)")
        for (i, v) in violations.enumerated() {
            print("Violation \(i): \(v.message)")
        }
    }
}
