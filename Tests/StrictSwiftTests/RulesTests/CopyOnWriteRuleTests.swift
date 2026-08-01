import XCTest
@testable import StrictSwiftCore

final class CopyOnWriteRuleTests: XCTestCase {
    private var rule: CopyOnWriteRule!
    
    override func setUp() {
        super.setUp()
        rule = CopyOnWriteRule()
    }
    
    private func analyze(_ source: String) async throws -> [Violation] {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        return await rule.analyze(sourceFile, in: context)
    }
    
    func testDetectsMutationOfSeveralCopyOnWriteBuffers() async throws {
        let source = """
        struct MyBuffer {
            var data: [Int]
            var labels: [String]
            var count: Int
            
            mutating func append(_ value: Int) {
                data.append(value)
            }
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("MyBuffer"))
    }
    
    func testDoesNotFlagSmallStructs() async throws {
        let source = """
        struct SmallStruct {
            var value: Int
            
            mutating func increment() {
                value += 1
            }
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 0)
    }

    func testDoesNotSuggestManualCopyOnWriteForOneCollection() async throws {
        let source = """
        struct Draft {
            var values: [Int]
            var count: Int

            mutating func append(_ value: Int) {
                values.append(value)
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }
}
