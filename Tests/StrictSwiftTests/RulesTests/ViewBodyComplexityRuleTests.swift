import XCTest
import Foundation
@testable import StrictSwiftCore

final class ViewBodyComplexityRuleTests: XCTestCase {
    
    /// Test that the rule detects complex view bodies
    func testDetectsComplexBody() async throws {
        // Using a simpler example with at least 11 decision points to exceed default threshold of 10
        let source = """
        struct ContentView: View {
            var body: some View {
                if a { Text("1") }
                if b { Text("2") }
                if c { Text("3") }
                if d { Text("4") }
                if e { Text("5") }
                if f { Text("6") }
                if g { Text("7") }
                if h { Text("8") }
                if i { Text("9") }
                if j { Text("10") }
                if k { Text("11") }
            }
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
        
        let rule = ViewBodyComplexityRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect complex body with 11 decision points exceeding threshold of 10")
        XCTAssertTrue(violations.contains { $0.message.contains("complexity") })
    }
    
    /// Test that the rule allows simple view bodies
    func testAllowsSimpleBody() async throws {
        let source = """
        struct ContentView: View {
            var body: some View {
                VStack {
                    Text("Hello")
                    Text("World")
                }
            }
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
        
        let rule = ViewBodyComplexityRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should allow simple bodies")
    }
    
    /// Test that the rule only applies to View structs
    func testOnlyAppliesToViews() async throws {
        let source = """
        import Foundation
        
        struct NotAView {
            var body: String {
                if true {
                    if true {
                        if true {
                            return "Complex"
                        }
                    }
                }
                return "Default"
            }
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
        
        let rule = ViewBodyComplexityRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should only apply to View structs")
    }
}
