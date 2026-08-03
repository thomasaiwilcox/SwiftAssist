import Foundation
import XCTest
@testable import SwiftAssistCore

final class FireAndForgetTaskRuleTests: XCTestCase {
    func testRegistryDoesNotAdvertiseDiscardingTheHandleAsAFix() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "fire-and-forget-task")
        )

        XCTAssertEqual(descriptor.fixPolicy, .none)
    }

    func testReportsBareTaskWithoutOfferingSemanticNoOpFix() async throws {
        let findings = try await analyze("""
        func trigger() {
            Task {
                try await performWork()
            }
        }
        """)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertTrue(finding.message.contains("immediately discarded"))
        XCTAssertTrue(finding.structuredFixes.isEmpty)
    }

    func testReportsDetachedAndExplicitlyDiscardedTaskHandles() async throws {
        let findings = try await analyze("""
        func trigger() {
            Task.detached { await refresh() }
            _ = Task { await refresh() }
            let _ = Task { await refresh() }
        }
        """)

        XCTAssertEqual(findings.count, 3)
    }

    func testDoesNotReportOwnedTaskHandles() async throws {
        let findings = try await analyze("""
        final class Controller {
            var refreshTask: Task<Void, Never>?

            func trigger() {
                let localTask = Task { await refresh() }
                refreshTask = Task { await refresh() }
                consume(Task { await refresh() })
                _ = localTask
            }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotReportAwaitedOrReturnedTaskHandles() async throws {
        let findings = try await analyze("""
        func refreshNow() async {
            await Task { await refresh() }.value
        }

        func makeRefreshTask() -> Task<Void, Never> {
            return Task { await refresh() }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testMatchesOnlyStandardTaskConstructors() async throws {
        let findings = try await analyze("""
        enum MyTask {
            static func detached(operation: () -> Void) {}
        }

        func trigger() {
            MyTask.detached { refresh() }
            Task.init { await refresh() }
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertTrue(findings[0].matchedConstruct?.hasPrefix("Task.init") == true)
    }

    func testRequiresExplicitFireAndForgetReason() async throws {
        let findings = try await analyze("""
        func trigger() {
            // This background task is intentional.
            Task { await refresh() }

            // fire-and-forget
            Task { await refresh() }

            // fire-and-forget: best-effort telemetry only
            Task { await emitTelemetry() }
        }
        """)

        XCTAssertEqual(findings.count, 2)
    }

    func testDoesNotConfuseSwiftUITaskModifierWithTaskCreation() async throws {
        let findings = try await analyze("""
        struct ContentView: View {
            var body: some View {
                Text("Hello")
                    .task { await refresh() }
            }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    private func analyze(_ source: String) async throws -> [Violation] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let fileURL = directory.appendingPathComponent("Input.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        let sourceFile = try SourceFile(url: fileURL)
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: directory)
        return await FireAndForgetTaskRule().analyze(sourceFile, in: context)
    }
}
