import Foundation
import XCTest
@testable import SwiftAssistCore

final class FoundationInCoreRuleTests: XCTestCase {
    func testReportsConfiguredModuleInsideRestrictedSourcePath() async throws {
        let violations = await analyze(
            """
            import Foundation
            import UIKit

            struct User {
                let id: UUID
            }
            """,
            at: "Sources/Core/User.swift"
        )
        let violation = try XCTUnwrap(violations.first)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violation.ruleId, "foundation-in-core")
        XCTAssertEqual(violation.category, .architecture)
        XCTAssertEqual(violation.severity, .error)
        XCTAssertEqual(violation.location.line, 1)
        XCTAssertEqual(violation.matchedConstruct, "import Foundation")
        XCTAssertEqual(violation.supportingContext["importedModule"], "Foundation")
        XCTAssertEqual(violation.supportingContext["restrictedPathComponent"], "core")
    }

    func testAllowsConfiguredModuleOutsideRestrictedSourcePath() async {
        let violations = await analyze(
            """
            import Foundation

            final class APIClient {}
            """,
            at: "Sources/Infrastructure/APIClient.swift"
        )

        XCTAssertTrue(violations.isEmpty, "Unrestricted source path produced findings: \(violations)")
    }

    func testRepositoryRootNameDoesNotSatisfyRestrictedSourcePath() async {
        let projectRoot = URL(fileURLWithPath: "/virtual/Core")
        let violations = await analyze(
            "import Foundation\n",
            at: "Sources/Infrastructure/APIClient.swift",
            projectRoot: projectRoot
        )

        XCTAssertTrue(
            violations.isEmpty,
            "A project-root component must not be treated as a restricted relative path: \(violations)"
        )
    }

    func testNormalizesConfiguredPathAndPreservesSelectiveImportConstruct() async throws {
        let violations = await analyze(
            "import struct Foundation.Date\n",
            at: "Sources/cOrE/Date.swift",
            restrictedPathComponents: ["/CORE\\"]
        )
        let violation = try XCTUnwrap(violations.first)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violation.matchedConstruct, "import struct Foundation.Date")
        XCTAssertEqual(violation.supportingContext["restrictedPathComponent"], "core")
    }

    private func analyze(
        _ source: String,
        at relativePath: String,
        projectRoot: URL = URL(fileURLWithPath: "/virtual/Project"),
        restrictedPathComponents: [String] = ["Core"]
    ) async -> [Violation] {
        let sourceFile = SourceFile(
            url: projectRoot.appendingPathComponent(relativePath),
            source: source
        )
        var configuration = Configuration.loadCritical()
        configuration.enableRule("foundation-in-core", enabled: true)
        configuration.setRuleParameter(
            "foundation-in-core",
            "forbiddenModules",
            value: ["Foundation"]
        )
        configuration.setRuleParameter(
            "foundation-in-core",
            "restrictedPathComponents",
            value: restrictedPathComponents
        )
        let context = AnalysisContext(configuration: configuration, projectRoot: projectRoot)
        return await FoundationInCoreRule().analyze(sourceFile, in: context)
    }
}
