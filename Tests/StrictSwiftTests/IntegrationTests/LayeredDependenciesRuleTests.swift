import XCTest
@testable import SwiftAssistCore

final class LayeredDependenciesRuleTests: XCTestCase {
    func testConfiguredForbiddenImportProducesOneSourceAccurateFinding() async throws {
        let findings = try await analyze(
            """
            import UIKit
            import CoreData

            final class UserViewController {}
            """
        )

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.ruleId, "layered-dependencies")
        XCTAssertEqual(finding.category, .architecture)
        XCTAssertEqual(finding.severity, .error)
        XCTAssertEqual(finding.matchedConstruct, "import CoreData")
        XCTAssertEqual(finding.location.line, 2)
        XCTAssertEqual(finding.supportingContext["sourceLayer"], "presentation")
        XCTAssertEqual(finding.supportingContext["destinationLayer"], "data")
        XCTAssertEqual(finding.supportingContext["importedModule"], "CoreData")
    }

    func testAllowedConfiguredEdgeStaysClean() async throws {
        let findings = try await analyze(
            """
            import CoreData
            final class Repository {}
            """,
            forbiddenEdges: ["presentation->domain"]
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testRuleDoesNotInferLayersFromTypeNames() async throws {
        let findings = try await analyze(
            """
            final class UserViewController {
                let repository: CoreDataRepository
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    private func analyze(
        _ source: String,
        forbiddenEdges: [String] = ["presentation->data"]
    ) async throws -> [Violation] {
        let settings = RuleSpecificConfiguration(
            ruleId: "layered-dependencies",
            enabled: true,
            severity: .error,
            parameters: [
                "sourceLayerMappings": .stringArrayValue(["**=presentation"]),
                "moduleLayerMappings": .stringArrayValue(["CoreData=data"]),
                "forbiddenLayerDependencies": .stringArrayValue(forbiddenEdges),
            ]
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: ["layered-dependencies": settings]
            )
        )
        return try await analyzeTemporarySource(
            with: EnhancedLayeredDependenciesRule(),
            source: source,
            configuration: configuration
        )
    }
}
