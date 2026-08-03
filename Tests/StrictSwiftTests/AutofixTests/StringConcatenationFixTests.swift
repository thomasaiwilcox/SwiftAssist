import XCTest
@testable import SwiftAssistCore
import Foundation

final class StringConcatenationFixTests: XCTestCase {
    
    func testStringConcatenationLoopRuleDoesNotOfferUnprovenRewrite() async throws {
        let source = """
        func test() {
            var str = ""
            for i in 0..<10 {
                str = str + "a"
            }
        }
        """

        let sourceFile = try createSourceFile(content: source, filename: "test.swift")
        let context = createAnalysisContext(sourceFile: sourceFile)
        let rule = StringConcatenationLoopRule()

        let violations = await rule.analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 1, "Expected 1 violation")
        let violation = violations[0]
        
        XCTAssertFalse(violation.hasStructuredSuggestions)
        XCTAssertTrue(violation.structuredFixes.isEmpty)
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
        // Use Configuration with empty include list so temp files aren't filtered out
        let configuration = Configuration(
            profile: .critical,
            include: [],  // Empty means no filtering
            exclude: []
        )
        return AnalysisContext(configuration: configuration, projectRoot: projectRoot)
    }
}
