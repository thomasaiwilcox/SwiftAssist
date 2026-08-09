import XCTest
@testable import SwiftAssistCore

final class UnboundedDocumentReadRuleTests: XCTestCase {
    func testDetectsDirectAndBoundVariableDecoderInputs() async throws {
        let findings = try await analyze(
            """
            import Foundation
            import Yams

            struct Document: Decodable {}

            func direct(_ url: URL) throws {
                _ = try JSONDecoder().decode(
                    Document.self,
                    from: Data(contentsOf: url)
                )
            }

            func separated(_ url: URL) throws {
                let bytes = try Foundation.Data(contentsOf: url)
                try validate(bytes)
                _ = try JSONDecoder().decode(Document.self, from: bytes)
            }

            func namedDecoder(_ path: String) throws {
                let source = try String(contentsOfFile: path, encoding: .utf8)
                let yaml = YAMLDecoder()
                _ = try yaml.decode(Document.self, from: source)
            }

            func dataToStringBridge(_ url: URL) throws {
                let data = try Data(contentsOf: url)
                guard let source = String(data: data, encoding: .utf8) else { return }
                _ = try YAMLDecoder().decode(Document.self, from: source)
            }
            """
        )

        XCTAssertEqual(findings.count, 4)
        XCTAssertEqual(
            findings.map { $0.context["readType"] },
            ["Data", "Data", "String", "Data"]
        )
        XCTAssertTrue(findings.allSatisfy { $0.message.contains("byte limit") })
    }

    func testDetectsSerializationAndYamsEntryPoints() async throws {
        let findings = try await analyze(
            """
            import Foundation
            import Yams

            func json(_ url: URL) throws {
                let data = try Data(contentsOf: url)
                _ = try JSONSerialization.jsonObject(with: data)
            }

            func plist(_ url: URL) throws {
                let data = try Data(contentsOf: url)
                _ = try PropertyListSerialization.propertyList(
                    from: data,
                    options: [],
                    format: nil
                )
            }

            func yaml(_ url: URL) throws {
                let source = try String(contentsOf: url, encoding: .utf8)
                _ = try Yams.load(yaml: source)
            }
            """
        )

        XCTAssertEqual(findings.count, 3)
    }

    func testAbstainsWithoutExactReadToKnownDecoderFlow() async throws {
        let findings = try await analyze(
            """
            import Foundation

            struct Document: Decodable {}
            struct CustomProcessor {
                func decode(from data: Data) {}
            }

            func bounded(_ url: URL) throws {
                let data = try BoundedFileReader.read(from: url, maximumBytes: 1_024)
                _ = try JSONDecoder().decode(Document.self, from: data)
            }

            func rawAsset(_ url: URL) throws {
                _ = try Data(contentsOf: url)
            }

            func custom(_ url: URL, processor: CustomProcessor) throws {
                let data = try Data(contentsOf: url)
                processor.decode(from: data)
            }

            func unrelated(_ first: URL, _ second: URL) throws {
                let undecoded = try Data(contentsOf: first)
                let bounded = try BoundedFileReader.read(from: second, maximumBytes: 1_024)
                _ = try JSONDecoder().decode(Document.self, from: bounded)
                _ = undecoded
            }

            func reassigned(_ first: URL, _ second: URL) throws {
                var data = try Data(contentsOf: first)
                data = try BoundedFileReader.read(from: second, maximumBytes: 1_024)
                _ = try JSONDecoder().decode(Document.self, from: data)
            }
            """
        )

        XCTAssertTrue(findings.isEmpty)
    }

    func testDescriptorIsSyntaxAdvisoryWithoutFixAuthority() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "unbounded-document-read")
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
        return await UnboundedDocumentReadRule().analyze(sourceFile, in: context)
    }
}
