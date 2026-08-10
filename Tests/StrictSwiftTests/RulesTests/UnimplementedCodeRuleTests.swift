import XCTest
@testable import SwiftAssistCore

final class UnimplementedCodeRuleTests: XCTestCase {

    func testDetectsFatalErrorWithNotImplemented() async throws {
        let source = """
        class MyClass {
            // TODO: Implement this method
            func doSomething() {
                print("placeholder")
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: UnimplementedCodeRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unimplemented-code")
        XCTAssertTrue(violations.first?.message.contains("TODO") ?? false)
        XCTAssertEqual(violations.first?.evidence, .advisory)
        XCTAssertFalse(violations.first?.gateable ?? true)
        XCTAssertEqual(violations.first?.context["findingKind"], "debt-marker")
    }

    func testDetectsTODOComment() async throws {
        let source = """
        class MyClass {
            // TODO: Implement this feature
            func doSomething() {
                print("placeholder")
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: UnimplementedCodeRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("TODO") ?? false)
    }

    func testDetectsFIXMEComment() async throws {
        let source = """
        class MyClass {
            // FIXME: This is broken
            func doSomething() {
                print("temporary fix")
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: UnimplementedCodeRule(), source: source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("FIXME") ?? false)
    }

    func testAnalyzesTestFilesUnlessConfigurationExcludesThem() async throws {
        let source = """
        class MyTests {
            func testSomething() {
                // TODO: Add more test cases
                fatalError("Not implemented")
            }
        }
        """

        let violations = try await analyzeTemporarySource(
            with: UnimplementedCodeRule(),
            source: source,
            fileName: "Tests/MyTests.swift"
        )

        XCTAssertEqual(violations.count, 2, "Exact placeholders remain incomplete code in test targets")
    }

    func testSkipsTestOnlyAnnotatedCode() async throws {
        let source = """
        class MyClass {
            @TestOnly
            func helperForTests() {
                // TODO: Improve test coverage
                fatalError("Not implemented yet")
            }

            func productionCode() {
                print("This is production")
            }
        }
        """

        let (tempDir, sourceFile) = try makeTemporarySourceFixture(source: source)
        defer { removeTemporarySourceFixture(at: tempDir) }
        let config = Configuration.loadCritical()
        let context = AnalysisContext(sourceFiles: [sourceFile], workspace: tempDir, configuration: config)

        let rule = UnimplementedCodeRule()
        let violations = await rule.analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 0, "Should skip @TestOnly annotated functions")
    }

    func testAllowsRegularFatalError() async throws {
        let source = """
        class MyClass {
            func process(_ value: Int) {
                guard value > 0 else {
                    fatalError("Invalid value: must be positive")
                }
                print(value)
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: UnimplementedCodeRule(), source: source)

        XCTAssertEqual(violations.count, 0, "Should allow regular fatalError for precondition failures")
    }

    func testDetectsMarkersInsideStatementsAndBlockComments() async throws {
        let source = """
        func work() {
            print("start")
            // TODO: finish the next step
            print("middle")
            /*
             * FIXME: remove placeholder
             */
            print("end")
        }
        """

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sourceFile = SourceFile(url: tempDir.appendingPathComponent("Source.swift"), source: source)
        let context = AnalysisContext(configuration: Configuration.loadCritical(), projectRoot: tempDir)

        let violations = await UnimplementedCodeRule().analyze(sourceFile, in: context)
        XCTAssertEqual(violations.count, 2)
        XCTAssertEqual(violations.map(\.location.line), [3, 6])
    }

    func testIgnoresMarkerWordsInStringsAndNonMarkerComments() async throws {
        let source = """
        func work() {
            print("TODO: this is user-visible text")
            // TODO item count is intentionally displayed below
            // MYTODO: is not an exact marker
            fatalError("A TODO item was not found")
        }
        """

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sourceFile = SourceFile(url: tempDir.appendingPathComponent("Source.swift"), source: source)
        let context = AnalysisContext(configuration: Configuration.loadCritical(), projectRoot: tempDir)

        let violations = await UnimplementedCodeRule().analyze(sourceFile, in: context)
        XCTAssertEqual(violations.count, 0)
    }

    func testDetectsOnlyStaticExactFatalErrorPlaceholder() async throws {
        let source = """
        func first() { fatalError("Not implemented") }
        func second(_ suffix: String) { fatalError("Not implemented \\(suffix)") }
        func third() { Swift.fatalError("placeholder") }
        """

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sourceFile = SourceFile(url: tempDir.appendingPathComponent("Source.swift"), source: source)
        let context = AnalysisContext(configuration: Configuration.loadCritical(), projectRoot: tempDir)

        let engine = try RuleEngine(rules: [UnimplementedCodeRule()])
        let violations = await engine.analyze(
            sourceFile,
            in: context,
            configuration: context.configuration
        )
        XCTAssertEqual(violations.count, 2)
        XCTAssertTrue(violations.allSatisfy { $0.evidence == .deterministic && $0.gateable })
        XCTAssertTrue(violations.allSatisfy { $0.context["findingKind"] == "runtime-placeholder" })
    }

    func testRecordsWhetherDebtMarkerHasTrackedReference() async throws {
        let source = "// TODO: follow https://github.com/apple/swift/issues/12345"
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sourceFile = SourceFile(url: tempDir.appendingPathComponent("Source.swift"), source: source)
        let context = AnalysisContext(configuration: Configuration.loadCritical(), projectRoot: tempDir)

        let violations = await UnimplementedCodeRule().analyze(sourceFile, in: context)

        XCTAssertEqual(violations.first?.supportingContext["trackedReference"], "true")
    }
}
