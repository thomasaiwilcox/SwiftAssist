import XCTest
@testable import SwiftAssistCore

final class ContainerInLoopRuleTests: XCTestCase {
    private var rule: ContainerInLoopRule!

    override func setUp() {
        super.setUp()
        rule = ContainerInLoopRule()
    }

    private func analyze(
        _ source: String,
        requireHotPathAnnotation: Bool = true,
        severity: DiagnosticSeverity = .warning
    ) async throws -> [Violation] {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "container-in-loop": RuleSpecificConfiguration(
                        ruleId: "container-in-loop",
                        severity: severity,
                        parameters: [
                            "requireHotPathAnnotation": .booleanValue(requireHotPathAnnotation),
                        ]
                    ),
                ]
            )
        )
        return try await analyzeTemporarySource(
            with: rule,
            source: source,
            configuration: configuration
        )
    }

    func testDetectsArrayLiteralInExplicitPerformanceScope() async throws {
        let source = """
        @PerformanceCritical
        func process() {
            for _ in 0..<10 {
                consume([1, 2, 3])
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations[0].message.contains("Array"))
        XCTAssertEqual(violations[0].context["performance_scope"], "explicit")
    }

    func testAbstainsWithoutExplicitPerformanceScopeByDefault() async throws {
        let source = """
        func process() {
            for _ in 0..<10 {
                consume([1, 2, 3])
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testCanBeConfiguredForBroadAdvisoryAnalysis() async throws {
        let source = """
        func process() {
            for _ in 0..<10 {
                consume([1, 2, 3])
            }
        }
        """

        let violations = try await analyze(source, requireHotPathAnnotation: false)

        XCTAssertEqual(violations.count, 1)
    }

    func testUsesConfiguredSeverity() async throws {
        let source = """
        @HotPath
        func process() {
            while ready() {
                consume([1])
            }
        }
        """

        let violations = try await analyze(source, severity: .info)

        XCTAssertEqual(violations.map(\.severity), [.info])
    }

    func testDoesNotFlagContainerOutsideLoop() async throws {
        let source = """
        @HotPath
        func process() {
            let array = [1, 2, 3]
            for value in values {
                print(value, array)
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testDoesNotFlagContainerUsedAsLoopSequence() async throws {
        let source = """
        @HotPath
        func process() {
            for value in [1, 2, 3] {
                print(value)
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testFlagsInnerLoopSequenceRebuiltByOuterLoop() async throws {
        let source = """
        @HotPath
        func process(_ groups: [[Int]]) {
            for _ in groups {
                for value in [1, 2, 3] {
                    print(value)
                }
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].context["loop_depth"], "1")
    }

    func testDoesNotFlagEmptyDefaultContainersInsideLoop() async throws {
        let source = """
        @PerformanceCritical
        func group(_ values: [Int]) {
            var grouped: [Int: [Int]] = [:]
            for value in values {
                grouped[value, default: []].append(value)
                _ = grouped[value] ?? []
                _ = Set<Int>()
                _ = Dictionary<Int, Int>()
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testRecognizesExactStandardLibraryConstructors() async throws {
        let source = """
        @HotPath
        func process(_ values: [Int]) {
            for _ in values {
                consume(Array(values))
                consume(Swift.Set(values))
                consume(Dictionary(uniqueKeysWithValues: zip(values, values)))
                consume([Int](values))
                consume([Int: Int](uniqueKeysWithValues: zip(values, values)))
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 5)
        XCTAssertEqual(Set(violations.compactMap { $0.context["container_type"] }), [
            "Array", "Dictionary", "Set",
        ])
    }

    func testRejectsPrefixMatchesAndNonSwiftMemberCalls() async throws {
        let source = """
        @HotPath
        func process(_ value: Int) {
            for _ in 0..<10 {
                _ = ArrayReporter(value)
                _ = SetValue(value)
                _ = factory.Dictionary(value)
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testUnqualifiedShadowedContainerNameIsNotAssumedToBeStandardLibrary() async throws {
        let source = """
        struct Set {
            init(_ value: Int) {}
        }

        @HotPath
        func process() {
            for value in 0..<10 {
                _ = Set(value)
                _ = Swift.Set([value])
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 2)
        XCTAssertTrue(violations.allSatisfy { $0.context["container_type"] != nil })
    }

    func testDoesNotInheritLoopExecutionIntoDeferredBodies() async throws {
        let source = """
        @HotPath
        func process(_ values: [Int]) {
            for value in values {
                let deferred = { consume([value]) }
                func later() { consume([value]) }
                retain(deferred, later)
            }
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testStillAnalyzesLoopsDeclaredInsideClosures() async throws {
        let source = """
        let work = {
            @HotPath
            func process() {
                for _ in 0..<10 {
                    consume([1])
                }
            }
            process()
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
    }
}
