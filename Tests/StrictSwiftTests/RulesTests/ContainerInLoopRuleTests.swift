import XCTest
@testable import StrictSwiftCore

final class ContainerInLoopRuleTests: XCTestCase {
    private var rule: ContainerInLoopRule!
    
    override func setUp() {
        super.setUp()
        rule = ContainerInLoopRule()
    }
    
    private func analyze(_ source: String) async throws -> [Violation] {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        return await rule.analyze(sourceFile, in: context)
    }
    
    func testDetectsArrayLiteralInLoop() async throws {
        let source = """
        func process() {
            for i in 0..<10 {
                let array = [1, 2, 3]
            }
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("Array"))
    }
    
    func testDoesNotFlagContainerOutsideLoop() async throws {
        let source = """
        func process() {
            let array = [1, 2, 3]
            for i in 0..<10 {
                print(array)
            }
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 0)
    }
}
