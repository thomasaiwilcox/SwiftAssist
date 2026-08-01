import XCTest
import Foundation
@testable import StrictSwiftCore

final class ActorReentrancyIssueRuleTests: XCTestCase {
    
    /// Test that the rule detects state modification before await
    func testDetectsStateModificationBeforeAwait() async throws {
        let source = """
        actor MyActor {
            var counter = 0
            
            func increment() async {
                counter += 1
                await someAsyncWork()
                print(counter)
            }
            
            func someAsyncWork() async {}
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
        
        let rule = ActorReentrancyIssueRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect reentrancy issue")
        XCTAssertTrue(violations.contains { $0.message.contains("reentrancy") || $0.message.contains("reentered") })
    }
    
    /// Test that the rule allows safe patterns without usage after await
    func testAllowsSafePatternsWithoutUsageAfterAwait() async throws {
        let source = """
        actor MyActor {
            var counter = 0
            
            func increment() async {
                counter += 1
                await someAsyncWork()
                // No usage of counter after await
            }
            
            func someAsyncWork() async {}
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
        
        let rule = ActorReentrancyIssueRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag when property not used after await")
    }
    
    /// Test that the rule allows local variable pattern
    func testAllowsLocalVariablePattern() async throws {
        let source = """
        actor MyActor {
            var counter = 0
            
            func increment() async {
                let current = counter
                await someAsyncWork()
                print(current)
            }
            
            func someAsyncWork() async {}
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
        
        let rule = ActorReentrancyIssueRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag safe local variable pattern")
    }
    
    /// Test that the rule only applies to actors, not classes
    func testOnlyAppliesToActors() async throws {
        let source = """
        class MyClass {
            var counter = 0
            
            func increment() async {
                counter += 1
                await someAsyncWork()
                print(counter)
            }
            
            func someAsyncWork() async {}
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
        
        let rule = ActorReentrancyIssueRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag classes, only actors")
    }

    func testGuardExitMutationDoesNotFlowToLaterAwait() async throws {
        let source = """
        actor Session {
            var state = 0

            func unlock(enabled: Bool) async {
                guard enabled else {
                    state = -1
                    return
                }

                await authenticate()
                state = 1
            }

            func authenticate() async {}
        }
        """
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("Session.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)

        let sourceFile = try SourceFile(url: fileURL)
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: tempDir)
        let violations = await ActorReentrancyIssueRule().analyze(sourceFile, in: context)

        XCTAssertTrue(violations.isEmpty)
    }
}
