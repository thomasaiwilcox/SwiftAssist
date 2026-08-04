import Foundation
@testable import SwiftAssistCore
import XCTest

final class CollectionCapacityOpportunityRuleTests: XCTestCase {
    func testReportsBoundCandidateWithoutClaimingMeasuredAllocation() async throws {
        let findings = try await analyze("""
        func names(_ values: [Int]) -> [String] {
            var result: [String] = []
            for value in values { result.append(String(value)) }
            return result
        }
        """)

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(finding.context["candidate_bound"], "values.count")
        XCTAssertEqual(finding.context["runtime_allocation_evidence"], "unavailable")
        XCTAssertTrue(finding.structuredFixes.isEmpty)
    }

    func testAcceptsExplicitCapacityDecision() async throws {
        let findings = try await analyze("""
        func names(_ values: [Int]) -> [String] {
            var result: [String] = []
            result.reserveCapacity(values.count)
            for value in values { result.append(String(value)) }
            return result
        }
        """)

        XCTAssertTrue(findings.isEmpty)
    }

    private func analyze(_ source: String) async throws -> [Violation] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-capacity-rule-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Fixture.swift")
        try source.write(to: url, atomically: true, encoding: .utf8)
        let file = try SourceFile(url: url)
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: root)
        context.addSourceFile(file)
        return await CollectionCapacityOpportunityRule().analyze(file, in: context)
    }
}
