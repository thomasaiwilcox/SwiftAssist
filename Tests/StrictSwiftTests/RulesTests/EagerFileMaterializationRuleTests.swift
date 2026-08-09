import XCTest
@testable import SwiftAssistCore

final class EagerFileMaterializationRuleTests: XCTestCase {
    func testDetectsDirectDigestAndEqualityMaterialization() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func inspect(_ url: URL, expected: Data) throws {
                _ = SHA256Digest.hexDigest(try Data(contentsOf: url))
                _ = ReviewArtifactIdentity.sha256(try Foundation.Data(contentsOf: url))
                _ = try Data(contentsOf: url) == expected
                _ = expected != (try Data(contentsOf: url))
            }
            """
        )

        XCTAssertEqual(findings.count, 4)
        XCTAssertEqual(findings.map { $0.context["operation"] }, [
            "digest", "digest", "equality", "equality"
        ])
    }

    func testAbstainsWhenMaterializationMayHaveOtherConsumers() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func inspect(_ url: URL, expected: Data) throws {
                let data = try Data(contentsOf: url)
                _ = SHA256Digest.hexDigest(data)
                _ = data == expected
                _ = try Data(contentsOf: url, options: .mappedIfSafe) == expected
                _ = try SHA256Digest.hexDigest(contentsOf: url)
                _ = try FileContentVerifier.contentsOfFile(at: url, equalTo: expected)
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testDetectsImmutableDigestThenUnchangedWrite() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func restore(_ source: URL, to destination: URL, expected: String) throws {
                let data = try Data(contentsOf: source)
                guard SHA256Digest.hexDigest(data) == expected else { return }
                try data.write(to: destination, options: .atomic)
            }
            """
        )

        XCTAssertEqual(findings.count, 1)
        XCTAssertEqual(findings.first?.context["operation"], "digest-and-write")
    }

    func testAbstainsFromBoundReadsWithMutationOrAdditionalConsumers() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func transform(_ source: URL, to destination: URL, expected: String) throws {
                var mutable = try Data(contentsOf: source)
                guard SHA256Digest.hexDigest(mutable) == expected else { return }
                mutable.append(0)
                try mutable.write(to: destination)

                let decoded = try Data(contentsOf: source)
                guard SHA256Digest.hexDigest(decoded) == expected else { return }
                _ = try JSONDecoder().decode([String].self, from: decoded)
                try decoded.write(to: destination)
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testAbstainsWhenSameNameIsShadowedInLexicalBlock() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func restore(_ first: URL, _ second: URL, to destination: URL) throws {
                let data = try Data(contentsOf: first)
                _ = SHA256Digest.hexDigest(data)
                try data.write(to: destination)
                let data = try Data(contentsOf: second)
                _ = data.count
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testAbstainsWhenNestedClosureParameterShadowsBinding() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func inspect(_ source: URL, destinations: [URL]) throws {
                let data = try Data(contentsOf: source)
                try destinations.forEach { data in
                    _ = SHA256Digest.hexDigest(data)
                    try data.write(to: source)
                }
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testDescriptorIsSyntaxAdvisoryWithoutAutomaticFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "eager-file-materialization")
        )

        XCTAssertEqual(descriptor.evidence, .advisory)
        XCTAssertEqual(descriptor.provenance, .syntax)
        XCTAssertEqual(descriptor.requiredCapabilities, [.syntax])
        XCTAssertEqual(descriptor.fixPolicy, .none)
        XCTAssertFalse(descriptor.gateable)
    }

    private func analyze(_ source: String) async throws -> [Violation] {
        let (directory, sourceFile) = try makeTemporarySourceFixture(source: source)
        defer { removeTemporarySourceFixture(at: directory) }
        let context = AnalysisContext(
            configuration: Configuration.loadCritical(),
            projectRoot: directory
        )
        return await EagerFileMaterializationRule().analyze(sourceFile, in: context)
    }
}
