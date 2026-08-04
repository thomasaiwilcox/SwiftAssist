import XCTest
@testable import SwiftAssistCore
import SwiftSyntax
import SwiftParser

final class OwnershipAnalysisTests: XCTestCase {

    // MARK: - OwnershipGraph Tests

    func testOwnershipGraphBasicFunctionality() async throws {
        let graph = OwnershipGraph()

        // Test adding nodes and references
        let testFileURL = URL(fileURLWithPath: "/tmp/test.swift")

        let node1 = OwnershipGraph.Node(
            id: "test1",
            type: "TestClass",
            location: Location(file: testFileURL, line: 1, column: 1),
            isReferenceType: true
        )

        let node2 = OwnershipGraph.Node(
            id: "test2",
            type: "AnotherClass",
            location: Location(file: testFileURL, line: 2, column: 1),
            isReferenceType: true
        )

        await graph.addNodeSync(node1)
        await graph.addNodeSync(node2)

        let reference = OwnershipGraph.Reference(
            from: "test1",
            to: "test2",
            type: .strong,
            location: Location(file: testFileURL, line: 1, column: 10)
        )

        await graph.addReferenceSync(reference)

        // Verify graph contents
        let nodes = await graph.allNodes
        let references = await graph.allReferences

        XCTAssertEqual(nodes.count, 2)
        XCTAssertEqual(references.count, 1)
        XCTAssertEqual(references.first?.from, "test1")
        XCTAssertEqual(references.first?.to, "test2")
    }

    func testLargeBatchGraphIndexedQueriesMatchFullReferenceSet() async throws {
        let graph = OwnershipGraph()
        let location = Location(
            file: URL(fileURLWithPath: "/tmp/ownership-graph-dogfood.swift"),
            line: 1,
            column: 1
        )
        let count = 5_000
        let nodes = (0 ..< count).map {
            OwnershipGraph.Node(
                id: "node-\($0)",
                type: "Fixture\($0)",
                location: location,
                isReferenceType: true
            )
        }
        let references = (0 ..< count - 1).map {
            OwnershipGraph.Reference(
                from: "node-\($0)",
                to: "node-\($0 + 1)",
                type: .strong,
                location: location
            )
        }

        let clock = ContinuousClock()
        let started = clock.now
        await graph.add(nodes: nodes, references: references)
        let construction = started.duration(to: clock.now)
        let allReferences = Set(await graph.allReferences)
        for index in stride(from: 0, to: count - 1, by: 97) {
            let indexed = Set(await graph.references(from: "node-\(index)"))
            XCTAssertEqual(
                indexed,
                Set(allReferences.filter { $0.from == "node-\(index)" })
            )
        }

        XCTAssertEqual(allReferences.count, count - 1)
        let cycles = await graph.findLexicalStrongCycleCandidates()
        XCTAssertTrue(cycles.isEmpty)
        print("ownership_graph_dogfood nodes=\(count) edges=\(allReferences.count) batch_duration=\(construction)")
    }

    func testLegacyOwnershipGraphRefusesToInferMemoryLeaks() async throws {
        let graph = OwnershipGraph()
        let testFileURL = URL(fileURLWithPath: "/tmp/test.swift")

        // Incoming-without-outgoing was historically mislabeled as a leak.
        let leakedNode = OwnershipGraph.Node(
            id: "leaked",
            type: "LeakedClass",
            location: Location(file: testFileURL, line: 5, column: 1),
            isReferenceType: true
        )

        let referencingNode = OwnershipGraph.Node(
            id: "referrer",
            type: "ReferrerClass",
            location: Location(file: testFileURL, line: 10, column: 1),
            isReferenceType: false
        )

        let reference = OwnershipGraph.Reference(
            from: "referrer",
            to: "leaked",
            type: .strong,
            location: Location(file: testFileURL, line: 12, column: 1)
        )

        await graph.add(nodes: [leakedNode, referencingNode], references: [reference])

        let issues = await OwnershipAnalyzer(graph: graph).findMemorySafetyIssues()
        XCTAssertFalse(issues.contains { $0.type == .memoryLeak })
    }

