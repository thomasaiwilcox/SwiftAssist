import Foundation
import XCTest
@testable import SwiftAssistCore

final class WeakSelfCaptureRuleTests: XCTestCase {
    func testDetectsStrongSelfCaptureStoredInOwnProperty() async throws {
        let findings = try await violations(in: """
        class Controller {
            var handler: (() -> Void)?

            func configure() {
                handler = { self.refresh() }
            }

            func refresh() {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
        XCTAssertTrue(findings[0].message.contains("retain-cycle risk"))
        XCTAssertTrue(findings[0].structuredFixes.isEmpty)
    }

    func testDetectsSelfQualifiedPropertyAssignment() async throws {
        let findings = try await violations(in: """
        actor Coordinator {
            var completion: (() -> Void)?

            func configure() {
                self.completion = { self.finish() }
            }

            func finish() {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
    }

    func testDetectsLazyStoredClosureCapturingSelf() async throws {
        let findings = try await violations(in: """
        class Controller {
            lazy var handler: () -> Void = { self.refresh() }

            func refresh() {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
    }

    func testSkipsWeakAndUnownedCaptures() async throws {
        let findings = try await violations(in: """
        class Controller {
            var weakHandler: (() -> Void)?
            var unownedHandler: (() -> Void)?

            func configure() {
                weakHandler = { [weak self] in self?.refresh() }
                unownedHandler = { [unowned self] in self.refresh() }
            }

            func refresh() {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotInferCycleFromClosureArgumentOrTask() async throws {
        let findings = try await violations(in: """
        class Controller {
            func run() {
                fetch(completion: { self.refresh() })
                Task { self.refresh() }
                [1, 2].map { self.transform($0) }
            }

            func fetch(completion: @escaping () -> Void) {}
            func refresh() {}
            func transform(_ value: Int) -> Int { value }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotInferCycleFromLocalOrReturnedClosure() async throws {
        let findings = try await violations(in: """
        class Controller {
            func run() {
                let callback = { self.refresh() }
                callback()
            }

            func callback() -> () -> Void {
                { self.refresh() }
            }

            func refresh() {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testIgnoresSelfInNestedClosureAndKeyPath() async throws {
        let findings = try await violations(in: """
        class Controller {
            var handler: (() -> Void)?

            func configure() {
                handler = {
                    let path = \\Int.self
                    Task { self.refresh() }
                    _ = path
                }
            }

            func refresh() {}
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testNestedValueTypeDoesNotInheritReferenceContext() async throws {
        let findings = try await violations(in: """
        class Outer {
            struct Value {
                var handler: (() -> Void)?

                mutating func configure() {
                    handler = { print(self) }
                }
            }
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRestoresOuterReferenceContextAfterNestedType() async throws {
        let findings = try await violations(in: """
        class Outer {
            class Nested {}
            var handler: (() -> Void)?

            func configure() {
                handler = { self.refresh() }
            }

            func refresh() {}
        }
        """)

        XCTAssertEqual(findings.count, 1)
    }

    private func violations(in source: String) async throws -> [Violation] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let file = directory.appendingPathComponent("Input.swift")
        try source.write(to: file, atomically: true, encoding: .utf8)
        let sourceFile = try SourceFile(url: file)
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: directory)
        return await WeakSelfCaptureRule().analyze(sourceFile, in: context)
    }
}
