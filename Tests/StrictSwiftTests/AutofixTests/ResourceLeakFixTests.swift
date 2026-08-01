import XCTest
@testable import SwiftAssistCore
import Foundation

final class ResourceLeakFixTests: XCTestCase {
    
    func testResourceLeakRuleGeneratesStructuredFixes() async throws {
        let source = """
        func test() {
            let file = FileHandle(forReadingAtPath: "path")
            // do something
        }
        """

        let sourceFile = try createSourceFile(content: source, filename: "test.swift")
        let context = createAnalysisContext(sourceFile: sourceFile)
        let rule = ResourceLeakRule()

        let violations = await rule.analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 1, "Expected 1 violation")
        let violation = violations[0]
        
        XCTAssertTrue(violation.hasStructuredSuggestions, "Violation should have a review-required suggestion")
        
        let fix = violation.structuredFixes[0]
        XCTAssertTrue(fix.title.contains("Add defer"), "Fix title should mention defer")
        
        // Review-required suggestions cannot bypass the empty v2 allowlist.
        let applier = FixApplier()
        do {
            _ = try await applier.apply(fix: fix, to: source)
            XCTFail("Expected review-required fix to be rejected")
        } catch FixError.notAllowlisted(let ruleId) {
            XCTAssertEqual(ruleId, "resource-leak")
        }
    }

    // MARK: - Helpers
    
    private func createSourceFile(content: String, filename: String) throws -> SourceFile {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        let fileURL = tempDir.appendingPathComponent(filename)
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        
        return try SourceFile(url: fileURL)
    }
    
    private func createAnalysisContext(sourceFile: SourceFile) -> AnalysisContext {
        let projectRoot = sourceFile.url.deletingLastPathComponent()
        let configuration = Configuration.loadCritical()
        return AnalysisContext(configuration: configuration, projectRoot: projectRoot)
    }
}
