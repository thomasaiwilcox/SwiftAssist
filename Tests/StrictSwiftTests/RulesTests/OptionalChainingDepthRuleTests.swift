import XCTest
import Foundation
@testable import StrictSwiftCore

final class OptionalChainingDepthRuleTests: XCTestCase {
    
    /// Test that the rule detects excessive optional chaining
    func testDetectsExcessiveChaining() async throws {
        let source = """
        class MyClass {
            func process() {
                let value = obj?.property1?.property2?.property3?.property4?.property5
                print(value ?? "nil")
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
        
        let rule = OptionalChainingDepthRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect excessive chaining (5 levels)")
        XCTAssertTrue(violations.contains { $0.message.contains("depth") || $0.message.contains("threshold") })
    }
    
    /// Test that the rule allows short chains
    func testAllowsShortChains() async throws {
        let source = """
        class MyClass {
            func process() {
                let value = obj?.property1?.property2
                print(value ?? "nil")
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
        
        let rule = OptionalChainingDepthRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag short chains (2 levels)")
    }
    
    /// A configured maximum is inclusive.
    func testAllowsChainsAtThreshold() async throws {
        let source = """
        class MyClass {
            func process() {
                let value = obj?.property1?.property2?.property3?.property4
                print(value ?? "nil")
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
        
        let rule = OptionalChainingDepthRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Four levels are allowed by a maximum of four")
    }
    
    /// Test that the rule allows non-optional chains
    func testAllowsNonOptionalChains() async throws {
        let source = """
        class MyClass {
            func process() {
                let value = obj.property1.property2.property3.property4.property5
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
        
        let rule = OptionalChainingDepthRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag non-optional property chains")
    }

    func testDoesNotCountQuestionDotTextOrIndependentArgumentChain() async throws {
        let source = #"""
        func render() {
            let value = root?.a?.b?.c?.render("?.", fallback?.a?.b?.c)
            print(value as Any)
        }
        """#

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceFile = SourceFile(url: tempDir.appendingPathComponent("Source.swift"), source: source)
        let context = AnalysisContext(configuration: Configuration.loadCritical(), projectRoot: tempDir)
        let violations = await OptionalChainingDepthRule().analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 0)
    }
}
