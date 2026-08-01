import XCTest
@testable import StrictSwiftCore

final class ForceCastRuleTests: XCTestCase {
    
    func testDetectsForceCast() async throws {
        let source = """
        class MyClass {
            func process(_ value: Any) {
                let result = value as! String
                print(result)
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
        
        let rule = ForceCastRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "force-cast")
        XCTAssertTrue(violations.first?.message.contains("Force cast") ?? false)
    }
    
    func testAppliesExplicitForceCastPolicyToTestFiles() async throws {
        let source = """
        class MyTests {
            func testSomething() {
                let result = someValue as! String
                XCTAssertEqual(result, "test")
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
        
        let rule = ForceCastRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1, "Explicit syntax policy also applies to test targets")
    }
    
    func testOrdinaryCommentDoesNotDisableExplicitForceCastPolicy() async throws {
        let source = """
        class MyClass {
            func process(_ value: Any) {
                // Guaranteed: This value is always a String due to design invariant
                let result = value as! String
                print(result)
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
        
        let rule = ForceCastRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1, "Only an explicit StrictSwift suppression may disable the rule")
    }
    
    func testDetectsMultipleForceCasts() async throws {
        let source = """
        class MyClass {
            func process(_ value1: Any, _ value2: Any) {
                let result1 = value1 as! String
                let result2 = value2 as! Int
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
        
        let rule = ForceCastRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 2, "Should detect both force casts")
    }
}
