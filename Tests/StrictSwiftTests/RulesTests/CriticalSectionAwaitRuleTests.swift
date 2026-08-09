import XCTest
@testable import SwiftAssistCore

final class CriticalSectionAwaitRuleTests: XCTestCase {
    func testDirectRuleInvocationDoesNotPromoteNameBasedGuess() async throws {
        let source = """
        final class Counter {
            func update() async {
                lock.lock()
                await refresh()
                lock.unlock()
            }
        }
        """
        let (root, sourceFile) = try makeTemporarySourceFixture(source: source)
        defer { removeTemporarySourceFixture(at: root) }

        let findings = await CriticalSectionAwaitRule().analyze(
            sourceFile,
            in: AnalysisContext(configuration: .default, projectRoot: root)
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testRuleRequiresCompilerEvidence() {
        let descriptor = CriticalSectionAwaitRule().descriptor

        XCTAssertEqual(descriptor.provenance, .compiler)
        XCTAssertEqual(descriptor.requiredCapabilities, [.compiler])
        XCTAssertTrue(descriptor.gateable)
    }
}
