import XCTest
@testable import StrictSwiftCore
import SwiftSyntax

final class UnsafeDocumentationDebugTests: XCTestCase {
    
    func testDebugTrivia() async throws {
        let source = """
        func example() {
            let value: Any = "hello"
            let result = value as! String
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
        
        let rule = UnsafeDocumentationRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        print("\n=== Rule Analysis Result ===")
        print("Violations count: \(violations.count)")
        for (i, v) in violations.enumerated() {
            print("Violation \(i): \(v.message)")
        }
    }
}
