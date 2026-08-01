import XCTest
import Foundation
@testable import SwiftAssistCore

final class ConcealedErrorRuleTests: XCTestCase {
    
    /// Exact empty catches belong to swallowed-error in schema v2.
    func testDoesNotDuplicateEmptyCatch() async throws {
        let source = """
        class MyClass {
            func process() {
                do {
                    try performWork()
                } catch {
                    // Empty catch
                }
            }
            
            func performWork() throws {}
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
        
        let rule = ConcealedErrorRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0)
    }
    
    /// Exact logging-only catches belong to swallowed-error in schema v2.
    func testDoesNotDuplicateLoggingOnlyCatch() async throws {
        let source = """
        class MyClass {
            func process() {
                do {
                    try performWork()
                } catch {
                    print("Error occurred: \\(error)")
                }
            }
            
            func performWork() throws {}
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
        
        let rule = ConcealedErrorRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0)
    }

    func testDetectsMinimalStateResetThatMayConcealFailure() async throws {
        let source = """
        class MyClass {
            var value: Int?

            func process() {
                do {
                    try performWork()
                } catch {
                    value = nil
                }
            }

            func performWork() throws {}
        }
        """
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        let sourceFile = try SourceFile(url: fileURL)
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: tempDir)

        let violations = await ConcealedErrorRule().analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 1)
    }

    func testAllowsCatchThatCallsAnErrorPresenter() async throws {
        let source = """
        func process() async {
            do {
                try await performWork()
            } catch {
                await show(error)
            }
        }
        """
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        let sourceFile = try SourceFile(url: fileURL)
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: tempDir)

        let violations = await ConcealedErrorRule().analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 0)
    }
    
    /// Test that the rule allows proper error propagation
    func testAllowsErrorPropagation() async throws {
        let source = """
        class MyClass {
            func process() throws {
                do {
                    try performWork()
                } catch {
                    throw error
                }
            }
            
            func performWork() throws {}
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
        
        let rule = ConcealedErrorRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag catch that propagates error")
    }
    
    /// Test that the rule allows proper recovery with return
    func testAllowsProperRecoveryWithReturn() async throws {
        let source = """
        class MyClass {
            func process() -> Int? {
                do {
                    try performWork()
                    return 42
                } catch {
                    return nil
                }
            }
            
            func performWork() throws {}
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
        
        let rule = ConcealedErrorRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag catch with proper return recovery")
    }
}
