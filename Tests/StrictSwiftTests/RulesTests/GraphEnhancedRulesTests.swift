import XCTest
@testable import StrictSwiftCore

/// Tests for graph-enhanced rules
final class GraphEnhancedRulesTests: XCTestCase {
    
    // MARK: - CouplingMetricsRule Tests
    
    func testCouplingMetricsRuleMetadata() {
        let rule = CouplingMetricsRule()
        XCTAssertEqual(rule.id, "coupling-metrics")
        XCTAssertEqual(rule.category, .architecture)
        XCTAssertFalse(rule.enabledByDefault)
    }
    
    func testCouplingMetricsRuleDisabledWithoutConfig() async throws {
        let rule = CouplingMetricsRule()
        
        let source = """
        class TestClass {
            func doSomething() {}
        }
        """
        
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/test/TestClass.swift"),
            source: source,
            moduleName: "TestModule"
        )
        
        let config = Configuration() // useEnhancedRules defaults to false
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/test"),
            configuration: config
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        XCTAssertTrue(violations.isEmpty)
    }
    
    // MARK: - CircularDependencyGraphRule Tests
    
    func testCircularDependencyGraphRuleMetadata() {
        let rule = CircularDependencyGraphRule()
        XCTAssertEqual(rule.id, "circular-dependency")
        XCTAssertEqual(rule.category, .architecture)
        XCTAssertEqual(rule.defaultSeverity, .error)
        XCTAssertFalse(rule.enabledByDefault)
    }
}
