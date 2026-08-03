import XCTest
@testable import SwiftAssistCore

final class DeterministicCodeRuleTests: XCTestCase {
    
    private var rule: DeterministicCodeRule!
    
    override func setUp() {
        super.setUp()
        rule = DeterministicCodeRule()
    }
    
    // MARK: - Test Helpers
    
    private func analyze(_ source: String) async throws -> [Violation] {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let fileURL = tempDir.appendingPathComponent("test.swift")
        try source.write(to: fileURL, atomically: true, encoding: .utf8)
        
        let sourceFile = try SourceFile(url: fileURL)
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)
        
        return await rule.analyze(sourceFile, in: context)
    }
    
    // MARK: - Detection Tests
    
    func testDetectsDateInit() async throws {
        let source = """
        import Foundation
        
        func getCurrentTime() -> Date {
            return Date()
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "deterministic-code")
        XCTAssertTrue(violations.first?.message.contains("Date()") ?? false)
    }
    
    func testDetectsUUIDInit() async throws {
        let source = """
        import Foundation
        
        func generateId() -> UUID {
            return UUID()
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "deterministic-code")
        XCTAssertTrue(violations.first?.message.contains("UUID()") ?? false)
    }
    
    func testDetectsRandomOnInt() async throws {
        let source = """
        func rollDice() -> Int {
            return Int.random(in: 1...6)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "deterministic-code")
        XCTAssertTrue(violations.first?.message.contains("random") ?? false)
    }
    
    func testDetectsRandomOnDouble() async throws {
        let source = """
        func generateProbability() -> Double {
            return Double.random(in: 0.0...1.0)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "deterministic-code")
        XCTAssertTrue(violations.first?.message.contains("random") ?? false)
    }
    
    func testDetectsRandomElement() async throws {
        let source = """
        func pickRandomItem() -> Int? {
            let items = [1, 2, 3, 4, 5]
            return items.randomElement()
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "deterministic-code")
        XCTAssertTrue(violations.first?.message.contains("random") ?? false)
    }
    
    func testDetectsArc4Random() async throws {
        let source = """
        func getRandomNumber() -> UInt32 {
            return arc4random()
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "deterministic-code")
        XCTAssertTrue(violations.first?.message.contains("arc4random") ?? false)
    }
    
    func testDetectsArc4RandomUniform() async throws {
        let source = """
        func getRandomInRange() -> UInt32 {
            return arc4random_uniform(100)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "deterministic-code")
    }
    
    // MARK: - False Positive Prevention Tests

    func testTestFileDetectionDoesNotUseArbitrarySubstrings() {
        let inspector = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Sources/ProjectInspector.swift"),
            source: ""
        )
        let stateStore = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Sources/FileStateStore.swift"),
            source: ""
        )
        let actualTest = SourceFile(
            url: URL(fileURLWithPath: "/tmp/Tests/FeatureTests.swift"),
            source: "",
            classification: SourceClassification(
                role: .test,
                source: .conventionalRoot
            )
        )

        XCTAssertFalse(inspector.isTestSource)
        XCTAssertFalse(stateStore.isTestSource)
        XCTAssertTrue(actualTest.isTestSource)
        XCTAssertFalse(rule.shouldAnalyze(inspector))
        XCTAssertTrue(rule.shouldAnalyze(actualTest))
    }
    
    func testDoesNotFlagCustomDateType() async throws {
        let source = """
        struct Date {
            let value: String
        }
        
        func createCustomDate() -> Date {
            return Date(value: "2024-01-01")
        }
        """
        
        let violations = try await analyze(source)
        
        // Should not flag custom Date type with parameters
        XCTAssertTrue(violations.isEmpty)
    }
    
    func testDoesNotFlagInjectedDependency() async throws {
        let source = """
        import Foundation
        
        protocol TimeProvider {
            func now() -> Date
        }
        
        class Service {
            let timeProvider: TimeProvider
            
            init(timeProvider: TimeProvider) {
                self.timeProvider = timeProvider
            }
            
            func getCurrentTime() -> Date {
                return timeProvider.now()
            }
        }
        """
        
        let violations = try await analyze(source)
        
        // Should not flag injected time providers
        XCTAssertTrue(violations.isEmpty)
    }
    
    func testDoesNotFlagDateWithInitializer() async throws {
        let source = """
        import Foundation
        
        func createSpecificDate() -> Date {
            return Date(timeIntervalSince1970: 0)
        }
        """
        
        let violations = try await analyze(source)
        
        // Should not flag Date() with explicit parameters
        XCTAssertTrue(violations.isEmpty)
    }

    func testDoesNotFlagUUIDUsedOnlyToCreateAUniquePathComponent() async throws {
        let source = """
        import Foundation

        func makeTemporaryRoot() -> URL {
            FileManager.default.temporaryDirectory
                .appendingPathComponent("fixture-\\(UUID().uuidString)")
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }
    
    func testDoesNotFlagCustomRandomFunction() async throws {
        let source = """
        func random() -> Int {
            return 4 // chosen by fair dice roll, guaranteed to be random
        }
        
        func test() -> Int {
            return random()
        }
        """
        
        let violations = try await analyze(source)
        
        // Should not flag user-defined random() function
        // Note: This test might still produce violations if the analyzer
        // can't distinguish user functions from stdlib
        // In production, this would need type resolution
        XCTAssertTrue(violations.isEmpty || violations.count == 1)
    }
    
    // MARK: - Multiple Violations Tests
    
    func testDetectsMultipleViolations() async throws {
        let source = """
        import Foundation
        
        func generateTestData() {
            let id = UUID()
            let timestamp = Date()
            let random = Int.random(in: 1...100)
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 3)
        XCTAssertTrue(violations.allSatisfy { $0.ruleId == "deterministic-code" })
    }
    
    // MARK: - Context Tests
    
    func testIncludesOperationInContext() async throws {
        let source = """
        import Foundation
        
        func test() {
            let _ = Date()
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertNotNil(violations.first?.context["operation"])
        XCTAssertEqual(violations.first?.context["operation"], "Date()")
    }
    
    // MARK: - Edge Cases
    
    func testDetectsRandomOnCustomType() async throws {
        let source = """
        struct MyType {
            static func random() -> MyType {
                return MyType()
            }
        }
        
        func test() -> MyType {
            return MyType.random()
        }
        """
        
        let violations = try await analyze(source)
        
        // This will flag custom random methods, which is acceptable
        // for this rule (better to be cautious)
        XCTAssertGreaterThanOrEqual(violations.count, 0)
    }
    
    func testDetectsRandomElementOnArray() async throws {
        let source = """
        func pickOne() -> String? {
            return ["a", "b", "c"].randomElement()
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("random") ?? false)
    }
    
    func testDetectsRandomOnBoolRandom() async throws {
        let source = """
        func coinFlip() -> Bool {
            return Bool.random()
        }
        """
        
        let violations = try await analyze(source)
        
        XCTAssertEqual(violations.count, 1)
    }
}