    // MARK: - OwnershipAnalyzer Tests

    func testOwnershipAnalyzerBasicAnalysis() async throws {
        let sourceCode = """
        import Foundation

        class TestClass {
            var property: String?

            func method() {
                let data = Data()
                property = "test"
            }
        }

        func testFunction() {
            let instance = TestClass()
            instance.property = "value"
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let analyzer = OwnershipAnalyzer()

        let result = await analyzer.analyze(sourceFile)

        XCTAssertNotNil(result.graph)
        XCTAssertGreaterThan(result.statistics.nodeCount, 0)
        // Note: This simple code doesn't have ownership issues like retain cycles,
        // use-after-free, or escaping references - it's just basic assignments.
        // The analysis should complete successfully without errors.
    }

    func testLexicalCycleIssueIsAdvisoryAndNeverGateable() async throws {
        let graph = OwnershipGraph()
        let location = Location(
            file: URL(fileURLWithPath: "/tmp/Cycle.swift"),
            line: 1,
            column: 1
        )
        await graph.add(
            nodes: [
                OwnershipGraph.Node(
                    id: "A", type: "A", location: location, isReferenceType: true
                ),
                OwnershipGraph.Node(
                    id: "B", type: "B", location: location, isReferenceType: true
                ),
            ],
            references: [
                OwnershipGraph.Reference(from: "A", to: "B", type: .strong, location: location),
                OwnershipGraph.Reference(from: "B", to: "A", type: .strong, location: location),
            ]
        )

        let issues = await OwnershipAnalyzer(graph: graph).findMemorySafetyIssues()

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues[0].type, .retainCycle)
        XCTAssertEqual(issues[0].evidence, .advisory)
        XCTAssertEqual(issues[0].provenance, .syntax)
        XCTAssertFalse(issues[0].gateable)
        XCTAssertEqual(issues[0].severity, .warning)
        XCTAssertTrue(issues[0].message.contains("Runtime root and release-path coverage are unavailable"))
    }

    func testOwnershipAnalyzerRecordsClosureEscapeWithoutPromotingItToAnIssue() async throws {
        let sourceCode = """
        import Foundation

        class Escaper {
            var value: String = "test"

            func createEscapingClosure() -> () -> Void {
                return {
                    self.value = "escaped"  // This should create an escaping reference
                }
            }
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let analyzer = OwnershipAnalyzer()

        let result = await analyzer.analyze(sourceFile)

        let escapingReferences = await result.graph.findEscapingReferences()
        XCTAssertEqual(escapingReferences.count, 1)
        XCTAssertTrue(result.issues.allSatisfy { $0.type != .escapingReference })

        for reference in escapingReferences {
            XCTAssertGreaterThan(reference.location.line, 1, "Location should not be line 1")
            XCTAssertGreaterThan(reference.location.column, 0, "Column should be valid")
        }
    }

    func testNonescapingExplicitCaptureDoesNotBecomeEscapingGraphFact() async throws {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/NonescapingCapture.swift"),
            source: """
            func run(value: Int) {
                let callback = { [value] in print(value) }
                callback()
            }
            """
        )

        let result = await OwnershipAnalyzer().analyze(sourceFile)

        let escapingReferences = await result.graph.findEscapingReferences()
        XCTAssertTrue(escapingReferences.isEmpty)
    }

