import XCTest
@testable import SwiftAssistCore
import Foundation

final class SwallowedErrorFixTests: XCTestCase {
    
    func testSwallowedErrorRuleGeneratesStructuredFixes() async throws {
        let source = """
        func test() {
            do {
                try something()
            } catch {
            }
        }
        """

        let sourceFile = try createSourceFile(content: source, filename: "test.swift")
        let context = createAnalysisContext(sourceFile: sourceFile)
        let rule = SwallowedErrorRule()

        let violations = await rule.analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 1, "Expected 1 violation")
        let violation = violations[0]
        
        XCTAssertTrue(violation.hasStructuredSuggestions, "Violation should have a review-required suggestion")
        
        let fix = violation.structuredFixes[0]
        XCTAssertEqual(fix.title, "Add TODO comment")
        
        // Review-required suggestions cannot bypass the empty v2 allowlist.
        let applier = FixApplier()
        do {
            _ = try await applier.apply(fix: fix, to: source)
            XCTFail("Expected review-required fix to be rejected")
        } catch FixError.notAllowlisted(let ruleId) {
            XCTAssertEqual(ruleId, "swallowed-error")
        }
    }

    func testDocumentedBestEffortAndExpectedPatternCatchesAreNotFlagged() async throws {
        let source = """
        func bestEffort() {
            do {
                try something()
            } catch {
                // Best-effort cleanup must not replace the primary result.
            }

            do {
                try something()
            } catch ExpectedError.cancelled {
            }
        }
        """
        let sourceFile = try createSourceFile(content: source, filename: "IntentionalCatch.swift")
        let context = createAnalysisContext(sourceFile: sourceFile)

        let violations = await SwallowedErrorRule().analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 0)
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
