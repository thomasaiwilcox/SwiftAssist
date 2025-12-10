import XCTest
import Foundation
@testable import StrictSwiftCore

final class StateObjectInitRuleTests: XCTestCase {
    
    /// Test that the rule detects @StateObject without private modifier
    func testDetectsStateObjectWithoutPrivate() async throws {
        let source = """
        import SwiftUI
        
        struct ContentView: View {
            @StateObject var viewModel = MyViewModel()
            
            var body: some View {
                Text("Hello")
            }
        }
        
        class MyViewModel: ObservableObject {}
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = StateObjectInitRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThan(violations.count, 0, "Should detect @StateObject without private")
        XCTAssertTrue(violations.contains { $0.message.contains("private") })
    }
    
    /// Test that the rule allows @StateObject with private modifier
    func testAllowsPrivateStateObject() async throws {
        let source = """
        import SwiftUI
        
        struct ContentView: View {
            @StateObject private var viewModel = MyViewModel()
            
            var body: some View {
                Text("Hello")
            }
        }
        
        class MyViewModel: ObservableObject {}
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = StateObjectInitRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should allow private @StateObject")
    }
    
    /// Test that the rule allows @StateObject without initialization
    func testAllowsStateObjectWithoutInit() async throws {
        let source = """
        import SwiftUI
        
        struct ContentView: View {
            @StateObject var viewModel: MyViewModel
            
            init(viewModel: MyViewModel) {
                _viewModel = StateObject(wrappedValue: viewModel)
            }
            
            var body: some View {
                Text("Hello")
            }
        }
        
        class MyViewModel: ObservableObject {}
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = StateObjectInitRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should allow @StateObject initialized in init")
    }
    
    /// Test that the rule only applies to View structs
    func testOnlyAppliesToViews() async throws {
        let source = """
        import SwiftUI
        
        struct NotAView {
            @StateObject var viewModel = MyViewModel()
        }
        
        class MyViewModel: ObservableObject {}
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCriticalCore()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = StateObjectInitRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should only apply to View structs")
    }
}
