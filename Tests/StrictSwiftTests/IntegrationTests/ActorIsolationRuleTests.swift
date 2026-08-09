import Foundation
import XCTest
@testable import SwiftAssistCore

final class ActorIsolationRuleLexicalLeadTests: XCTestCase {
    func testRiskyAPIsInsideActorProduceAdvisoryLexicalLeads() async {
        let violations = await analyze("""
        import Foundation

        actor DataProcessor {
            func processData() {
                DispatchQueue.main.async {
                    print("Processing")
                }
                NotificationCenter.default.post(name: .notification, object: nil)
            }
        }
        """)

        assertAdvisoryLexicalLeads(violations)
        XCTAssertTrue(violations.contains { $0.message.contains("'DispatchQueue'") })
        XCTAssertTrue(violations.contains { $0.message.contains("'NotificationCenter'") })
    }

    func testRiskyAPIsInsideMainActorProduceAdvisoryLexicalLeads() async {
        let violations = await analyze("""
        import Foundation

        @MainActor
        final class ViewModel {
            func updateUI() {
                DispatchQueue.global().async {
                    self.backgroundWork()
                }
            }

            func backgroundWork() {}

            func persist() {
                UserDefaults.standard.set("value", forKey: "key")
            }
        }
        """)

        assertAdvisoryLexicalLeads(violations)
        XCTAssertTrue(violations.contains { $0.message.contains("'DispatchQueue'") })
        XCTAssertTrue(violations.contains { $0.message.contains("'UserDefaults'") })
    }

    func testMainActorIsolationDoesNotLeakToFollowingDeclarations() async {
        let violations = await analyze("""
        @MainActor
        func updateUI() {}

        func performBackgroundWork() {
            Task.detached {
                print("background")
            }
        }
        """)

        XCTAssertTrue(
            violations.isEmpty,
            "A declaration following @MainActor must not inherit its isolation: \(violations)"
        )
    }

    func testUncheckedSendableRequiresExplicitSafetyJustification() async {
        let violations = await analyze("""
        final class MissingRationale:
            // This type is used across tasks.
            @unchecked Sendable {}

        // SAFETY: Instances are immutable after initialization.
        final class DocumentedConformance: @unchecked Sendable {}
        """)
        let undocumented = violations.filter {
            $0.message.contains("@unchecked Sendable conformance")
        }

        XCTAssertEqual(undocumented.count, 1)
        XCTAssertEqual(undocumented.first?.location.line, 3)
        assertAdvisoryLexicalLeads(undocumented)
    }

    func testNonisolatedActorStateAccessProducesAdvisoryLexicalLead() async {
        let violations = await analyze("""
        actor DataManager {
            var data: [String] = []

            nonisolated func riskyBypass() {
                _ = self.data
            }
        }
        """)
        let nonisolated = violations.filter { $0.message.contains("nonisolated") }

        XCTAssertEqual(nonisolated.count, 1)
        XCTAssertTrue(nonisolated[0].message.contains("riskyBypass"))
        assertAdvisoryLexicalLeads(nonisolated)
    }

    func testProperActorUsageProducesNoLexicalLead() async {
        let violations = await analyze("""
        actor SafeStore {
            private var data: [String] = []

            func addItem(_ item: String) {
                data.append(item)
            }

            func items() -> [String] {
                data
            }
        }

        @MainActor
        final class SafeViewModel {
            func updateUI() {
                print("Updating UI")
            }
        }
        """)

        XCTAssertTrue(violations.isEmpty, "Safe actor code produced leads: \(violations)")
    }

    func testLexicalLeadReportsMatchedSourceLocation() async throws {
        let violations = await analyze("""
        actor TestActor {
            func risky() {
                DispatchQueue.main.async {}
            }
        }
        """)
        let violation = try XCTUnwrap(violations.first)

        XCTAssertEqual(violation.location.line, 3)
        XCTAssertEqual(violation.location.file.lastPathComponent, "ActorIsolationRuleTests.swift")
        assertAdvisoryLexicalLeads(violations)
    }

    private func analyze(_ source: String) async -> [Violation] {
        let file = SourceFile(
            url: URL(fileURLWithPath: "/virtual/ActorIsolationRuleTests.swift"),
            source: source
        )
        let context = AnalysisContext(
            sourceFiles: [file],
            workspace: file.url.deletingLastPathComponent(),
            configuration: .default
        )
        return await ActorIsolationRule().analyze(file, in: context)
    }

    private func assertAdvisoryLexicalLeads(
        _ violations: [Violation],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(violations.isEmpty, file: file, line: line)
        for violation in violations {
            XCTAssertEqual(violation.ruleId, "actor-isolation", file: file, line: line)
            XCTAssertEqual(violation.category, .concurrency, file: file, line: line)
            XCTAssertEqual(violation.severity, .warning, file: file, line: line)
            XCTAssertEqual(violation.evidence, .advisory, file: file, line: line)
            XCTAssertEqual(violation.provenance, .syntax, file: file, line: line)
            XCTAssertFalse(violation.gateable, file: file, line: line)
        }
    }
}
