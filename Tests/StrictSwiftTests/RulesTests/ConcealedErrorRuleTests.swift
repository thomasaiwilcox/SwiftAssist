import XCTest
import Foundation
@testable import StrictSwiftCore

final class ConcealedErrorRuleTests: XCTestCase {
    
    /// Test that the rule detects empty catch blocks
    func testDetectsEmptyCatch() async throws {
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
        let config = Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = ConcealedErrorRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect empty catch block")
        XCTAssertTrue(violations.contains { $0.message.contains("concealed") || $0.message.contains("not properly handled") })
    }
    
    /// Test that the rule detects logging-only catch blocks
    func testDetectsLoggingOnlyCatch() async throws {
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
        let config = Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = ConcealedErrorRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect logging-only catch block")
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
        let config = Configuration.loadCriticalCore()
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
        let config = Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = ConcealedErrorRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag catch with proper return recovery")
    }
}