    func testOwnershipAnalyzerWeakReferences() async throws {
        let sourceCode = """
        import Foundation

        class Manager {
            weak var delegate: Delegate?

            func setDelegate(_ delegate: Delegate) {
                self.delegate = delegate  // Should be detected as weak reference
            }
        }

        protocol Delegate: AnyObject {}
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let analyzer = OwnershipAnalyzer()

        let result = await analyzer.analyze(sourceFile)

        // Should analyze weak references properly
        XCTAssertGreaterThan(result.statistics.nodeCount, 0)

        let weakReferences = await result.graph.allReferences.filter { $0.isWeak }
        XCTAssertFalse(weakReferences.isEmpty, "Should detect weak references")
    }

    func testOwnershipAnalyzerRecordsExplicitCaptureKinds() async throws {
        let sourceCode = """
        final class Owner {
            var peer: Owner?

            func inspect(_ body: () -> Void) { body() }

            func analyzeCaptures() {
                inspect { [weak peer] in _ = peer }
                inspect { [unowned self] in _ = self.peer }
                inspect { [snapshot = peer] in _ = snapshot }
            }
        }
        """
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/captures.swift"),
            source: sourceCode
        )
        let analyzer = OwnershipAnalyzer()

        let result = await analyzer.analyze(sourceFile)
        let captures = await result.graph.allReferences.filter { reference in
            reference.type == .capture || reference.type == .weak || reference.type == .unowned
        }

        XCTAssertTrue(captures.contains { $0.to == "peer" && $0.type == .weak && $0.isWeak })
        XCTAssertTrue(captures.contains { $0.to == "self" && $0.type == .unowned && !$0.isWeak })
        XCTAssertTrue(captures.contains { $0.to == "peer" && $0.type == .capture && !$0.isWeak })
        XCTAssertTrue(captures.allSatisfy { !$0.isEscaping })
    }

    func testOwnershipAnalyzerLocationAccuracy() async throws {
        let sourceCode = """
        import Foundation

        class LocationTest {
            func method() {  // Line 4
                let data = Data()  // Line 5
            }
        }
        """

        let sourceFile = SourceFile(url: URL(fileURLWithPath: "/tmp/test.swift"), source: sourceCode)
        let analyzer = OwnershipAnalyzer()

        let result = await analyzer.analyze(sourceFile)

        // Verify that at least some nodes have accurate locations (not all at line 1)
        let allNodes = await result.graph.allNodes
        if !allNodes.isEmpty {
            let nodesNotAtLine1 = allNodes.filter { $0.location.line > 1 }
            XCTAssertFalse(nodesNotAtLine1.isEmpty, "At least some nodes should have locations beyond line 1")
        }

        let allReferences = await result.graph.allReferences
        if !allReferences.isEmpty {
            let refsNotAtLine1 = allReferences.filter { $0.location.line > 1 }
            XCTAssertFalse(refsNotAtLine1.isEmpty, "At least some references should have locations beyond line 1")
        }

        // Check column values are positive for all items
        for node in allNodes {
            XCTAssertGreaterThan(node.location.column, 0, "Column should be positive")
        }

        for reference in allReferences {
            XCTAssertGreaterThan(reference.location.column, 0, "Column should be positive")
        }

        for issue in result.issues {
            XCTAssertGreaterThan(issue.location.column, 0, "Column should be positive")
        }
    }
}

// MARK: - Test Extensions

extension OwnershipAnalysisTests {

    func testOwnershipGraphStatistics() async throws {
        let graph = OwnershipGraph()
        let testFileURL = URL(fileURLWithPath: "/tmp/test.swift")

        // Add some test data
        for i in 1...5 {
            let node = OwnershipGraph.Node(
                id: "node\(i)",
                type: "TestType\(i)",
                location: Location(file: testFileURL, line: i, column: 1),
                isReferenceType: i % 2 == 0
            )
            await graph.addNodeSync(node)
        }

        // Add references
        await graph.addReferenceSync(OwnershipGraph.Reference(
            from: "node1",
            to: "node2",
            type: .strong,
            location: Location(file: testFileURL, line: 1, column: 10)
        ))

        await graph.addReferenceSync(OwnershipGraph.Reference(
            from: "node2",
            to: "node3",
            type: .weak,
            location: Location(file: testFileURL, line: 2, column: 10)
        ))

        let stats = await graph.statistics

        XCTAssertEqual(stats.nodeCount, 5)
        XCTAssertEqual(stats.referenceCount, 2)
        XCTAssertEqual(stats.referenceTypeCount[.strong], 1)
        XCTAssertEqual(stats.referenceTypeCount[.weak], 1)
    }
}
