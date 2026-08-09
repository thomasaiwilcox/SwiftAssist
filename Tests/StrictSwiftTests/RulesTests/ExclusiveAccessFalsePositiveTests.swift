@testable import SwiftAssistCore
import XCTest

final class ExclusiveAccessRuleTests: XCTestCase {
    func testDirectInvocationAbstainsFromConcurrencyAndAliasingGuesses() async throws {
        let source = """
        final class SharedState {
            static var value = 0

            func updateFromClosures() {
                DispatchQueue.global().async {
                    Self.value += 1
                }
                DispatchQueue.global().async {
                    Self.value += 2
                }
            }
        }

        func useTwo(_ first: inout Int, _ second: inout Int) {}

        func aliasInOut() {
            var value = 0
            useTwo(&value, &value)
        }
        """
        let (root, sourceFile) = try makeTemporarySourceFixture(source: source)
        defer { removeTemporarySourceFixture(at: root) }

        let findings = await ExclusiveAccessRule().analyze(
            sourceFile,
            in: AnalysisContext(configuration: .default, projectRoot: root)
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testRuleRequiresCompilerEvidenceAndHasNoHeuristicOptions() {
        let descriptor = ExclusiveAccessRule().descriptor

        XCTAssertEqual(descriptor.provenance, .compiler)
        XCTAssertEqual(descriptor.requiredCapabilities, [.compiler])
        XCTAssertTrue(descriptor.gateable)
        XCTAssertTrue(descriptor.options.isEmpty)
        XCTAssertTrue(
            SwiftPMCompilerDiagnosticExporter.supportedRuleIds.contains("exclusive-access"),
            "Successful SIL replay should provide compiler-proven negative coverage"
        )
    }
}
