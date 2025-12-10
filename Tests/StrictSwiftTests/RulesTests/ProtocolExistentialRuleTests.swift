import XCTest
@testable import StrictSwiftCore
import SwiftSyntax
import SwiftParser

/// Tests for ProtocolExistentialRule
final class ProtocolExistentialRuleTests: XCTestCase {
    
    // MARK: - Detection Tests
    
    func testDetectsAnyProtocolInVariable() async throws {
        let sourceCode = """
        func example() {
            var x: any Codable = 42
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 1, "Should detect any Codable in variable")
        XCTAssertEqual(violations.first?.ruleId, "protocol-existential")
        XCTAssertEqual(violations.first?.category, .performance)
        XCTAssertEqual(violations.first?.severity, .info)
        XCTAssertTrue(violations.first?.message.contains("any Codable") ?? false)
    }
    
    func testDetectsAnyProtocolInParameter() async throws {
        let sourceCode = """
        func foo(x: any Codable) {
            print(x)
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 1, "Should detect any Codable in parameter")
        XCTAssertTrue(violations.first?.message.contains("any Codable") ?? false)
    }
    
    func testDetectsAnyProtocolInReturnType() async throws {
        let sourceCode = """
        func foo() -> any Codable {
            return 42
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 1, "Should detect any Codable in return type")
        XCTAssertTrue(violations.first?.message.contains("any Codable") ?? false)
    }
    
    func testDetectsAnyProtocolInProperty() async throws {
        let sourceCode = """
        class MyClass {
            var data: any Codable
            
            init(data: any Codable) {
                self.data = data
            }
        }
        """
        
        let violations = await analyze(sourceCode)
        
        // Should detect property and parameter (2 violations)
        XCTAssertGreaterThanOrEqual(violations.count, 2, "Should detect any Codable in property and parameter")
        XCTAssertTrue(violations.allSatisfy { $0.ruleId == "protocol-existential" })
    }
    
    func testDetectsAnyProtocolInTypealias() async throws {
        let sourceCode = """
        typealias MyType = any Codable
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 1, "Should detect any Codable in typealias")
        XCTAssertTrue(violations.first?.message.contains("any Codable") ?? false)
    }
    
    // MARK: - False Positive Prevention Tests
    
    func testDoesNotFlagSomeProtocol() async throws {
        let sourceCode = """
        struct ContentView {
            var body: some View {
                Text("Hello")
            }
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 0, "Should not flag 'some View' (opaque types are good)")
    }
    
    func testDoesNotFlagArrayOfExistentials() async throws {
        let sourceCode = """
        func example() {
            let items: [any Codable] = [1, "string", true]
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 0, "Should not flag array of existentials (heterogeneous collections need them)")
    }
    
    func testDoesNotFlagOptionalExistentials() async throws {
        let sourceCode = """
        func example() {
            var value: (any Codable)? = nil
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 0, "Should not flag optional existentials")
    }
    
    func testDoesNotFlagProtocolComposition() async throws {
        let sourceCode = """
        func example() {
            var value: any Codable & Sendable = 42
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 0, "Should not flag protocol composition (generics can't easily express this)")
    }
    
    func testDoesNotFlagConcreteTypes() async throws {
        let sourceCode = """
        func example() {
            let x: String = "test"
            let y: Int = 42
            let z: MyClass = MyClass()
        }
        
        class MyClass {}
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 0, "Should not flag concrete types")
    }
    
    // MARK: - Multiple Violations Test
    
    func testMultipleViolations() async throws {
        let sourceCode = """
        class DataHandler {
            var storage: any Codable
            
            func process(input: any Codable) -> any Codable {
                return input
            }
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 3, "Should detect 3 existential usages: property, parameter, return type")
        XCTAssertTrue(violations.allSatisfy { $0.ruleId == "protocol-existential" })
        XCTAssertTrue(violations.allSatisfy { $0.severity == .info })
    }
    
    // MARK: - Edge Cases
    
    func testDetectsMultipleProtocols() async throws {
        let sourceCode = """
        func example() {
            var a: any Equatable = 1
            var b: any Hashable = "test"
            var c: any Comparable = 3.14
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 3, "Should detect 3 different existential protocols")
    }
    
    func testDoesNotFlagDictionaryWithExistentials() async throws {
        let sourceCode = """
        func example() {
            let dict: [String: any Codable] = ["key": 42]
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 0, "Should not flag dictionary value type with existential")
    }
    
    func testMixedScenario() async throws {
        let sourceCode = """
        class DataProcessor {
            // Should flag - stored property
            var current: any Codable
            
            // Should not flag - array of existentials (heterogeneous collection)
            var items: [any Codable] = []
            
            // Should flag - parameter
            func process(_ input: any Codable) {
                print(input)
            }
            
            // Should not flag - optional existential
            func optionalProcess(_ input: (any Codable)?) {
                print(input ?? "nil")
            }
            
            // Should not flag - some is opaque type
            func makeView() -> some View {
                Text("Hello")
            }
        }
        """
        
        let violations = await analyze(sourceCode)
        
        // Should flag: property 'current' and parameter 'input' in process() = 2 violations
        XCTAssertEqual(violations.count, 2, "Should detect only inappropriate existential usages")
        XCTAssertTrue(violations.allSatisfy { $0.severity == .info })
    }
    
    func testGenericAlternativeSuggestion() async throws {
        let sourceCode = """
        func process(value: any Codable) {
            print(value)
        }
        """
        
        let violations = await analyze(sourceCode)
        
        XCTAssertEqual(violations.count, 1)
        let message = violations.first?.message ?? ""
        XCTAssertTrue(message.contains("generics"), "Message should suggest using generics")
        XCTAssertTrue(message.contains("performance"), "Message should mention performance")
        XCTAssertTrue(message.contains("type safety"), "Message should mention type safety")
    }
    
    // MARK: - Helper Methods
    
    private func analyze(_ sourceCode: String) async -> [Violation] {
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = ProtocolExistentialRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        return await rule.analyze(sourceFile, in: context)
    }
}
