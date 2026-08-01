import XCTest
import Foundation
@testable import StrictSwiftCore

final class WeakSelfCaptureRuleTests: XCTestCase {
    
    /// Test that the rule detects self capture in escaping closure
    func testDetectsSelfCaptureInEscapingClosure() async throws {
        let source = """
        class MyClass {
            var handler: (() -> Void)?
            
            func setup() {
                handler = {
                    self.doSomething()
                }
            }
            
            func doSomething() {}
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
        
        let rule = WeakSelfCaptureRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect self capture in escaping closure")
        XCTAssertTrue(violations.contains { $0.message.contains("self") && $0.message.contains("weak") })
    }
    
    /// Test that the rule skips closures with [weak self]
    func testSkipsClosureWithWeakSelf() async throws {
        let source = """
        class MyClass {
            var handler: (() -> Void)?
            
            func setup() {
                handler = { [weak self] in
                    self?.doSomething()
                }
            }
            
            func doSomething() {}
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
        
        let rule = WeakSelfCaptureRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag closures with [weak self]")
    }
    
    /// Test that the rule exempts non-escaping closures like map/filter
    func testExemptsNonEscapingClosures() async throws {
        let source = """
        class MyClass {
            func process(items: [Int]) {
                let results = items.map { item in
                    self.transform(item)
                }
            }
            
            func transform(_ value: Int) -> String {
                return "\\(value)"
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
        
        let rule = WeakSelfCaptureRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag non-escaping closures like map")
    }

    func testExemptsSynchronousWithLockClosure() async throws {
        let source = """
        class Store {
            let lock = NSLock()
            var values: [Int] = []

            func snapshot() -> [Int] {
                lock.withLock {
                    self.values
                }
            }
        }
        """
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("WithLock.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)

        let sourceFile = try SourceFile(url: fileURL)
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: tempDir)
        let violations = await WeakSelfCaptureRule().analyze(sourceFile, in: context)

        XCTAssertTrue(violations.isEmpty)
    }
    
    /// Test that the rule detects self capture in Task {}
    func testDetectsSelfCaptureInTask() async throws {
        let source = """
        class MyClass {
            func start() {
                Task {
                    self.doWork()
                }
            }
            
            func doWork() {}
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
        
        let rule = WeakSelfCaptureRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect self capture in Task")
        XCTAssertTrue(violations.contains { $0.message.contains("self") && $0.message.contains("weak") })
    }
    
    /// Test that the rule detects self capture in completion handlers
    func testDetectsSelfCaptureInCompletionHandler() async throws {
        let source = """
        class MyClass {
            func load(completion: @escaping () -> Void) {
                fetch { data in
                    self.process(data)
                    completion()
                }
            }
            
            func fetch(handler: @escaping (Data) -> Void) {}
            func process(_ data: Data) {}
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
        
        let rule = WeakSelfCaptureRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect self capture in completion handler")
    }
}
