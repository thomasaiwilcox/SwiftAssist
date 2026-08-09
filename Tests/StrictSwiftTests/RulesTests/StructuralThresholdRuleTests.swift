import Foundation
import XCTest
@testable import SwiftAssistCore

final class FileLengthRuleTests: XCTestCase {
    func testReportsExactPhysicalLineCountAboveGlobalThreshold() async {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/FileLengthFixture.swift"),
            source: "let first = 1\nlet second = 2\nlet third = 3"
        )
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                thresholds: ThresholdConfiguration(maxFileLength: 2)
            )
        )

        let violations = await FileLengthRule().analyze(
            sourceFile,
            in: AnalysisContext(
                sourceFiles: [sourceFile],
                workspace: URL(fileURLWithPath: "/tmp"),
                configuration: configuration
            )
        )

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].location.line, 1)
        XCTAssertEqual(violations[0].supportingContext["lineCount"], "3")
        XCTAssertEqual(violations[0].supportingContext["maximum"], "2")
        XCTAssertEqual(violations[0].supportingContext["excessLineCount"], "1")
        XCTAssertTrue(
            violations[0].suggestedFixes.contains(where: { $0.contains("configured limit") })
        )
    }

    func testDoesNotReportAtExactLimit() async {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/FileLengthFixture.swift"),
            source: "let first = 1\nlet second = 2"
        )
        var configuration = Configuration()
        configuration.setRuleParameter("file-length", "maxFileLength", value: 2)

        let violations = await FileLengthRule().analyze(
            sourceFile,
            in: AnalysisContext(
                sourceFiles: [sourceFile],
                workspace: URL(fileURLWithPath: "/tmp"),
                configuration: configuration
            )
        )

        XCTAssertTrue(violations.isEmpty)
    }

    func testTrailingLineTerminatorDoesNotCreateAnEmptyPhysicalLine() async {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/FileLengthFixture.swift"),
            source: "let first = 1\nlet second = 2\n"
        )
        var configuration = Configuration()
        configuration.setRuleParameter("file-length", "maxFileLength", value: 2)

        let violations = await FileLengthRule().analyze(
            sourceFile,
            in: AnalysisContext(
                sourceFiles: [sourceFile],
                workspace: URL(fileURLWithPath: "/tmp"),
                configuration: configuration
            )
        )

        XCTAssertTrue(violations.isEmpty)
    }
}

final class ParameterCountRuleTests: XCTestCase {
    func testReportsFunctionsAndConfiguredInitializersAboveGlobalThreshold() async {
        let source = """
        struct Subject {
            init(first: Int, second: Int, third: Int) {}
            func update(first: Int, second: Int, third: Int) {}
        }
        """

        let violations = await analyze(source, maximum: 2)

        XCTAssertEqual(violations.count, 2)
        XCTAssertEqual(
            Set(violations.compactMap { $0.supportingContext["parameterCount"] }),
            ["3"]
        )
        XCTAssertEqual(Set(violations.map(\.location.line)), [2, 3])
    }

    func testRuleSpecificOptionOverridesGlobalThreshold() async {
        let source = "func update(first: Int, second: Int, third: Int) {}"
        var configuration = Configuration(
            advanced: AdvancedConfiguration(
                thresholds: ThresholdConfiguration(maxParameterCount: 2)
            )
        )
        configuration.setRuleParameter("parameter-count", "maxParameterCount", value: 3)

        let violations = await analyze(source, configuration: configuration)

        XCTAssertTrue(violations.isEmpty)
    }

    func testCanExcludeInitializers() async {
        let source = "struct Subject { init(first: Int, second: Int, third: Int) {} }"
        var configuration = Configuration()
        configuration.setRuleParameter("parameter-count", "maxParameterCount", value: 2)
        configuration.setRuleParameter("parameter-count", "checkInitializers", value: false)

        let violations = await analyze(source, configuration: configuration)

        XCTAssertTrue(violations.isEmpty)
    }

    private func analyze(_ source: String, maximum: Int) async -> [Violation] {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                thresholds: ThresholdConfiguration(maxParameterCount: maximum)
            )
        )
        return await analyze(source, configuration: configuration)
    }

    private func analyze(
        _ source: String,
        configuration: Configuration
    ) async -> [Violation] {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/ParameterCountFixture.swift"),
            source: source
        )
        return await ParameterCountRule().analyze(
            sourceFile,
            in: AnalysisContext(
                sourceFiles: [sourceFile],
                workspace: URL(fileURLWithPath: "/tmp"),
                configuration: configuration
            )
        )
    }
}
