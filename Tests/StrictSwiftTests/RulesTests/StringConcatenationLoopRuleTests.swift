import XCTest
@testable import SwiftAssistCore

final class StringConcatenationLoopRuleTests: XCTestCase {
    func testRegistryDoesNotAdvertiseASourceEdit() throws {
        let descriptor = try XCTUnwrap(
            RuleEngine.defaultRegistry.descriptor(for: "string-concatenation-loop")
        )

        XCTAssertEqual(descriptor.fixPolicy, .none)
    }

    func testArrayAccumulationAbstains() async throws {
        let violations = try await analyze(
            """
            func render(_ values: [String]) -> String {
                var lines: [String] = []
                for value in values {
                    lines += ["value: \\(value)"]
                }
                return lines.joined(separator: "\\n")
            }
            """
        )

        XCTAssertTrue(violations.isEmpty)
    }

    func testStringPlusEqualsAbstains() async throws {
        let violations = try await analyze(
            """
            func render(_ values: [String]) -> String {
                var text = ""
                for value in values {
                    text += value
                }
                return text
            }
            """
        )

        XCTAssertTrue(violations.isEmpty)
    }

    func testStringSelfRebuildProducesOneReviewLeadWithoutFix() async throws {
        let violations = try await analyze(
            """
            func render(_ values: [String]) -> String {
                var text = ""
                for value in values {
                    text = text + value
                }
                return text
            }
            """
        )

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.location.line, 4)
        XCTAssertEqual(violations.first?.supportingContext["accumulator"], "text")
        XCTAssertFalse(violations.first?.hasStructuredSuggestions == true)
    }

    func testExplicitStringParameterProvidesTypeEvidence() async throws {
        let violations = try await analyze(
            """
            func append(_ values: [String], to text: inout String) {
                for value in values {
                    text = text + value
                }
            }
            """
        )

        XCTAssertEqual(violations.count, 1)
    }

    func testUnknownAccumulatorTypeAbstains() async throws {
        let violations = try await analyze(
            """
            func append<Accumulator>(_ values: [String], to accumulator: inout Accumulator) {
                for value in values {
                    accumulator = accumulator + value
                }
            }
            """
        )

        XCTAssertTrue(violations.isEmpty)
    }

    func testShadowedArrayDoesNotInheritOuterStringEvidence() async throws {
        let violations = try await analyze(
            """
            var output = ""

            func render(_ values: [String]) {
                var output: [String] = []
                for value in values {
                    output = output + [value]
                }
            }
            """
        )

        XCTAssertTrue(violations.isEmpty)
    }

    func testBoundedOuterLoopRemainsBoundedAfterNestedLoop() async throws {
        let violations = try await analyze(
            """
            func render(_ values: [String]) -> String {
                var text = ""
                for _ in 0..<2 {
                    for value in values {
                        consume(value)
                    }
                    text = text + "x"
                }
                return text
            }
            """
        )

        XCTAssertTrue(violations.isEmpty)
    }

    func testClosureLocalDoesNotLeakStringEvidence() async throws {
        let violations = try await analyze(
            """
            func render(_ values: [String]) {
                consume {
                    var text = ""
                    consume(text)
                }
                var text: [String] = []
                for value in values {
                    text = text + [value]
                }
            }
            """
        )

        XCTAssertTrue(violations.isEmpty)
    }

    func testGeneratorFilenameDoesNotDisableEvidenceBackedFinding() async throws {
        let violations = try await analyze(
            """
            func render(_ values: [String]) -> String {
                var text = ""
                for value in values {
                    text = text + value
                }
                return text
            }
            """,
            filename: "ReportGenerator.swift"
        )

        XCTAssertEqual(violations.count, 1)
    }

    private func analyze(
        _ source: String,
        filename: String = "StringConcatenationLoopRuleTests.swift"
    ) async throws -> [Violation] {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceFile = SourceFile(url: directory.appendingPathComponent(filename), source: source)
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: directory,
            configuration: Configuration()
        )
        return await StringConcatenationLoopRule().analyze(sourceFile, in: context)
    }
}
