import XCTest
import Foundation
@testable import SwiftAssistCore

final class FireAndForgetTaskRuleTests: XCTestCase {
    
    /// Test that the rule detects unhandled Task {}
    func testDetectsUnhandledTask() async throws {
        let source = """
        class MyService {
            func trigger() {
                Task {
                    try await performWork()
                }
            }
            
            func performWork() async throws {}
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
        
        let rule = FireAndForgetTaskRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect unhandled Task")
        XCTAssertTrue(violations.contains { $0.message.contains("Task") && $0.message.contains("not stored") })
    }
    
    /// Test that the rule skips assigned Tasks
    func testSkipsAssignedTask() async throws {
        let source = """
        class MyService {
            var task: Task<Void, Never>?
            
            func trigger() {
                task = Task {
                    try? await performWork()
                }
            }
            
            func performWork() async throws {}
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
        
        let rule = FireAndForgetTaskRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag assigned Tasks")
    }

    func testSkipsAssignedTaskWithLongPropertyName() async throws {
        let source = """
        class ExportController {
            var encryptedExportTask: Task<Void, Never>?

            func start() {
                encryptedExportTask = Task {
                    await performWork()
                }
            }

            func performWork() async {}
        }
        """
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("Assignment.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)

        let sourceFile = try SourceFile(url: fileURL)
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: tempDir)
        let violations = await FireAndForgetTaskRule().analyze(sourceFile, in: context)

        XCTAssertTrue(violations.isEmpty)
    }
    
    /// Test that the rule skips awaited Tasks
    func testSkipsAwaitedTask() async throws {
        let source = """
        class MyService {
            func trigger() async {
                await Task {
                    try? await performWork()
                }.value
            }
            
            func performWork() async throws {}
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
        
        let rule = FireAndForgetTaskRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag awaited Tasks")
    }
    
    /// Test that the rule exempts SwiftUI .task modifier
    func testExemptsSwiftUITaskModifier() async throws {
        let source = """
        import SwiftUI
        
        struct MyView: View {
            var body: some View {
                Text("Hello")
                    .task {
                        await loadData()
                    }
            }
            
            func loadData() async {}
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
        
        let rule = FireAndForgetTaskRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag SwiftUI .task modifier")
    }
    
    /// Test that justification comments suppress violations
    func testJustificationCommentSuppressesViolation() async throws {
        let source = """
        class MyService {
            func trigger() {
                // fire-and-forget: background cleanup
                Task {
                    cleanup()
                }
            }
            
            func cleanup() {}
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
        
        let rule = FireAndForgetTaskRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should skip Task with justification comment")
    }
}
