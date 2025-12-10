import XCTest
@testable import StrictSwiftCore

final class DynamicCastRuleTests: XCTestCase {
    
    func testFrequentDynamicCasts() async throws {
        let source = """
        func process(_ items: [Any]) {
            for item in items {
                if let str = item as? String {
                    print(str)
                }
                if let num = item as? Int {
                    print(num)
                }
                if let dict = item as? [String: Any] {
                    print(dict)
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
        
        let rule = DynamicCastRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        // Should detect 3 casts as a pattern
        XCTAssertEqual(violations.count, 3, "Should detect all 3 casts when pattern threshold is reached")
        XCTAssertEqual(violations.first?.ruleId, "dynamic-cast")
    }
    
    func testSingleCastIsAllowed() async throws {
        let source = """
        func getValue(_ value: Any) -> String? {
            return value as? String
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
        
        let rule = DynamicCastRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0)
    }
}
