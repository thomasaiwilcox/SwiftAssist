import XCTest
@testable import SwiftAssistCore

final class TemporaryPathEvidenceTests: XCTestCase {
    func testBindsLabeledPathAfterOmittedDefaultArgument() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesFixture() throws {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                try write(metadata: [:], in: root)
            }

            private func write(
                metadata: [String: String],
                options: [String] = [],
                in root: URL
            ) throws {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testRejectsLabeledPathAfterOmittedDefaultWithAnyUnsafeCall() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesFixtures() throws {
                try write(metadata: [:], in: FileManager.default.temporaryDirectory)
                try write(
                    metadata: [:],
                    in: URL(fileURLWithPath: "/Library/Application Support/fixture")
                )
            }

            private func write(
                metadata: [String: String],
                options: [String] = [],
                in root: URL
            ) throws {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertEqual(violations.count, 1)
    }

    func testBindsSharedPathLabelAcrossPrivateOverloads() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesFixture() throws {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                try write("value", to: root.appendingPathComponent("value.txt"))
            }

            private func write(_ value: String, to url: URL) throws {
                try write(Data(value.utf8), to: url)
            }

            private func write(_ data: Data, to url: URL) throws {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: url)
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testRejectsSharedPathLabelAcrossOverloadsWithUnsafeCall() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesFixtures() throws {
                try write("safe", to: FileManager.default.temporaryDirectory)
                try write(
                    Data(),
                    to: URL(fileURLWithPath: "/Library/Application Support/fixture")
                )
            }

            private func write(_ value: String, to url: URL) throws {
                try write(Data(value.utf8), to: url)
            }

            private func write(_ data: Data, to url: URL) throws {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertEqual(violations.count, 1)
    }

    private func analyze(_ code: String) async throws -> [Violation] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-temporary-path-evidence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("FixtureTests.swift")
        try code.write(to: url, atomically: true, encoding: .utf8)

        let source = try SourceFile(url: url)
        let context = AnalysisContext(configuration: Configuration(), projectRoot: root)
        context.addSourceFile(source)
        return await TestIsolationRule().analyze(source, in: context)
    }
}
