import XCTest
@testable import StrictSwiftCore

final class CriticalSectionAwaitRuleTests: XCTestCase {
    private var rule: CriticalSectionAwaitRule!
    
    override func setUp() {
        super.setUp()
        rule = CriticalSectionAwaitRule()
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
    
    func testDetectsAwaitInLock() async throws {
        let source = """
        import Foundation
        
        class Counter {
            private let lock = NSLock()
            private var value = 0
            
            func increment() async {
                lock.lock()
                await someAsyncOperation()
                lock.unlock()
            }
            
            func someAsyncOperation() async {}
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("Await call"))
        XCTAssertEqual(violations[0].severity, .error)
    }
    
    func testDoesNotFlagAwaitOutsideLock() async throws {
        let source = """
        import Foundation
        
        class Counter {
            private let lock = NSLock()
            private var value = 0
            
            func increment() async {
                await someAsyncOperation()
                lock.lock()
                value += 1
                lock.unlock()
            }
            
            func someAsyncOperation() async {}
        }
        """
        
        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 0)
    }
}
