import XCTest
@testable import StrictSwiftCore

final class VersionedTypeRuleTests: XCTestCase {
    private var rule: VersionedTypeRule!
    
    override func setUp() {
        super.setUp()
        rule = VersionedTypeRule()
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
    
    func testDetectsPublicDataModelWithoutVersioning() async throws {
        let source = """
        public struct UserModel {
            public var id: String
            public var name: String
            public var email: String
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("UserModel"))
        XCTAssertTrue(violations[0].message.contains("versioning"))
    }
    
    func testDoesNotFlagPrivateTypes() async throws {
        let source = """
        struct UserModel {
            var id: String
            var name: String
            var email: String
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 0)
    }
    
    func testDoesNotFlagTypesWithVersionProperty() async throws {
        let source = """
        public struct UserModel {
            public var version: Int
            public var id: String
            public var name: String
            public var email: String
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 0)
    }
}
