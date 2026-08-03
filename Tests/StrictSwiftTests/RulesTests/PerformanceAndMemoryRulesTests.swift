import XCTest
@testable import SwiftAssistCore
import SwiftSyntax
import SwiftParser

/// Tests for RepeatedAllocationRule
final class RepeatedAllocationRuleTests: XCTestCase {

    func testAllocationTrackerMarksLoopBodyAllocationsAsRepeated() throws {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/loop-allocation.swift"),
            source: """
            func process(_ values: [Int]) {
                for _ in values {
                    let bytes = Data()
                }
            }
            """
        )

        let allocation = try XCTUnwrap(AllocationTracker().analyze(sourceFile).allocations.first)

        XCTAssertTrue(allocation.isRepeated)
        XCTAssertEqual(allocation.loopContext, "for-in loop")
    }

    func testAllocationTrackerDoesNotAttributeForSequenceAllocationsToBody() throws {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/loop-sequence-allocation.swift"),
            source: """
            func process() {
                for value in makeValues([]) {
                    consume(value)
                }
            }
            """
        )

        let array = try XCTUnwrap(
            AllocationTracker().analyze(sourceFile).allocations.first {
                $0.allocationType == .array
            }
        )

        XCTAssertFalse(array.isRepeated)
        XCTAssertNil(array.loopContext)
    }

    func testAllocationTrackerMaintainsNestedLoopContextsAndExitsCleanly() {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/nested-loop-allocation.swift"),
            source: """
            func process(_ values: [Int], ready: Bool) {
                for _ in values {
                    while ready {
                        let inner = Data()
                    }
                    let outer: [Int] = []
                }
                repeat {
                    let repeated: [String: Int] = [:]
                } while ready
                let final = Data()
            }
            """
        )

        let allocations = AllocationTracker().analyze(sourceFile).allocations

        XCTAssertEqual(allocations.map(\.loopContext), [
            "while loop",
            "for-in loop",
            "repeat-while loop",
            nil
        ])
        XCTAssertEqual(allocations.map(\.isRepeated), [true, true, true, false])
    }

    func testRepeatedAllocationRuleDoesNotLeakFindingsAcrossFiles() async throws {
        let rule = RepeatedAllocationRule()
        let first = SourceFile(
            url: URL(fileURLWithPath: "/tmp/first.swift"),
            source: """
            func process(_ values: [Int]) {
                for _ in values {
                    let bytes = Data()
                }
            }
            """
        )
        let second = SourceFile(
            url: URL(fileURLWithPath: "/tmp/second.swift"),
            source: "func idle() {}\n"
        )
        let configuration = Configuration()

        _ = await rule.analyze(
            first,
            in: AnalysisContext(sourceFiles: [first], workspace: first.url.deletingLastPathComponent(), configuration: configuration)
        )
        let secondViolations = await rule.analyze(
            second,
            in: AnalysisContext(sourceFiles: [second], workspace: second.url.deletingLastPathComponent(), configuration: configuration)
        )

        XCTAssertTrue(secondViolations.isEmpty)
    }
    
    func testDetectsAllocationInLoop() async throws {
        let sourceCode = """
        func processItems() {
            for i in 0..<1000 {
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd"
                print(formatter.string(from: Date()))
            }
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = RepeatedAllocationRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        // Should detect allocation in loop
        XCTAssertFalse(violations.isEmpty, "Should detect allocation in loop")
        XCTAssertEqual(violations.first?.ruleId, "repeated-allocation")
        XCTAssertEqual(violations.first?.category, .performance)
    }
    
    func testNoFalsePositiveOnHoistedAllocation() async throws {
        let sourceCode = """
        func processItemsOptimized() {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            
            for i in 0..<1000 {
                print(formatter.string(from: Date()))
            }
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = RepeatedAllocationRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        // Hoisted allocation should be fine
        let loopAllocationViolations = violations.filter {
            $0.message.lowercased().contains("loop")
        }
        XCTAssertEqual(loopAllocationViolations.count, 0, "Should not flag hoisted allocation")
    }

    func testAggregatesThresholdExcessAtTheLoop() async throws {
        let sourceCode = """
        @PerformanceCritical
        func process(_ values: [Int]) {
            for _ in values {
                consume([])
                consume([:])
                consume([])
                consume([:])
                consume([])
            }
        }
        """
        let violations = await analyze(sourceCode)
        let aggregate = violations.filter { $0.message.hasPrefix("Loop contains") }

        XCTAssertEqual(aggregate.count, 1)
        XCTAssertEqual(aggregate.first?.location.line, 3)
        XCTAssertEqual(aggregate.first?.supportingContext["allocationCount"], "5")
        XCTAssertEqual(aggregate.first?.supportingContext["maximum"], "1")
    }

    func testNestedLoopsRetainIndependentAllocationContexts() async throws {
        let sourceCode = """
        @PerformanceCritical
        func process(_ values: [Int]) {
            for _ in values {
                consume([])
                for _ in values {
                    consume([])
                    consume([])
                    consume([])
                    consume([])
                }
                consume([])
                consume([])
                consume([])
            }
        }
        """
        let aggregate = await analyze(sourceCode).filter {
            $0.message.hasPrefix("Loop contains")
        }

        XCTAssertEqual(aggregate.map(\.location.line).sorted(), [3, 5])
        XCTAssertTrue(aggregate.allSatisfy {
            $0.supportingContext["allocationCount"] == "4"
        })
    }

    func testForSequenceAllocationsAreNotAttributedToLoopBody() async throws {
        let sourceCode = """
        func process() {
            for value in makeValues(String(), String(), String(), String()) {
                consume(value)
            }
        }
        """

        let violations = await analyze(sourceCode)
        XCTAssertFalse(violations.contains {
            $0.message.hasPrefix("Loop contains")
        })
    }

    func testLargeArrayLiteralOutsideLoopAbstains() async throws {
        let sourceCode = """
        let allowed = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]
        """

        let violations = await analyze(sourceCode)

        XCTAssertFalse(violations.contains { $0.message.contains("Large array literal") })
    }

    func testPerItemDataConstructionBelowThresholdDoesNotSuggestHoisting() async throws {
        let sourceCode = """
        import Foundation

        func read(_ urls: [URL]) {
            for url in urls {
                let data = try? Data(contentsOf: url)
                consume(data)
            }
        }
        """

        let violations = await analyze(sourceCode)

        XCTAssertTrue(violations.isEmpty)
    }

    func testReusableHelpersProduceOneLoopLevelFinding() async throws {
        let sourceCode = """
        import Foundation

        func decode(_ values: [Data]) {
            for value in values {
                let first = JSONDecoder()
                consume(try? first.decode(String.self, from: value))
                let second = JSONDecoder()
                consume(try? second.decode(String.self, from: value))
            }
        }
        """

        let violations = await analyze(sourceCode)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.location.line, 4)
        XCTAssertEqual(violations.first?.supportingContext["reusableAllocations"], "JSONDecoder")
    }

    func testUserDefinedFunctionNamedLikeReusableHelperAbstains() async throws {
        let sourceCode = """
        func JSONDecoder() -> Int { 0 }

        func decode(_ values: [Int]) {
            for _ in values {
                consume(JSONDecoder())
            }
        }
        """

        let violations = await analyze(sourceCode)

        XCTAssertTrue(violations.isEmpty)
    }

    func testMemberCallNamedLikeReusableHelperAbstains() async throws {
        let sourceCode = """
        struct DecoderFactory {
            func JSONDecoder() -> Int { 0 }
        }

        func decode(_ values: [Int], factory: DecoderFactory) {
            for _ in values {
                consume(factory.JSONDecoder())
            }
        }
        """

        let violations = await analyze(sourceCode)

        XCTAssertTrue(violations.isEmpty)
    }

    func testExplicitFoundationReusableHelperRemainsRecognized() async throws {
        let sourceCode = """
        import Foundation

        func decode(_ values: [Data]) {
            for value in values {
                let decoder = Foundation.JSONDecoder()
                consume(try? decoder.decode(String.self, from: value))
            }
        }
        """

        let violations = await analyze(sourceCode)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.supportingContext["reusableAllocations"], "JSONDecoder")
    }

    func testLargeArrayLiteralInsideLoopProducesOneLoopLead() async throws {
        let sourceCode = """
        func process(_ values: [Int]) {
            for _ in values {
                consume([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
            }
        }
        """

        let violations = await analyze(sourceCode)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.location.line, 2)
        XCTAssertEqual(violations.first?.supportingContext["largestArrayLiteral"], "11")
    }

    private func analyze(_ source: String) async -> [Violation] {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/RepeatedAllocationRuleTests.swift"),
            source: source
        )
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        return await RepeatedAllocationRule().analyze(sourceFile, in: context)
    }
}

