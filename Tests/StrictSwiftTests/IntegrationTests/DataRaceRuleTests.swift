import XCTest
@testable import SwiftAssistCore

final class DataRaceRuleTests: XCTestCase {
    func testDirectInvocationAbstainsFromConcurrencyNameAndSyntaxGuesses() async {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/DataRace.swift"),
            source: """
            final class Counter {
                static var value = 0

                func update() {
                    DispatchQueue.global().async {
                        Self.value += 1
                    }
                    Thread.detachNewThread {
                        Self.value += 1
                    }
                }
            }

            func mutate(_ pointer: UnsafeMutablePointer<Int>) {
                pointer.pointee += 1
            }
            """
        )
        let context = AnalysisContext(
            sourceFiles: [sourceFile],
            workspace: URL(fileURLWithPath: "/tmp"),
            configuration: Configuration()
        )

        let findings = await DataRaceRule().analyze(sourceFile, in: context)

        XCTAssertTrue(findings.isEmpty)
    }

    func testRuleRequiresSupportedCompilerEvidenceAndHasNoHeuristicOptions() {
        let descriptor = DataRaceRule().descriptor

        XCTAssertEqual(descriptor.provenance, .compiler)
        XCTAssertEqual(descriptor.requiredCapabilities, [.compiler])
        XCTAssertTrue(descriptor.gateable)
        XCTAssertTrue(descriptor.options.isEmpty)
        XCTAssertTrue(
            SwiftPMCompilerDiagnosticExporter.supportedRuleIds.contains("data-race")
        )
    }
}
