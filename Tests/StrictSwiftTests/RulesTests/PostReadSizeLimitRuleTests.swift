import XCTest
@testable import SwiftAssistCore

final class PostReadSizeLimitRuleTests: XCTestCase {
    func testDetectsAdjacentAndCombinedPostReadLimits() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func separate(_ url: URL) throws {
                let payload = try Data(contentsOf: url)
                guard payload.count <= 1_024 else { return }
            }

            func combined(_ url: URL) throws {
                guard let artifact = try? Foundation.Data(contentsOf: url),
                      artifact.count < 2 * 1_024 else { return }
            }

            func separateOptionalBinding(_ url: URL) throws {
                guard let document = try? Data(contentsOf: url) else { return }
                guard document.count <= 32 * 1_024 * 1_024 else { return }
            }
            """
        )

        XCTAssertEqual(findings.count, 3)
        XCTAssertEqual(
            findings.map { $0.context["binding"] },
            ["payload", "artifact", "document"]
        )
        XCTAssertTrue(findings.allSatisfy { $0.message.contains("already read") })
    }

    func testAbstainsWithoutExactPostReadPattern() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func unchecked(_ url: URL) throws {
                _ = try Data(contentsOf: url)
            }

            func mapped(_ url: URL) throws {
                let payload = try Data(contentsOf: url, options: .mappedIfSafe)
                guard payload.count <= 1_024 else { return }
            }

            func bounded(_ url: URL) throws {
                let handle = try FileHandle(forReadingFrom: url)
                let payload = try handle.read(upToCount: 1_025) ?? Data()
                guard payload.count <= 1_024 else { return }
            }

            func unrelated(_ url: URL) throws {
                let payload = try Data(contentsOf: url)
                guard url.path.count <= 1_024 else { return }
                _ = payload
            }

            func offsetValidation(_ url: URL, endOffset: Int) throws {
                let payload = try Data(contentsOf: url)
                guard endOffset <= payload.count else { return }
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testDoesNotAssociateNestedScopeComparisonWithOuterRead() async throws {
        let findings = try await analyze(
            """
            import Foundation

            func inspect(_ url: URL, enabled: Bool) throws {
                let payload = try Data(contentsOf: url)
                if enabled {
                    guard payload.count <= 1_024 else { return }
                }
                _ = payload
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testDescriptorIsSyntaxAdvisoryWithoutAutomaticFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "post-read-size-limit")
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
        return await PostReadSizeLimitRule().analyze(sourceFile, in: context)
    }
}
