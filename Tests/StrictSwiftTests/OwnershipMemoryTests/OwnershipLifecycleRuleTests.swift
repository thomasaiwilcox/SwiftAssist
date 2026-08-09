import Foundation
@testable import SwiftAssistCore
import XCTest

final class OwnershipLifecycleRuleTests: XCTestCase {
    func testStoredTaskRuleReportsStaticChainWithoutClaimingLeak() async throws {
        let fixture = try Fixture(source: """
        final class Importer {
            var task: Task<Void, Never>?
            func start() { task = Task { self.finish() } }
            func finish() {}
        }
        """)
        defer { fixture.remove() }

        let findings = await StoredTaskRetentionChainRule().analyze(
            fixture.sourceFile,
            in: fixture.context
        )

        let finding = try XCTUnwrap(findings.first)
        XCTAssertTrue(finding.message.contains("runtime roots"))
        XCTAssertTrue(finding.structuredFixes.isEmpty)
        XCTAssertEqual(finding.context["runtime_root"], "unknown")
    }

    func testIntentionalNonStoredTaskStrongCaptureDoesNotCreateCycleFinding() async throws {
        let fixture = try Fixture(source: """
        final class Importer {
            func start() { Task { self.finish() } }
            func finish() {}
        }
        """)
        defer { fixture.remove() }

        let findings = await StoredTaskRetentionChainRule().analyze(
            fixture.sourceFile,
            in: fixture.context
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testTaskLifecycleRuleAcceptsVisibleCancelAndClearPath() async throws {
        let fixture = try Fixture(source: """
        final class Importer {
            var task: Task<Void, Never>?
            func start() { task = Task { self.finish() } }
            func cancel() { task?.cancel(); task = nil }
            func finish() {}
        }
        """)
        defer { fixture.remove() }

        let findings = await TaskLifecycleUndeclaredRule().analyze(
            fixture.sourceFile,
            in: fixture.context
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testSubscriptionRuleRequiresOwnerStoredCancellable() async throws {
        let fixture = try Fixture(source: """
        import Combine
        final class Model {
            var cancellables = Set<AnyCancellable>()
            func bind() {
                publisher.sink { self.consume($0) }.store(in: &cancellables)
            }
            func consume(_ value: Int) {}
        }
        """)
        defer { fixture.remove() }

        let findings = await SubscriptionOwnerCycleRule().analyze(
            fixture.sourceFile,
            in: fixture.context
        )

        XCTAssertEqual(findings.count, 1)
        XCTAssertTrue(findings[0].message.contains("framework roots"))
    }

    func testStoredClosureAndUnownedRulesRemainAdvisoryDescriptors() async throws {
        let fixture = try Fixture(source: """
        final class Owner {
            unowned let parent: Parent
            lazy var callback: () -> Void = { self.run() }
            init(parent: Parent) { self.parent = parent }
            func run() {}
        }
        final class Parent {}
        """)
        defer { fixture.remove() }

        let closure = await StoredClosureOwnerCycleRule().analyze(
            fixture.sourceFile,
            in: fixture.context
        )
        let unowned = await UnownedLifetimeUnprovenRule().analyze(
            fixture.sourceFile,
            in: fixture.context
        )

        XCTAssertEqual(closure.count, 1)
        XCTAssertEqual(unowned.count, 1)
        XCTAssertEqual(StoredClosureOwnerCycleRule().descriptor.evidence, .advisory)
        XCTAssertFalse(StoredClosureOwnerCycleRule().descriptor.gateable)
        XCTAssertEqual(UnownedLifetimeUnprovenRule().descriptor.provenance, .syntax)
    }
}

private final class Fixture {
    let root: URL
    let sourceFile: SourceFile
    let context: AnalysisContext

    init(source: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-ownership-rule-\(UUID().uuidString)")
        let url = root.appendingPathComponent("Sources/App/Fixture.swift")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try source.write(to: url, atomically: true, encoding: .utf8)
        sourceFile = try SourceFile(url: url, moduleName: "App")
        context = AnalysisContext(configuration: .loadCritical(), projectRoot: root)
        context.addSourceFile(sourceFile)
    }

    func remove() {
        // best-effort: fixture teardown must not replace the test result
        try? FileManager.default.removeItem(at: root)
    }
}
