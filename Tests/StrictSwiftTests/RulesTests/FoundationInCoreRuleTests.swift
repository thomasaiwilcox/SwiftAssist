import XCTest
@testable import SwiftAssistCore

final class FoundationInCoreRuleTests: XCTestCase {
    
    func testFoundationImportInCoreModule() async throws {
        let source = """
        import Foundation
        
        struct User {
            let id: UUID
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        // Create a Core module structure
        let coreDir = tempDir.appendingPathComponent("Sources/Core")
        try FileManager.default.createDirectory(at: coreDir, withIntermediateDirectories: true)
        
        let fileURL = coreDir.appendingPathComponent("User.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        var config = Configuration.loadCritical()
        config.enableRule("foundation-in-core", enabled: true)
        config.setRuleParameter("foundation-in-core", "forbiddenModules", value: ["Foundation"])
        config.setRuleParameter("foundation-in-core", "restrictedPathComponents", value: ["Core"])
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = FoundationInCoreRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "foundation-in-core")
        XCTAssertTrue(violations.first?.message.contains("Foundation") ?? false)
    }
    
    func testFoundationImportInInfrastructureIsAllowed() async throws {
        let source = """
        import Foundation
        
        class APIClient {
            func fetch() { }
        }
        """
        
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        // Create Infrastructure module
        let infraDir = tempDir.appendingPathComponent("Sources/Infrastructure")
        try FileManager.default.createDirectory(at: infraDir, withIntermediateDirectories: true)
        
        let fileURL = infraDir.appendingPathComponent("APIClient.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        var config = Configuration.loadCritical()
        config.enableRule("foundation-in-core", enabled: true)
        config.setRuleParameter("foundation-in-core", "forbiddenModules", value: ["Foundation"])
        config.setRuleParameter("foundation-in-core", "restrictedPathComponents", value: ["Core"])
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        let rule = FoundationInCoreRule()
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0)
    }
}
