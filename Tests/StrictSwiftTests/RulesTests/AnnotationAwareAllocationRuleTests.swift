import XCTest
@testable import StrictSwiftCore

final class AnnotationAwareAllocationRuleTests: XCTestCase {
    
    func testDetectsAllocationInPerformanceCriticalCode() async throws {
        let source = """
        @PerformanceCritical
        func processItems() {
            let items = [1, 2, 3]  // Allocation in performance-critical code
            for item in items {
                print(item)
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
        context.addSourceFile(sourceFile)
        
        let rule = AnnotationAwareAllocationRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        // Should detect the array allocation in @PerformanceCritical code
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "annotation-aware-allocation")
        XCTAssertTrue(violations.first?.message.contains("@PerformanceCritical") ?? false)
    }
    
    func testIgnoresAllocationOutsideAnnotatedCode() async throws {
        let source = """
        func regularFunction() {
            let items = [1, 2, 3]  // No annotation, no violation
            for item in items {
                print(item)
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
        context.addSourceFile(sourceFile)
        
        let rule = AnnotationAwareAllocationRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        // No violations outside annotated code
        XCTAssertEqual(violations.count, 0)
    }
}
