import Foundation
import XCTest
@testable import SwiftAssistCore

final class GlobalStateRuleLexicalLeadTests: XCTestCase {
    func testMutableFileAndTypeStateProduceAdvisoryLexicalLeads() async {
        let violations = await analyze("""
        var globalCounter = 0

        final class Configuration {
            static var shared: Configuration?
            public static var environment = "development"
            private static var internalState = ""
            static let maximumRetries = 3
        }

        extension String {
            static var sharedFormatter = DateFormatter()
        }
        """)

        assertAdvisoryLexicalLeads(violations)
        XCTAssertEqual(
            Set(violations.map(\.message)),
            [
                "Global mutable variable 'globalCounter' at file scope",
                "Static/class mutable variable 'shared' is shared mutable state",
                "Static/class mutable variable 'environment' is shared mutable state",
                "Static/class mutable variable 'sharedFormatter' is shared mutable state",
            ]
        )
    }

    func testKnownSingletonAccessesProduceAdvisoryLexicalLeads() async {
        let violations = await analyze("""
        func useSharedServices() {
            _ = UserDefaults.standard
            _ = NotificationCenter.default
            _ = URLSession.shared
            _ = URLCache.shared
            _ = HTTPCookieStorage.shared
            _ = UIApplication.shared
            _ = NSApplication.shared
        }
        """)

        assertAdvisoryLexicalLeads(violations)
        XCTAssertEqual(
            Set(violations.map(\.message)),
            [
                "Access to global singleton 'UserDefaults.standard'",
                "Access to global singleton 'NotificationCenter.default'",
                "Access to global singleton 'URLSession.shared'",
                "Access to global singleton 'URLCache.shared'",
                "Access to global singleton 'HTTPCookieStorage.shared'",
                "Access to global singleton 'UIApplication.shared'",
                "Access to global singleton 'NSApplication.shared'",
            ]
        )
    }

    func testConstantsAndPrivateStaticStateProduceNoLexicalLead() async {
        let violations = await analyze("""
        let appVersion = "1.0.0"

        final class Configuration {
            static let maximumRetries = 3
            private static var debugMode = false
            fileprivate static var cachedValues: [String] = []
        }
        """)

        XCTAssertTrue(violations.isEmpty, "Immutable and private state produced leads: \(violations)")
    }

    func testLocalVariablesProduceNoLexicalLead() async {
        let violations = await analyze("""
        func process(_ value: Int?) -> Int {
            var result = 0
            guard var value else { return result }
            value += 1
            result = value
            return result
        }
        """)

        XCTAssertTrue(violations.isEmpty, "Local variables produced leads: \(violations)")
    }

    func testLexicalLeadReportsDeclarationLocation() async throws {
        let violations = await analyze("""
        import Foundation

        var globalState = 0
        """)
        let violation = try XCTUnwrap(violations.first)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violation.location.line, 3)
        XCTAssertEqual(violation.location.file.lastPathComponent, "GlobalStateRuleTests.swift")
        assertAdvisoryLexicalLeads(violations)
    }

    private func analyze(_ source: String) async -> [Violation] {
        let file = SourceFile(
            url: URL(fileURLWithPath: "/virtual/GlobalStateRuleTests.swift"),
            source: source
        )
        let context = AnalysisContext(
            sourceFiles: [file],
            workspace: file.url.deletingLastPathComponent(),
            configuration: .default
        )
        return await GlobalStateRule().analyze(file, in: context)
    }

    private func assertAdvisoryLexicalLeads(
        _ violations: [Violation],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(violations.isEmpty, file: file, line: line)
        for violation in violations {
            XCTAssertEqual(violation.ruleId, "global-state", file: file, line: line)
            XCTAssertEqual(violation.category, .architecture, file: file, line: line)
            XCTAssertEqual(violation.severity, .warning, file: file, line: line)
            XCTAssertEqual(violation.evidence, .advisory, file: file, line: line)
            XCTAssertEqual(violation.provenance, .syntax, file: file, line: line)
            XCTAssertFalse(violation.gateable, file: file, line: line)
        }
    }
}
