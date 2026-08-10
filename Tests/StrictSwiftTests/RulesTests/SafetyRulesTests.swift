import XCTest
@testable import SwiftAssistCore
import SwiftSyntax
import SwiftParser

/// Tests for ForceUnwrapRule
final class ForceUnwrapRuleUnitTests: XCTestCase {
    
    func testDetectsForceUnwrap() async throws {
        let sourceCode = """
        let value: String? = "hello"
        let unwrapped = value!
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = ForceUnwrapRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1, "Should detect one force unwrap")
        XCTAssertEqual(violations.first?.ruleId, "force-unwrap")
        XCTAssertEqual(violations.first?.category, .safety)
    }
    
    func testNoFalsePositivesOnOptionalBinding() async throws {
        let sourceCode = """
        let value: String? = "hello"
        if let unwrapped = value {
            print(unwrapped)
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = ForceUnwrapRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag optional binding")
    }
    
    func testDetectsMultipleForceUnwraps() async throws {
        let sourceCode = """
        let a: Int? = 1
        let b: String? = "test"
        let x = a!
        let y = b!
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = ForceUnwrapRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 2, "Should detect both force unwraps")
    }
}

/// Tests for ForceTryRule
final class ForceTryRuleUnitTests: XCTestCase {
    
    func testDetectsForceTry() async throws {
        let sourceCode = """
        func mayThrow() throws -> String { "hello" }
        let result = try! mayThrow()
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = ForceTryRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1, "Should detect one force try")
        XCTAssertEqual(violations.first?.ruleId, "force-try")
    }
    
    func testNoFalsePositivesOnRegularTry() async throws {
        let sourceCode = """
        func mayThrow() throws -> String { "hello" }
        do {
            let result = try mayThrow()
        } catch {
            print(error)
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = ForceTryRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag regular try")
    }
}

/// Tests for FatalErrorRule
final class FatalErrorRuleUnitTests: XCTestCase {
    
    func testDetectsFatalError() async throws {
        let sourceCode = """
        func doSomething() {
            fatalError("This should never happen")
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = FatalErrorRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1, "Should detect fatalError")
        XCTAssertEqual(violations.first?.ruleId, "fatal-error")
    }
    
    func testDetectsPreconditionFailure() async throws {
        let sourceCode = """
        func validate(_ condition: Bool) {
            if !condition {
                preconditionFailure("Condition failed")
            }
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = FatalErrorRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThanOrEqual(violations.count, 1, "Should detect preconditionFailure")
        XCTAssertEqual(violations.first?.evidence, .advisory)
        XCTAssertFalse(violations.first?.gateable ?? true)
        XCTAssertEqual(violations.first?.context["terminationKind"], "precondition-contract")
        XCTAssertFalse(violations.first?.suggestedFixes.joined().contains("Use a precondition") ?? true)
    }

    func testCollectionIndexInvariantIsAdvisoryThroughRuleEngine() async throws {
        let sourceCode = """
        struct WindowCollection<Base: Collection>: Collection {
            typealias Index = Base.Index
            let base: Base
            var startIndex: Index { base.startIndex }
            var endIndex: Index { base.endIndex }
            subscript(position: Index) -> Element {
                guard position != endIndex else { fatalError("Index out of bounds") }
                return base[position]
            }
            func index(after i: Index) -> Index { base.index(after: i) }
        }
        """
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/WindowCollection.swift"),
            source: sourceCode
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: configuration
        )
        let engine = try RuleEngine(rules: [FatalErrorRule()])

        let violations = await engine.analyze(
            sourceFile,
            in: context,
            configuration: configuration
        )

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.evidence, .advisory)
        XCTAssertFalse(violations.first?.gateable ?? true)
        XCTAssertEqual(violations.first?.context["terminationContext"], "collection-invariant")
    }

    func testOrdinaryFatalErrorRemainsDeterministicThroughRuleEngine() async throws {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Service.swift"),
            source: "func load() { fatalError(\"Missing service\") }"
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: configuration
        )
        let engine = try RuleEngine(rules: [FatalErrorRule()])

        let violations = await engine.analyze(
            sourceFile,
            in: context,
            configuration: configuration
        )

        XCTAssertEqual(violations.first?.evidence, .deterministic)
        XCTAssertTrue(violations.first?.gateable == true)
        XCTAssertEqual(violations.first?.context["terminationKind"], "unrecoverable")
    }

    func testUnrelatedSwitchInCollectionTypeRemainsDeterministic() async throws {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/CacheCollection.swift"),
            source: """
            struct CacheCollection: Collection {
                typealias Index = Int
                let values: [Int]
                var startIndex: Int { values.startIndex }
                var endIndex: Int { values.endIndex }
                subscript(position: Int) -> Int { values[position] }
                func index(after i: Int) -> Int { values.index(after: i) }
                func decode(mode: Int) -> Int {
                    switch mode {
                    case 0: return 0
                    default: fatalError("Unsupported mode")
                    }
                }
            }
            """
        )
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: configuration
        )
        let engine = try RuleEngine(rules: [FatalErrorRule()])

        let violations = await engine.analyze(
            sourceFile,
            in: context,
            configuration: configuration
        )

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.evidence, .deterministic)
        XCTAssertTrue(violations.first?.gateable == true)
        XCTAssertNil(violations.first?.context["terminationContext"])
    }
}

/// Tests for PrintInProductionRule
final class PrintInProductionRuleUnitTests: XCTestCase {
    
    func testDetectsPrint() async throws {
        let sourceCode = """
        func process() {
            print("Debug message")
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = PrintInProductionRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 1, "Should detect print statement")
        XCTAssertEqual(violations.first?.ruleId, "print-in-production")
    }
    
    func testDetectsDump() async throws {
        let sourceCode = """
        let data = ["key": "value"]
        dump(data)
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = PrintInProductionRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThanOrEqual(violations.count, 1, "Should detect dump call")
    }
}

/// Tests for MutableStaticRule
final class MutableStaticRuleUnitTests: XCTestCase {
    
    func testDetectsMutableStatic() async throws {
        let sourceCode = """
        class Config {
            static var shared = Config()
            var value: Int = 0
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = MutableStaticRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertGreaterThanOrEqual(violations.count, 1, "Should detect mutable static")
        XCTAssertEqual(violations.first?.ruleId, "mutable-static")
    }
    
    func testNoFalsePositivesOnStaticLet() async throws {
        let sourceCode = """
        struct Constants {
            static let maxRetries = 3
            static let timeout: TimeInterval = 30
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = MutableStaticRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        XCTAssertEqual(violations.count, 0, "Should not flag static let")
    }
}
