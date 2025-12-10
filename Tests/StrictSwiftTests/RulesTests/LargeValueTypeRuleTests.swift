import XCTest
@testable import StrictSwiftCore

final class LargeValueTypeRuleTests: XCTestCase {
    private var rule: LargeValueTypeRule!
    
    override func setUp() {
        super.setUp()
        rule = LargeValueTypeRule()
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
    
    func testDetectsLargeStructParameter() async throws {
        let source = """
        struct LargeStruct {
            var a: Int
            var b: Int
            var c: Int
            var d: Int
            var e: Int
            var f: Int
            var g: Int
            var h: Int
            var i: Int
        }
        
        func process(_ data: LargeStruct) {
            // ...
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("LargeStruct"))
    }
    
    func testDoesNotFlagSmallStruct() async throws {
        let source = """
        struct SmallStruct {
            var x: Int
            var y: Int
            var z: Int
        }
        
        func process(_ point: SmallStruct) {
            // ...
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 0)
    }
}
