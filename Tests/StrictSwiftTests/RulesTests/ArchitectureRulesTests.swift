import XCTest
@testable import SwiftAssistCore
import SwiftSyntax
import SwiftParser

/// Tests for EnhancedGodClassRule
final class EnhancedGodClassRuleUnitTests: XCTestCase {

    func testSingleSizeMetricDoesNotImplyGodObjectByDefault() async throws {
        let methods = (1...20).map { "    func method\($0)() {}" }.joined(separator: "\n")
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/CohesiveVisitor.swift"),
            source: """
            class CohesiveVisitor {
            \(methods)
            }
            """
        )

        let violations = await EnhancedGodClassRule().analyze(
            sourceFile,
            in: AnalysisContext(
                sourceFiles: [sourceFile],
                workspace: URL(fileURLWithPath: "/tmp"),
                configuration: Configuration()
            )
        )

        XCTAssertTrue(violations.isEmpty, "One size metric is not evidence of unrelated responsibilities")
    }

    func testCorrelatedScaleMetricsDoNotImplyGodObjectByDefault() async throws {
        let bodyPadding = (1...15).map { "        _ = \($0)" }.joined(separator: "\n")
        let methods = (1...40).map { index in
            """
                func visit\(index)() {
            \(bodyPadding)
                }
            """
        }.joined(separator: "\n")
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/LargeCohesiveVisitor.swift"),
            source: """
            class LargeCohesiveVisitor {
            \(methods)
            }
            """
        )

        let violations = await EnhancedGodClassRule().analyze(
            sourceFile,
            in: AnalysisContext(
                sourceFiles: [sourceFile],
                workspace: URL(fileURLWithPath: "/tmp"),
                configuration: Configuration()
            )
        )

        XCTAssertTrue(
            violations.isEmpty,
            "Method and line counts both measure implementation scale and do not independently prove broad responsibility"
        )
    }

    func testCorroboratedMetricsProduceOneReviewLead() async throws {
        let methods = (1...20).map { "    func method\($0)() {}" }.joined(separator: "\n")
        let properties = (1...16).map { "    let dependency\($0): Service\($0)" }.joined(separator: "\n")
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Coordinator.swift"),
            source: """
            class Coordinator {
            \(properties)
            \(methods)
            }
            """
        )

        let violations = await EnhancedGodClassRule().analyze(
            sourceFile,
            in: AnalysisContext(
                sourceFiles: [sourceFile],
                workspace: URL(fileURLWithPath: "/tmp"),
                configuration: Configuration()
            )
        )

        XCTAssertEqual(violations.count, 1, "Corroborating metrics should form one architectural review lead")
        XCTAssertEqual(violations.first?.supportingContext["exceededMetricCount"], "3")
        XCTAssertEqual(violations.first?.supportingContext["evidenceDimensionCount"], "3")
        XCTAssertEqual(
            violations.first?.supportingContext["evidenceDimensions"],
            "collaboratorBreadth,implementationScale,stateBreadth"
        )
    }
    
    func testDetectsClassWithTooManyMethods() async throws {
        var methods = ""
        for i in 1...20 {
            methods += "    func method\(i)() {}\n"
        }
        
        let sourceCode = """
        class GodClass {
        \(methods)}
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = EnhancedGodClassRule()
        var configuration = Configuration()
        configuration.setRuleParameter("god-class", "minimumExceededMetrics", value: 1)
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: configuration
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertFalse(violations.isEmpty, "Should detect god class with many methods")
        XCTAssertEqual(violations.first?.ruleId, "god-class")
        XCTAssertEqual(violations.first?.category, .architecture)
    }

    func testDescriptorPublishesCorroborationDefault() throws {
        let options = Dictionary(uniqueKeysWithValues: EnhancedGodClassRule().descriptor.options.map {
            ($0.name, $0.defaultValue?.asString)
        })

        XCTAssertEqual(options["minimumExceededMetrics"], "2")
    }
    
    func testNoFalsePositiveOnSmallClass() async throws {
        let sourceCode = """
        class SmallClass {
            var name: String = ""
            var age: Int = 0
            
            func greet() {
                print("Hello, \\(name)")
            }
            
            func birthday() {
                age += 1
            }
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = EnhancedGodClassRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag small, well-designed class")
    }
}

/// Tests for CircularDependencyRule
final class CircularDependencyRuleUnitTests: XCTestCase {
    
    func testNoFalsePositiveOnLinearDependencies() async throws {
        let sourceCode = """
        class A {
            var b: B?
        }
        
        class B {
            var c: C?
        }
        
        class C {
            var value: Int = 0
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = CircularDependencyGraphRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag linear dependencies")
    }
}

/// Tests for GlobalStateRule
final class GlobalStateRuleUnitTests: XCTestCase {
    
    func testDetectsGlobalMutableState() async throws {
        let sourceCode = """
        var globalCounter = 0
        
        func increment() {
            globalCounter += 1
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = GlobalStateRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThanOrEqual(violations.count, 1, "Should detect global mutable state")
        XCTAssertEqual(violations.first?.ruleId, "global-state")
    }
    
    func testNoFalsePositiveOnGlobalConstants() async throws {
        let sourceCode = """
        let appVersion = "1.0.0"
        let maxRetries = 3
        
        struct Config {
            static let timeout: TimeInterval = 30
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = GlobalStateRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag global constants")
    }
}

/// Tests for EnhancedLayeredDependenciesRule
final class EnhancedLayeredDependenciesRuleUnitTests: XCTestCase {
    
    func testRuleInitializes() async throws {
        let rule = EnhancedLayeredDependenciesRule()
        XCTAssertEqual(rule.id, "layered-dependencies")
        XCTAssertEqual(rule.category, .architecture)
    }
    
    func testAnalyzesWithoutCrash() async throws {
        let sourceCode = """
        import Foundation
        import UIKit
        
        class ViewController {
            func viewDidLoad() {}
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = EnhancedLayeredDependenciesRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        // Should not crash
        let violations = await rule.analyze(sourceFile, in: context)
        XCTAssertNotNil(violations)
    }
}
