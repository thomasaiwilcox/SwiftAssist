import XCTest
@testable import SwiftAssistCore

final class TemporaryPathEvidenceTests: XCTestCase {
    func testBindsTemporaryFactoryAcrossExtensionsInSeparateFiles() async throws {
        let caller = """
        import XCTest

        extension MyTests {
            func testCleanup() throws {
                let root = try temporaryProject()
                try FileManager.default.removeItem(at: root)
            }
        }
        """
        let support = """
        import XCTest

        final class MyTests: XCTestCase {}

        extension MyTests {
            func temporaryProject() throws -> URL {
                FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
            }
        }
        """

        let violations = try await analyze(caller, support: support)

        XCTAssertTrue(violations.isEmpty)
    }

    func testRejectsUnsafeFactoryAcrossExtensionsInSeparateFiles() async throws {
        let caller = """
        import XCTest

        extension MyTests {
            func testCleanup() throws {
                let root = try sharedProject()
                try FileManager.default.removeItem(at: root)
            }
        }
        """
        let support = """
        import XCTest

        final class MyTests: XCTestCase {}

        extension MyTests {
            func sharedProject() throws -> URL {
                URL(fileURLWithPath: "/Library/Application Support/fixture")
            }
        }
        """

        let violations = try await analyze(caller, support: support)

        XCTAssertEqual(violations.count, 1)
    }

    func testBindsTemporaryFixturePropertyDeclaredInSeparateFile() async throws {
        let caller = """
        import XCTest

        extension MyTests {
            func testCleanup() throws {
                let fixture = try Fixture()
                try FileManager.default.removeItem(at: fixture.candidate)
            }
        }
        """
        let support = """
        import XCTest

        final class MyTests: XCTestCase {}

        final class Fixture {
            let root: URL
            let candidate: URL

            init() throws {
                root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                candidate = root.appendingPathComponent("candidate")
            }
        }
        """

        let violations = try await analyze(caller, support: support)

        XCTAssertTrue(violations.isEmpty)
    }

    func testRejectsUnsafeFixturePropertyDeclaredInSeparateFile() async throws {
        let caller = """
        import XCTest

        extension MyTests {
            func testCleanup() throws {
                let fixture = try Fixture()
                try FileManager.default.removeItem(at: fixture.candidate)
            }
        }
        """
        let support = """
        import XCTest

        final class MyTests: XCTestCase {}

        final class Fixture {
            let candidate = URL(fileURLWithPath: "/Library/Application Support/fixture")
        }
        """

        let violations = try await analyze(caller, support: support)

        XCTAssertEqual(violations.count, 1)
    }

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

    func testBindsTemporaryElementFromPrivateTupleFactory() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCleansFixture() throws {
                let fixture = try makeFixture()
                try FileManager.default.removeItem(at: fixture.root)
                try FileManager.default.createDirectory(
                    at: fixture.shared,
                    withIntermediateDirectories: true
                )
            }

            private func makeFixture() throws -> (root: URL, shared: URL) {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                let shared = URL(fileURLWithPath: "/Library/Application Support/fixture")
                return (root, shared)
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertEqual(violations.count, 1)
    }

    func testRejectsTupleElementWhenPrivateFactoryHasAnySharedReturn() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCleansFixture() throws {
                let fixture = makeFixture(useShared: false)
                try FileManager.default.removeItem(at: fixture.root)
            }

            private func makeFixture(useShared: Bool) -> (root: URL, sourceHash: String) {
                if useShared {
                    return (
                        URL(fileURLWithPath: "/Library/Application Support/fixture"),
                        "shared"
                    )
                }
                return (FileManager.default.temporaryDirectory, "temporary")
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertEqual(violations.count, 1)
    }

    func testRejectsTupleMemberAcrossPrivateOverloads() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCleansFixture() throws {
                let fixture = makeFixture()
                try FileManager.default.removeItem(at: fixture.root)
            }

            private func makeFixture() -> (root: URL, value: String) {
                (FileManager.default.temporaryDirectory, "temporary")
            }

            private func makeFixture(useShared: Bool) -> (root: URL, value: String) {
                (URL(fileURLWithPath: "/Library/Application Support/fixture"), "shared")
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertEqual(violations.count, 1)
    }

    func testBindsDerivedPropertiesInsidePrivateFixtureInitializer() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testUsesFixture() throws {
                _ = try Fixture(
                    baseline: "before",
                    candidate: "after",
                    policy: "policy"
                )
            }
        }

        private struct Fixture {
            let root: URL
            let baseline: URL
            let candidate: URL
            let policyURL: URL

            init(baseline baselineSource: String, candidate candidateSource: String, policy: String) throws {
                root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                baseline = root.appendingPathComponent("before")
                candidate = root.appendingPathComponent("candidate")
                for directory in [baseline, candidate] {
                    let source = directory.appendingPathComponent("Sources/App.swift")
                    try FileManager.default.createDirectory(
                        at: source.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                }
                policyURL = candidate.appendingPathComponent("policy.yml")
                try FileManager.default.createDirectory(
                    at: policyURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testRejectsDerivedFixturePropertyWithAnySharedRoot() async throws {
        let code = """
        import XCTest

        private struct Fixture {
            let root: URL
            let child: URL

            init(useShared: Bool) throws {
                root = useShared
                    ? URL(fileURLWithPath: "/Library/Application Support/fixture")
                    : FileManager.default.temporaryDirectory
                child = root.appendingPathComponent("child")
                try FileManager.default.createDirectory(
                    at: child,
                    withIntermediateDirectories: true
                )
            }
        }
        """

        let violations = try await analyze(code)
        XCTAssertEqual(violations.count, 1)
    }

    func testOptionalPropertyClearDoesNotInvalidateTemporaryPathProof() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            var root: URL? = nil

            override func setUpWithError() throws {
                root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture")
                try FileManager.default.createDirectory(
                    at: root!,
                    withIntermediateDirectories: true
                )
            }

            override func tearDownWithError() throws {
                try FileManager.default.removeItem(at: root!)
                root = nil
            }
        }
        """

        let violations = try await analyze(code)

        XCTAssertTrue(violations.isEmpty)
    }

    func testOptionalPropertyClearDoesNotHideConcreteSharedPath() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            var root: URL? = nil

            func testWritesSharedLocation() throws {
                root = URL(fileURLWithPath: "/Library/Application Support/fixture")
                try FileManager.default.createDirectory(
                    at: root!,
                    withIntermediateDirectories: true
                )
                root = nil
            }
        }
        """

        let violations = try await analyze(code)

        XCTAssertEqual(violations.count, 1)
    }

    private func analyze(_ code: String) async throws -> [Violation] {
        try await analyze(code, support: nil)
    }

    private func analyze(_ code: String, support: String?) async throws -> [Violation] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-temporary-path-evidence-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("FixtureTests.swift")
        try code.write(to: url, atomically: true, encoding: .utf8)

        let source = try SourceFile(url: url)
        let context = AnalysisContext(configuration: Configuration(), projectRoot: root)
        context.addSourceFile(source)
        if let support {
            let supportURL = root.appendingPathComponent("FixtureSupport.swift")
            try support.write(to: supportURL, atomically: true, encoding: .utf8)
            context.addSourceFile(try SourceFile(url: supportURL))
        }
        return await TestIsolationRule().analyze(source, in: context)
    }
}
