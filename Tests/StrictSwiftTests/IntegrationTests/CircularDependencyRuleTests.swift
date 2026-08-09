import Foundation
import XCTest
@testable import SwiftAssistCore

final class CircularDependencyRuleTests: XCTestCase {
    func testConfiguredTwoModuleCycleProducesOneSourceAccurateFinding() async throws {
        let findings = try await analyzeModuleGraph(
            sources: [
                (
                    "Modules/A/A.swift",
                    """
                    // Module A
                    import B
                    struct AType {}
                    """
                ),
                ("Modules/B/B.swift", "import A\nstruct BType {}\n")
            ],
            mappings: ["Modules/A/**=A", "Modules/B/**=B"]
        )

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.ruleId, "circular-dependency")
        XCTAssertEqual(finding.category, .architecture)
        XCTAssertEqual(finding.severity, .error)
        XCTAssertEqual(finding.location.file.lastPathComponent, "A.swift")
        XCTAssertEqual(finding.location.line, 2)
        XCTAssertEqual(finding.location.column, 1)
        XCTAssertEqual(finding.matchedConstruct, "import B")
        XCTAssertEqual(finding.supportingContext["cycle"], "A->B->A")
        XCTAssertEqual(finding.message, "Configured module dependency cycle: A -> B -> A")
    }

    func testThreeModuleCycleUsesCanonicalEdgeAndFileRegardlessOfInputOrder() async throws {
        let findings = try await analyzeModuleGraph(
            sources: [
                ("Modules/B/B.swift", "import C\nstruct BType {}\n"),
                ("Modules/A/Z.swift", "import B\nstruct ZType {}\n"),
                ("Modules/C/C.swift", "import A\nstruct CType {}\n"),
                (
                    "Modules/A/A.swift",
                    """
                    // Canonical source for the A -> B edge
                    import B
                    struct AType {}
                    """
                )
            ],
            mappings: ["Modules/A/**=A", "Modules/B/**=B", "Modules/C/**=C"]
        )

        let finding = try XCTUnwrap(findings.first)
        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(finding.location.file.lastPathComponent, "A.swift")
        XCTAssertEqual(finding.location.line, 2)
        XCTAssertEqual(finding.supportingContext["cycle"], "A->B->C->A")
    }

    func testConfiguredAcyclicGraphStaysClean() async throws {
        let findings = try await analyzeModuleGraph(
            sources: [
                ("Modules/A/A.swift", "import B\nstruct AType {}\n"),
                ("Modules/B/B.swift", "import C\nstruct BType {}\n"),
                ("Modules/C/C.swift", "struct CType {}\n")
            ],
            mappings: ["Modules/A/**=A", "Modules/B/**=B", "Modules/C/**=C"]
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testTypeReferenceCycleAbstainsWithoutSourceModuleMappings() async throws {
        let findings = try await analyzeModuleGraph(
            sources: [
                (
                    "Sources/Types.swift",
                    """
                    final class First { var second: Second? }
                    final class Second { var first: First? }
                    """
                )
            ],
            mappings: []
        )

        XCTAssertTrue(findings.isEmpty)
    }

    private func analyzeModuleGraph(
        sources: [(path: String, source: String)],
        mappings: [String]
    ) async throws -> [Violation] {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-circular-dependency-\(UUID().uuidString)")
        defer { removeTemporarySourceFixture(at: root) }

        let sourceFiles = try sources.map { fixture in
            let url = root.appendingPathComponent(fixture.path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fixture.source.write(to: url, atomically: true, encoding: .utf8)
            return try SourceFile(url: url)
        }
        let settings = RuleSpecificConfiguration(
            ruleId: "circular-dependency",
            severity: .error,
            parameters: ["sourceModuleMappings": .stringArrayValue(mappings)]
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: ["circular-dependency": settings]
            )
        )
        let context = AnalysisContext(configuration: configuration, projectRoot: root)
        sourceFiles.forEach(context.addSourceFile)
        let sourceFile = try XCTUnwrap(context.canonicalSourceFile)

        return await CircularDependencyGraphRule().analyze(sourceFile, in: context)
    }
}
