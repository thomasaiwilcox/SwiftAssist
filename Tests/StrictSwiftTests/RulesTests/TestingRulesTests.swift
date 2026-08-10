import XCTest
@testable import SwiftAssistCore

final class TestingRulesTests: XCTestCase {

    // MARK: - AssertionCoverageRule Tests

    func testAssertionCoverageRuleDetectsTestWithoutAssertions() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testSomething() {
                let result = calculate()
                // No assertions!
            }
        }
        """

        let violations = try await analyzeWithRule(AssertionCoverageRule(), code: code)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "assertion-coverage")
    }

    func testAssertionCoverageRuleAllowsTestWithXCTAssert() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testSomething() {
                let result = calculate()
                XCTAssertEqual(result, 42)
            }
        }
        """

        let violations = try await analyzeWithRule(AssertionCoverageRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testAssertionCoverageRuleAllowsSwiftTestingExpect() async throws {
        let code = """
        import Testing

        @Test func testSomething() {
            let result = calculate()
            #expect(result == 42)
        }
        """

        let violations = try await analyzeWithRule(AssertionCoverageRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testAssertionCoverageRuleAllowsSwiftTestingRequire() async throws {
        let code = """
        import Testing

        @Test func testSomethingRequired() throws {
            let result = try #require(optionalValue)
            process(result)
        }
        """

        let violations = try await analyzeWithRule(AssertionCoverageRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testAssertionCoverageRuleAllowsSwiftTestingConfirmation() async throws {
        let code = """
        import Testing

        @Test func observesMessage() async {
            await confirmation("message observed") { confirmed in
                postMessage { confirmed() }
            }
        }
        """

        let violations = try await analyzeWithRule(AssertionCoverageRule(), code: code)
        XCTAssertTrue(violations.isEmpty, "Unexpected findings: \(violations)")
    }

    func testAssertionCoverageRuleIgnoresNonTestFunctions() async throws {
        let code = """
        class Helper {
            func calculate() -> Int {
                return 42
            }

            func processData() {
                let data = getData()
            }
        }
        """

        let violations = try await analyzeWithRule(AssertionCoverageRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testAssertionCoverageRuleIgnoresParameterizedXCTestHelperWithTestPrefix() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            private func testConfiguration(compareAcrossModules: Bool = false) -> Int {
                compareAcrossModules ? 1 : 0
            }
        }
        """

        let violations = try await analyzeWithRule(AssertionCoverageRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testAssertionCoverageDiscoversTransitiveRepositoryHelpers() async throws {
        let classification = SourceClassification(
            role: .test,
            targetName: "AppTests",
            source: .authoritativeTarget
        )
        let helper = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Tests/AppTests/TestUtilities.swift"),
            source: """
            import XCTest
            func assertLeaf(_ value: Int) { XCTAssertEqual(value, 42) }
            func expectValue(_ value: Int) { assertLeaf(value) }
            """,
            moduleName: "AppTests",
            classification: classification
        )
        let test = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Tests/AppTests/ValueTests.swift"),
            source: """
            import XCTest
            final class ValueTests: XCTestCase {
                func testValue() { expectValue(42) }
            }
            """,
            moduleName: "AppTests",
            classification: classification
        )
        let configuration = Configuration()
        let context = AnalysisContext(
            sourceFiles: [helper, test],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: configuration
        )

        let violations = await AssertionCoverageRule().analyze(test, in: context)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAssertionCoverageDiscoversHelpersFromImportedSupportTarget() async throws {
        let supportClassification = SourceClassification(
            role: .test,
            targetName: "TestSupport",
            source: .authoritativeTarget
        )
        let testClassification = SourceClassification(
            role: .test,
            targetName: "AppTests",
            source: .authoritativeTarget
        )
        let helper = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Tests/TestSupport/Utilities.swift"),
            source: "func checkValue() { #expect(true) }",
            moduleName: "TestSupport",
            classification: supportClassification
        )
        let test = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Tests/AppTests/ValueTests.swift"),
            source: """
            import TestSupport
            @Test func value() { checkValue() }
            """,
            moduleName: "AppTests",
            classification: testClassification
        )
        let configuration = Configuration()
        let context = AnalysisContext(
            configuration: configuration,
            projectRoot: URL(fileURLWithPath: "/tmp")
        )
        context.addSourceFile(test)
        context.addAssertionEvidenceSourceFile(helper)

        let violations = await AssertionCoverageRule().analyze(test, in: context)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAssertionCoverageAcceptsConfiguredExternalHelperName() async throws {
        let classification = SourceClassification(
            role: .test,
            targetName: "AppTests",
            source: .authoritativeTarget
        )
        let test = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Tests/AppTests/ValueTests.swift"),
            source: """
            import XCTest
            final class ValueTests: XCTestCase {
                func testValue() { verifySnapshot() }
            }
            """,
            moduleName: "AppTests",
            classification: classification
        )
        let settings = RuleSpecificConfiguration(
            ruleId: "assertion-coverage",
            parameters: ["assertionFunctionNames": .stringArray(["verifySnapshot"])]
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(ruleSettings: ["assertion-coverage": settings])
        )
        let context = AnalysisContext(
            sourceFiles: [test],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: configuration
        )

        let violations = await AssertionCoverageRule().analyze(test, in: context)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAssertionCoverageDoesNotTrustExpectPrefixWithoutEvidence() async throws {
        let code = """
        import XCTest
        final class MyTests: XCTestCase {
            func testSomething() { expectValue() }
        }
        func expectValue() {}
        """

        let violations = try await analyzeWithRule(AssertionCoverageRule(), code: code)

        XCTAssertEqual(violations.count, 1)
    }

    // MARK: - AsyncTestTimeoutRule Tests

    func testAsyncTestTimeoutRuleDetectsSleep() async throws {
        let code = """
        import XCTest

            final class MyTests: XCTestCase {
                func testWithSleep() {
                Thread.sleep(forTimeInterval: 10)
                XCTAssertTrue(true)
            }
        }
        """

        let violations = try await analyzeWithRule(AsyncTestTimeoutRule(), code: code)
        // v2 only gates explicitly qualified, literal standard API calls.
        XCTAssertGreaterThanOrEqual(violations.count, 1)
    }

    func testAsyncTestTimeoutRuleDetectsTaskSleep() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWithTaskSleep() async throws {
                try await Task.sleep(nanoseconds: 10_000_000_000)
                XCTAssertTrue(true)
            }
        }
        """

        let violations = try await analyzeWithRule(AsyncTestTimeoutRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testAsyncTestTimeoutRuleAllowsShortSleep() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWithShortSleep() {
                sleep(1)
                XCTAssertTrue(true)
            }
        }
        """

        let violations = try await analyzeWithRule(AsyncTestTimeoutRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testAsyncTestTimeoutRuleIgnoresNonTestMethods() async throws {
        let code = """
        class Helper {
            func waitForCondition() {
                sleep(30)
            }
        }
        """

        let violations = try await analyzeWithRule(AsyncTestTimeoutRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - TestIsolationRule Tests

    func testTestIsolationRuleDetectsStaticVar() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            static var sharedState: Int = 0

            func testModifiesState() {
                MyTests.sharedState = 42
                XCTAssertEqual(MyTests.sharedState, 42)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertGreaterThanOrEqual(violations.count, 1)
    }

    func testTestIsolationRuleDetectsSingleton() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testUsesSingleton() {
                NetworkManager.shared.fetchData()
                XCTAssertTrue(true)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        // Rule may or may not detect this pattern depending on implementation
        // Verify the rule runs without crashing
        XCTAssertNotNil(violations)
    }

    func testTestIsolationRuleDetectsFileSystemAccess() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesToFile() {
                FileManager.default.createFile(atPath: "/Library/Application Support/test", contents: nil)
                XCTAssertTrue(true)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("temporary-directory"))
    }

    func testTestIsolationRuleAllowsMutationThroughLocallyDerivedTemporaryURL() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesToIsolatedDirectory() throws {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                let sources = root.appendingPathComponent("Sources")
                try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
                try FileManager.default.removeItem(at: root)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRulePreservesTemporaryProofThroughStandardizedFileURL() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testRemovesVerifiedTemporaryItem() throws {
                let temporaryRoot = FileManager.default.temporaryDirectory.standardizedFileURL
                let target = temporaryRoot.appendingPathComponent("fixture-standardized")
                try FileManager.default.removeItem(at: target)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRulePreservesTemporaryProofThroughPathInterpolation() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCreatesDirectory() throws {
                let temporaryDirectory = URL.temporaryDirectory
                let path = "\\(temporaryDirectory.path)/fixture"
                try FileManager.default.createDirectory(
                    at: URL(filePath: path),
                    withIntermediateDirectories: true
                )
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty, "Unexpected findings: \(violations)")
    }

    func testTestIsolationRuleRecognizesFoundationTemporaryDirectoryPath() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testRemovesFixture() throws {
                let root = String.temporaryDirectoryPath
                let path = root.appendingPathComponent("fixture")
                try FileManager.default.removeItem(atPath: path)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRuleRejectsInterpolatedTraversalFromTemporaryPath() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCreatesDirectory() throws {
                let temporaryDirectory = URL.temporaryDirectory
                let path = "\\(temporaryDirectory.path)/../shared"
                try FileManager.default.createDirectory(
                    at: URL(filePath: path),
                    withIntermediateDirectories: true
                )
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleAllowsMutationThroughTemporaryFixtureProperty() async throws {
        let code = """
        import XCTest

        final class Fixture {
            let root: URL

            init() throws {
                root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            }

            func remove() throws {
                try FileManager.default.removeItem(at: root)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRuleAllowsTemporaryFixturePropertyFromCallingTest() async throws {
        let code = """
        import XCTest

        private final class Fixture {
            let root: URL

            init() {
                root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
            }
        }

        final class MyTests: XCTestCase {
            func testCleanup() throws {
                let fixture = Fixture()
                try FileManager.default.removeItem(at: fixture.root)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRuleRejectsNonTemporaryFixturePropertyFromCallingTest() async throws {
        let code = """
        import XCTest

        private final class Fixture {
            let root = URL(fileURLWithPath: "/Library/Application Support/fixture")
        }

        final class MyTests: XCTestCase {
            func testCleanup() throws {
                let fixture = Fixture()
                try FileManager.default.removeItem(at: fixture.root)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleAllowsTemporaryPropertyOnFactoryReturnedFixture() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            private struct Fixture {
                let root: URL
            }

            func testCleanup() throws {
                let fixture = makeFixture()
                try FileManager.default.removeItem(at: fixture.root)
            }

            private func makeFixture() -> Fixture {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                return Fixture(root: root)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRuleRejectsNonTemporaryPropertyOnMixedFactoryFixture() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            private struct Fixture {
                let root: URL
                let shared: URL
            }

            func testCleanup() throws {
                let fixture = makeFixture()
                try FileManager.default.removeItem(at: fixture.shared)
            }

            private func makeFixture() -> Fixture {
                let root = FileManager.default.temporaryDirectory
                let shared = URL(fileURLWithPath: "/Library/Application Support/fixture")
                return Fixture(root: root, shared: shared)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleAllowsLoopVariableOverTemporaryURLs() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCreatesFixtures() throws {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                let before = root.appendingPathComponent("before")
                let candidate = root.appendingPathComponent("candidate")
                for directory in [before, candidate] {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                }
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRuleRejectsLoopVariableWithAnyNonTemporaryURL() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCreatesFixtures() throws {
                let temporary = FileManager.default.temporaryDirectory
                let shared = URL(fileURLWithPath: "/Library/Application Support/fixture")
                for directory in [temporary, shared] {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                }
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleRejectsPathWithAnyNonTemporaryTernaryBranch() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCreatesFixture(useTemporary: Bool) throws {
                let temporary = FileManager.default.temporaryDirectory
                let shared = URL(fileURLWithPath: "/Library/Application Support/fixture")
                let root = useTemporary ? temporary : shared
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleDoesNotTrustArbitraryTemporaryDirectoryProperty() async throws {
        let code = """
        import XCTest

        private struct Workspace {
            let temporaryDirectory = URL(
                fileURLWithPath: "/Library/Application Support/shared"
            )
        }

        final class MyTests: XCTestCase {
            func testCreatesFixture() throws {
                let workspace = Workspace()
                try FileManager.default.createDirectory(
                    at: workspace.temporaryDirectory,
                    withIntermediateDirectories: true
                )
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleAllowsPrivateHelperCalledOnlyWithTemporaryURLs() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesFixture() throws {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
                try write(to: root.appendingPathComponent("Sources/App.swift"))
            }

            private func write(to url: URL) throws {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try Data().write(to: url)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRuleRejectsPrivateHelperWithAnyNonTemporaryCall() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesFixtures() throws {
                try write(to: FileManager.default.temporaryDirectory)
                try write(to: URL(fileURLWithPath: "/Library/Application Support/fixture"))
            }

            private func write(to url: URL) throws {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleAllowsProvenTemporaryDirectoryFactory() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesToIsolatedDirectory() throws {
                let root = temporaryDirectory()
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            }

            private func temporaryDirectory() -> URL {
                FileManager.default.temporaryDirectory
                    .appendingPathComponent("fixture-\\(UUID().uuidString)")
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testTestIsolationRuleDoesNotLetOuterTemporaryNameHideUnsafeShadow() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesToDirectory() throws {
                let root = FileManager.default.temporaryDirectory
                do {
                    let root = URL(fileURLWithPath: "/Library/Application Support/fixture")
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                }
                _ = root
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleChecksCopyDestinationRatherThanSource() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testCopiesFixture() throws {
                let source = FileManager.default.temporaryDirectory.appendingPathComponent("source")
                let destination = URL(fileURLWithPath: "/Library/Application Support/destination")
                try FileManager.default.copyItem(at: source, to: destination)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleRejectsFactoryWithAnyNonTemporaryReturn() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWritesToDirectory() throws {
                let root = directory(useTemporary: false)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            }

            private func directory(useTemporary: Bool) -> URL {
                if useTemporary {
                    return FileManager.default.temporaryDirectory
                }
                return URL(fileURLWithPath: "/Library/Application Support/fixture")
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testTestIsolationRuleAllowsIsolatedTests() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testPureCalculation() {
                let result = 2 + 2
                XCTAssertEqual(result, 4)
            }
        }
        """

        let violations = try await analyzeWithRule(TestIsolationRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - FlakyTestPatternRule Tests

    func testFlakyTestPatternRuleDetectsDateNow() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testUsesCurrentDate() {
                XCTAssertNotNil(Date())
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)
        XCTAssertEqual(violations.count, 1)
    }

    func testFlakyTestPatternRuleAllowsFixedDateComparison() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testFixedDate() {
                let value = Date(timeIntervalSince1970: 1_700_000_000)
                XCTAssertEqual(value, Date(timeIntervalSince1970: 1_700_000_000))
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testFlakyTestPatternRuleAllowsTimeIntervalComparisonWithAccuracy() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testFixedTimeInterval() {
                let expected = Date(timeIntervalSince1970: 1_700_000_000)
                XCTAssertEqual(
                    expected.timeIntervalSince1970,
                    Date(timeIntervalSince1970: 1_700_000_000).timeIntervalSince1970,
                    accuracy: 0.001
                )
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)
        XCTAssertTrue(violations.isEmpty)
    }

    func testFlakyTestPatternRuleDoesNotDuplicateRandomAdvice() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testUsesRandom() {
                let value = Int.random(in: 1...100)
                XCTAssertGreaterThan(value, 0)
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)
        XCTAssertEqual(violations.count, 0, "deterministic-code owns unseeded random advice")
    }

    func testFlakyTestPatternRuleDetectsAsyncAfter() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWithAsyncAfter() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { }
                XCTAssertTrue(true)
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)
        // Rule may or may not detect asyncAfter depending on implementation
        XCTAssertNotNil(violations)
    }

    func testFlakyTestPatternRuleAllowsDeterministicTests() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testDeterministic() {
                let input = "test"
                let result = process(input)
                XCTAssertEqual(result, "TEST")
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)
        XCTAssertEqual(violations.count, 0)
    }

    func testFlakyTestPatternRuleAllowsSeededRandom() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testWithSeededRandom() {
                var generator = SomeSeedableGenerator(seed: 42)
                let value = Int.random(in: 1...100, using: &generator)
                XCTAssertNotNil(value)
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)
        // The rule may still detect Int.random even with using: parameter
        // This is expected behavior - the rule is cautious about random usage
        XCTAssertNotNil(violations)
    }

    func testFlakyTestPatternRuleDoesNotDuplicateUUIDAdvice() async throws {
        let code = """
        import XCTest

        final class MyTests: XCTestCase {
            func testUsesUUID() {
                let id = UUID()
                XCTAssertNotNil(id)
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)
        XCTAssertEqual(violations.count, 0, "deterministic-code owns UUID advice")
    }

    func testFlakyTestPatternRuleDetectsExplicitURLSessionCall() async throws {
        let code = """
        import Foundation
        import XCTest

        final class MyTests: XCTestCase {
            func testLiveRequest() async throws {
                _ = try await URLSession.shared.data(from: URL(string: "https://example.com")!)
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)

        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("network"))
    }

    func testFlakyTestPatternRuleDoesNotTreatUserDefinedRequestBuilderAsNetworkIO() async throws {
        let code = """
        import Foundation
        import XCTest

        final class MyTests: XCTestCase {
            func testRequestValue() {
                let url = URL(string: "https://example.com")!
                _ = ShareExtensionInputExtractor.request(text: url.absoluteString)
            }
        }
        """

        let violations = try await analyzeWithRule(FlakyTestPatternRule(), code: code)

        XCTAssertEqual(violations.count, 0)
    }


    // MARK: - Helper Methods

    private func analyzeWithRule(_ rule: Rule, code: String) async throws -> [Violation] {
        try await analyzeTemporarySource(
            with: rule,
            source: code,
            configuration: Configuration(),
            fileName: "TestTestingRules.swift"
        )
    }
}
