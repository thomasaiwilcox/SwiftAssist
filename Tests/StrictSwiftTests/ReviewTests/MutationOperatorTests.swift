import SwiftParser
import XCTest
@testable import SwiftAssistCore

final class MutationOperatorTests: XCTestCase {
    func testEveryRegisteredOperatorMatchesItsExactSupportedSyntaxShape() {
        let source = """
        func exercise(_ lhs: Int, _ rhs: Int) -> [Int] {
            let enabled = true
            if lhs >= rhs && enabled {}
            events.emit()
            state = .ready
            return [lhs, rhs]
        }

        func optionalValue() -> Int? {
            return Optional.some(1)
        }
        """
        let collector = MutationShapeCollector(
            selectedOperators: Set(TestChallengeEngine.operators.map(\.id))
        )
        collector.walk(Parser.parse(source: source))

        XCTAssertEqual(
            Set(collector.sites.map(\.operatorID)),
            Set(TestChallengeEngine.operators.map(\.id))
        )
        XCTAssertEqual(collector.sites.filter { $0.operatorID == "boolean-literal" }.first?.replacement, "false")
        XCTAssertEqual(collector.sites.filter { $0.operatorID == "comparison-boundary" }.first?.replacement, ">")
        XCTAssertEqual(collector.sites.filter { $0.operatorID == "emitted-event" }.first?.replacement, "()")
        XCTAssertEqual(collector.sites.filter { $0.operatorID == "empty-collection-return" }.first?.replacement, "[]")
        XCTAssertEqual(collector.sites.filter { $0.operatorID == "nil-optional-return" }.first?.replacement, "nil")
        XCTAssertEqual(collector.sites.filter { $0.operatorID == "state-transition" }.first?.replacement, "()")
    }

    func testStructuralOperatorsAbstainFromTextAndUnsupportedShapes() {
        let source = """
        // true, lhs > rhs, events.emit(), state = .ready
        let description = "false lhs <= rhs events.send()"
        func empty() -> [Int] { return [] }
        func absent() -> Int? { return nil }
        func nested() -> Event { return events.send() }
        """
        let collector = MutationShapeCollector(
            selectedOperators: Set(TestChallengeEngine.operators.map(\.id))
        )
        collector.walk(Parser.parse(source: source))

        XCTAssertTrue(collector.sites.isEmpty)
    }

    func testComparisonBoundaryMapsEverySupportedOperator() {
        let source = """
        func compare(_ lhs: Int, _ rhs: Int) {
            if lhs > rhs {}
            if lhs >= rhs {}
            if lhs < rhs {}
            if lhs <= rhs {}
        }
        """
        let collector = MutationShapeCollector(
            selectedOperators: ["comparison-boundary"]
        )
        collector.walk(Parser.parse(source: source))

        XCTAssertEqual(
            collector.sites.map { "\($0.original)->\($0.replacement)" },
            [">->>=", ">=->>", "<-><=", "<=-><"]
        )
    }

    func testOperatorRegistryIdentityInputsAreOrderedAndVersioned() {
        XCTAssertEqual(TestChallengeEngine.operators.map(\.id), TestChallengeEngine.operators.map(\.id).sorted())
        XCTAssertTrue(TestChallengeEngine.operators.allSatisfy { $0.version > 0 && !$0.supportedShape.isEmpty })
        XCTAssertEqual(Set(TestChallengeEngine.operators.map(\.id)).count, TestChallengeEngine.operators.count)
    }

    func testPhaseClassifierKeepsParseBuildAndTestOutcomesDistinct() {
        let passed = MutationPhaseObservation(exitCode: 0, timedOut: false)
        let failed = MutationPhaseObservation(exitCode: 1, timedOut: false)
        let timed = MutationPhaseObservation(exitCode: -2, timedOut: true)
        XCTAssertEqual(MutationOutcomeClassifier.outcome(parseFailed: true, build: nil, tests: nil), .invalid)
        XCTAssertEqual(MutationOutcomeClassifier.outcome(parseFailed: false, build: failed, tests: nil), .invalid)
        XCTAssertEqual(MutationOutcomeClassifier.outcome(parseFailed: false, build: timed, tests: nil), .timedOut)
        XCTAssertEqual(MutationOutcomeClassifier.outcome(parseFailed: false, build: passed, tests: [failed]), .killed)
        XCTAssertEqual(MutationOutcomeClassifier.outcome(parseFailed: false, build: passed, tests: [passed]), .survived)
        XCTAssertEqual(MutationOutcomeClassifier.outcome(parseFailed: false, build: passed, tests: []), .unassessable)
    }

    func testHealthComparisonIncludesExplicitCompatibleMutationDimensions() throws {
        let health = RepositoryHealthReport(
            schemaVersion: 1, format: "swiftassist-repository-health",
            proposalReference: ReviewProposalReference(relevantSections: ["§13"]),
            snapshotSHA256: String(repeating: "a", count: 64),
            scopeIdentitySHA256: String(repeating: "b", count: 64),
            policySHA256: String(repeating: "c", count: 64),
            configurationSHA256: String(repeating: "d", count: 64),
            registrySHA256: String(repeating: "e", count: 64),
            productionLines: 1, sourceFiles: 1, declarations: 1,
            publicSymbols: 0, protocols: 0, singleConformerProtocols: 0,
            dependencyEdges: 0, metrics: [], reviewLeads: [], notEstablished: []
        )
        let comparison = try ChangeReviewEngine.compare(
            baseline: health, candidate: health,
            baselineChallenge: challenge(outcome: .survived),
            candidateChallenge: challenge(outcome: .killed)
        )
        XCTAssertTrue(comparison.dimensions.contains { $0.id == "mutation.full.boolean-literal.survived" && $0.absoluteChange == -1 })
        XCTAssertTrue(comparison.dimensions.contains { $0.id == "mutation.full.boolean-literal.killed" && $0.absoluteChange == 1 })
        XCTAssertThrowsError(try ChangeReviewEngine.compare(
            baseline: health, candidate: health,
            baselineChallenge: challenge(outcome: .survived),
            candidateChallenge: challenge(
                outcome: .killed, testScopeSHA256: String(repeating: "2", count: 64)
            )
        ))
    }

    private func challenge(
        outcome: ReviewMutationOutcome,
        testScopeSHA256: String = String(repeating: "0", count: 64)
    ) -> TestChallengeReport {
        let control = ReviewCommandRecord(
            phase: .control, argv: ["test"], exitCode: 0,
            timedOut: false, durationSeconds: 0, output: ""
        )
        return TestChallengeReport(
            schemaVersion: 1, format: "swiftassist-test-challenge",
            proposalReference: ReviewProposalReference(relevantSections: ["§12"]),
            reviewSnapshotSHA256: String(repeating: "a", count: 64),
            operatorRegistrySHA256: String(repeating: "f", count: 64),
            testScopeSHA256: testScopeSHA256,
            baselineTestsPassed: true, testMode: "full", controlCommands: [control],
            requirementEvidence: [],
            mutations: [ReviewMutationResult(
                id: String(repeating: "1", count: 64), operatorID: "boolean-literal",
                path: "Sources/App.swift", line: 1, original: "true", mutation: "false",
                outcome: outcome, commands: [], detail: "fixture"
            )],
            outputs: [], killed: outcome == .killed ? 1 : 0,
            survived: outcome == .survived ? 1 : 0,
            limitations: [], passed: outcome != .survived
        )
    }
}
