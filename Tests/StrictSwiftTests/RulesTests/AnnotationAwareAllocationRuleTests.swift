import XCTest
@testable import SwiftAssistCore

final class ConsolidatedAnnotationAwareAllocationTests: XCTestCase {
    
    func testDetectsAllocationInPerformanceCriticalCode() async throws {
        let source = """
        @PerformanceCritical
        func processItems() {
            for _ in 0..<3 {
                blackHole([1])
                blackHole([2])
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
        context.addSourceFile(sourceFile)
        
        let rule = RepeatedAllocationRule()
        let violations = await rule.analyze(sourceFile, in: context)

        let annotationAwareFindings = violations.filter {
            $0.message.contains("stricter threshold in @PerformanceCritical/@HotPath code")
        }
        XCTAssertFalse(annotationAwareFindings.isEmpty)
        XCTAssertTrue(annotationAwareFindings.allSatisfy { $0.ruleId == "repeated-allocation" })
    }
    
    func testIgnoresAllocationOutsideAnnotatedCode() async throws {
        let source = """
        func regularFunction() {
            for _ in 0..<3 {
                blackHole([1])
                blackHole([2])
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
        context.addSourceFile(sourceFile)
        
        let rule = RepeatedAllocationRule()
        let violations = await rule.analyze(sourceFile, in: context)

        XCTAssertFalse(violations.contains {
            $0.message.contains("stricter threshold in @PerformanceCritical/@HotPath code")
        })
    }
}
