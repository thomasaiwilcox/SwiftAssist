@testable import SwiftAssistCore
import XCTest

final class TryOptionalUsageRuleTests: XCTestCase {
    func testDetectsUnusedTryOptional() async throws {
        let source = """
        func fetchData() {
            try? saveToDatabase()  // Result unused
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "try-optional-usage")
    }

    func testAllowsUsedTryOptional() async throws {
        let source = """
        func fetchData() {
            let result = try? saveToDatabase()  // Result used
            guard result != nil else { return }
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertEqual(violations.count, 0)
    }

    func testAllowsTryOptionalAsImplicitFunctionReturn() async throws {
        let source = """
        func readManifest() -> String? {
            try? String(contentsOfFile: "/tmp/manifest", encoding: .utf8)
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAllowsTryOptionalAsImplicitClosureReturn() async throws {
        let source = """
        let readManifest = { () -> String? in
            try? String(contentsOfFile: "/tmp/manifest", encoding: .utf8)
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAllowsTryOptionalAsInferredClosureReturn() async throws {
        let source = """
        let readManifest = {
            try? String(contentsOfFile: "/tmp/manifest", encoding: .utf8)
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testRejectsDiscardedTryOptionalInContextualVoidClosure() async throws {
        let source = """
        let cleanup: () -> Void = {
            try? saveToDatabase()
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertEqual(violations.count, 1)
    }

    func testAllowsProvenTemporaryRemovalInDefer() async throws {
        let source = """
        func run() {
            let temporary = FileManager.default.temporaryDirectory
                .appendingPathComponent("fixture")
            defer { try? FileManager.default.removeItem(at: temporary) }
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAllowsProvenTemporaryRemovalInCleanupFunction() async throws {
        let source = """
        func cleanup() {
            let temporary = FileManager.default.temporaryDirectory
                .appendingPathComponent("fixture")
            try? FileManager.default.removeItem(at: temporary)
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testRejectsUnknownRemovalEvenInDefer() async throws {
        let source = """
        func run(path: URL) {
            defer { try? FileManager.default.removeItem(at: path) }
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertEqual(violations.count, 1)
    }

    func testRejectsAuthoritativeOperationInDefer() async throws {
        let source = """
        func run() {
            defer { try? saveToDatabase() }
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertEqual(violations.count, 1)
    }

    func testDetectsExplicitDiscardAssignment() async throws {
        let source = """
        func run() {
            _ = try? saveToDatabase()
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertEqual(violations.count, 1)
    }

    func testAllowsDocumentedBestEffortDiscard() async throws {
        let source = """
        func emitDiagnostic() {
            // best-effort: diagnostics must not replace the primary failure
            try? writeDiagnostic()
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testBestEffortMarkerRequiresReason() async throws {
        let source = """
        func emitDiagnostic() {
            // best-effort
            try? firstDiagnostic()

            // best-effort:
            try? secondDiagnostic()

            // This diagnostic is intentionally optional.
            try? thirdDiagnostic()
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        XCTAssertEqual(violations.count, 3)
    }

    func testFindingIncludesExactCallPathAndMatchedConstruct() async throws {
        let source = """
        func save() {
            try? storage.commit()
        }
        """

        let violations = try await analyzeTemporarySource(with: TryOptionalUsageRule(), source: source)

        let violation = try XCTUnwrap(violations.first)
        XCTAssertEqual(violation.supportingContext["callPath"], "storage.commit")
        XCTAssertEqual(violation.matchedConstruct, "try? storage.commit()")
    }

    func testUsesConfiguredSeverity() async throws {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "try-optional-usage": RuleSpecificConfiguration(
                        ruleId: "try-optional-usage",
                        severity: .info
                    ),
                ]
            )
        )
        let violations = try await analyzeTemporarySource(
            with: TryOptionalUsageRule(),
            source: "func save() { try? storage.commit() }",
            configuration: configuration
        )

        XCTAssertEqual(violations.map(\.severity), [.info])
    }
}
