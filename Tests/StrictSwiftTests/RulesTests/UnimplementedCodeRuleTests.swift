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
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = UnimplementedCodeRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unimplemented-code")
        XCTAssertTrue(violations.first?.message.contains("TODO") ?? false)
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
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = UnimplementedCodeRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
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
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = UnimplementedCodeRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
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
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        // Create file in Tests directory
        let testsDir = tempDir.appendingPathComponent("Tests")
        try FileManager.default.createDirectory(at: testsDir, withIntermediateDirectories: true)
        let fileURL = testsDir.appendingPathComponent("MyTests.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = UnimplementedCodeRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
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
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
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
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = UnimplementedCodeRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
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

        let violations = await UnimplementedCodeRule().analyze(sourceFile, in: context)
        XCTAssertEqual(violations.count, 2)
    }
}