/// Tests for the consolidated large-value advisory rule.
final class ConsolidatedLargeValueTypeRuleTests: XCTestCase {
    
    func testDetectsLargeStructCopy() async throws {
        var properties = ""
        for i in 1...30 {
            properties += "    var property\(i): String = \"\"\n"
        }
        
        let sourceCode = """
        struct LargeStruct {
        \(properties)}
        
        func processLargeStruct(_ s: LargeStruct) {
            let copy = s  // This is a copy of a large struct
            print(copy.property1)
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = LargeValueTypeRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        // Should detect large struct (may or may not detect the copy depending on analysis depth)
        XCTAssertEqual(violations.first?.ruleId, "large-value-type")
    }
    
    func testNoFalsePositiveOnSmallStruct() async throws {
        let sourceCode = """
        struct SmallStruct {
            var x: Int
            var y: Int
        }
        
        func processSmallStruct(_ s: SmallStruct) {
            let copy = s
            print(copy.x)
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = LargeValueTypeRule()
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )
        
        let violations = await rule.analyze(sourceFile, in: context)
        
        // Small struct should not trigger
        XCTAssertEqual(violations.count, 0, "Should not flag small struct")
    }
}

/// Tests for EscapingReferenceRule
final class EscapingReferenceRuleTests: XCTestCase {
    func testDoesNotDuplicateWeakSelfFindingForCurrentInstanceStorage() async throws {
        let violations = await analyze("""
        class Handler {
            var callback: (() -> Void)?

            func setup() {
                callback = { self.doSomething() }
            }

            func doSomething() {}
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testReportsReturnedClosureLifetimeExtension() async throws {
        let violations = await analyze("""
        class Handler {
            func makeCallback() -> () -> Void {
                return { self.doSomething() }
            }

            func doSomething() {}
        }
        """)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].supportingContext["escapeContext"], "return")
        XCTAssertTrue(violations[0].message.contains("extends the instance lifetime"))
        XCTAssertFalse(violations[0].suggestedFixes.joined().contains("weak"))
    }

    func testReportsExternalStorageButNotCallbackLabelsOrTasks() async throws {
        let violations = await analyze("""
        final class Owner {
            var callback: (() -> Void)?
        }

        class Handler {
            func configure(owner: Owner) {
                owner.callback = { self.doSomething() }
                register(completion: { self.doSomething() })
                Task { self.doSomething() }
            }

            func register(completion: @escaping () -> Void) {}
            func doSomething() {}
        }
        """)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].supportingContext["escapeContext"], "external-storage")
    }

    func testCaptureLimitAppliesOnlyToSyntaxProvenEscapingClosure() async throws {
        var configuration = Configuration()
        configuration.setRuleParameter("escaping-reference", "maxClosureCaptureCount", value: 2)
        configuration.enableRule("escaping-reference", enabled: true)

        let violations = await analyze("""
        class Handler {
            func makeCallback(a: Int, b: Int, c: Int) -> () -> Void {
                let local = { [a, b, c] in print(a, b, c) }
                _ = local
                return { [a, b, c] in print(a, b, c) }
            }
        }
        """, configuration: configuration)

        let captureFinding = try XCTUnwrap(violations.first {
            $0.message.contains("explicitly captures 3 values")
        })
        XCTAssertEqual(captureFinding.supportingContext["explicitCaptureCount"], "3")
        XCTAssertEqual(captureFinding.supportingContext["maximum"], "2")
    }

    func testWeakCapturePolicyAppliesOnlyWhenExplicitlyDisabled() async throws {
        let source = """
        class Handler {
            func makeCallback() -> () -> Void {
                { [weak self] in self?.doSomething() }
            }

            func doSomething() {}
        }
        """

        let defaultViolations = await analyze(source)
        XCTAssertTrue(defaultViolations.isEmpty)

        var configuration = Configuration()
        configuration.setRuleParameter("escaping-reference", "allowWeakReferences", value: false)
        configuration.enableRule("escaping-reference", enabled: true)
        let violations = await analyze(source, configuration: configuration)
        XCTAssertEqual(violations.count, 1)
        let violation = try XCTUnwrap(violations.first)
        XCTAssertTrue(violation.message.contains("contrary to this rule's configuration"))
    }

    func testDoesNotTreatValueTypeSelfOrKeyPathSelfAsRetainCycle() async {
        let sourceCode = """
        struct Screen {
            let values: [Int]

            var body: [Int] {
                values.map { value in
                    [value].sorted { $0[keyPath: \\.self] < $1[keyPath: \\.self] }
                }.flatMap { $0 }
            }
        }
        """
        let violations = await analyze(sourceCode)

        XCTAssertTrue(violations.isEmpty)
    }

    func testWithUnsafeBytesReturningCopiedArrayIsNotPointerEscape() async {
        let sourceCode = """
        extension UInt64 {
            var bytes: [UInt8] {
                let value = bigEndian
                return withUnsafeBytes(of: value) { Array($0) }
            }
        }
        """
        let violations = await analyze(sourceCode)

        XCTAssertTrue(violations.isEmpty)
    }

    private func analyze(
        _ source: String,
        configuration: Configuration = Configuration()
    ) async -> [Violation] {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/EscapingReference.swift"),
            source: source
        )
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: configuration
        )
        return await EscapingReferenceRule().analyze(sourceFile, in: context)
    }
}

/// Tests for ExclusiveAccessRule
final class ExclusiveAccessRuleTests: XCTestCase {
    
    func testRuleInitializes() async throws {
        let rule = ExclusiveAccessRule()
        XCTAssertEqual(rule.id, "exclusive-access")
        XCTAssertEqual(rule.category, .memory)
    }
    
    func testAnalyzesWithoutCrash() async throws {
        let sourceCode = """
        struct Container {
            var values: [Int] = []
            
            mutating func append(_ value: Int) {
                values.append(value)
            }
        }
        """
        
        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let rule = ExclusiveAccessRule()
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
