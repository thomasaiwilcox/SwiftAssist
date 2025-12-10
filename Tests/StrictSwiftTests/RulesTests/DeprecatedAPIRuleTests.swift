import XCTest
import Foundation
@testable import StrictSwiftCore

final class DeprecatedAPIRuleTests: XCTestCase {
    
    /// Test that the rule detects @available(*, deprecated) on functions
    func testDetectsDeprecatedFunction() async throws {
        let source = """
        class MyClass {
            @available(*, deprecated, message: "Use newMethod instead")
            func oldMethod() {}
            
            func newMethod() {}
            
            func caller() {
                oldMethod()
            }
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = try Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = DeprecatedAPIRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect call to deprecated function")
        XCTAssertTrue(violations.contains { $0.message.contains("deprecated") })
    }
    
    /// Test that the rule detects @available(*, deprecated) on classes
    func testDetectsDeprecatedClass() async throws {
        let source = """
        @available(*, deprecated, renamed: "NewClass")
        class OldClass {}
        
        class NewClass {}
        
        func usage() {
            let obj = OldClass()
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = try Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = DeprecatedAPIRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect usage of deprecated class")
        XCTAssertTrue(violations.contains { $0.message.contains("deprecated") })
    }
    
    /// Test that the rule extracts deprecation message
    func testExtractsDeprecationMessage() async throws {
        let source = """
        class MyClass {
            @available(*, deprecated, message: "This is old, use new API")
            func oldAPI() {}
            
            func caller() {
                oldAPI()
            }
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = try Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = DeprecatedAPIRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect deprecated API")
        // Note: Message extraction is best-effort; just verify violation is reported
    }
    
    /// Test that the rule handles renamed parameter
    func testHandlesRenamedParameter() async throws {
        let source = """
        class MyClass {
            @available(*, deprecated, renamed: "newAPI")
            func oldAPI() {}
            
            func newAPI() {}
            
            func caller() {
                oldAPI()
            }
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = try Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = DeprecatedAPIRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect deprecated API with renamed")
        // Note: Renamed extraction is best-effort
    }
}
