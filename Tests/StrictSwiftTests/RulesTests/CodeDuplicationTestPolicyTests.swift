import Foundation
import XCTest
@testable import SwiftAssistCore

extension CodeDuplicationRuleTests {
    func testFuzzyTestSimilarityIsOptInButExactTestClonesStillReport() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationTestRole")
        let testClassification = SourceClassification(
            role: .test,
            targetName: "AppTests",
            source: .authoritativeTarget
        )
        let first = SourceFile(
            url: root.appendingPathComponent("Tests/App/FirstTests.swift"),
            source: wrappedFunction(name: "first", body: sharedBody),
            classification: testClassification
        )
        let similar = """
        let value = fetch()
        validate(value)
        let result = transform(value)
        archive(result)
        log(result)
        finish(42)
        """
        let second = SourceFile(
            url: root.appendingPathComponent("Tests/App/SecondTests.swift"),
            source: wrappedFunction(name: "second", body: similar),
            classification: testClassification
        )
        let exact = SourceFile(
            url: root.appendingPathComponent("Tests/App/ExactTests.swift"),
            source: wrappedFunction(name: "exact", body: sharedBody),
            classification: testClassification
        )

        let fuzzyByDefault = await analyze([first, second], configuration: testConfiguration())
        let explicitlyFuzzy = await analyze(
            [first, second],
            configuration: testConfiguration(analyzeFuzzyTestMatches: true)
        )
        let exactByDefault = await analyze([first, exact], configuration: testConfiguration())

        XCTAssertTrue(fuzzyByDefault.isEmpty)
        XCTAssertEqual(explicitlyFuzzy.count, 1)
        XCTAssertEqual(explicitlyFuzzy[0].duplication?.classification, .structural)
        XCTAssertEqual(exactByDefault.count, 1)
        XCTAssertEqual(exactByDefault[0].duplication?.classification, .exact)
    }

    func testRenamedXCTestScaffoldingIsLikelyIntentional() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationXCTestScaffolding")
        let classification = SourceClassification(
            role: .test,
            targetName: "AppTests",
            source: .authoritativeTarget
        )
        let files = ["First", "Second"].map { name in
            SourceFile(
                url: root.appendingPathComponent("Tests/App/\(name)Tests.swift"),
                source: """
                import XCTest
                final class \(name)Tests: XCTestCase {
                    func testBehavior() {
                        let \(name.lowercased())Value = load()
                        validate(\(name.lowercased())Value)
                        let \(name.lowercased())Result = transform(\(name.lowercased())Value)
                        persist(\(name.lowercased())Result)
                        log(\(name.lowercased())Result)
                        finish(\(name == "First" ? 1 : 2))
                    }
                }
                """,
                classification: classification
            )
        }

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertTrue(violations.isEmpty)
    }

    func testRenamedSwiftTestingScaffoldingIsLikelyIntentional() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationSwiftTestingScaffolding")
        let classification = SourceClassification(
            role: .test,
            targetName: "AppTests",
            source: .authoritativeTarget
        )
        let files = ["First", "Second"].map { name in
            SourceFile(
                url: root.appendingPathComponent("Tests/App/\(name)Tests.swift"),
                source: """
                import Testing
                struct \(name)Tests {
                    @Test func behavior() {
                        let \(name.lowercased())Value = load()
                        validate(\(name.lowercased())Value)
                        let \(name.lowercased())Result = transform(\(name.lowercased())Value)
                        persist(\(name.lowercased())Result)
                        log(\(name.lowercased())Result)
                        finish(\(name == "First" ? 1 : 2))
                    }
                }
                """,
                classification: classification
            )
        }

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertTrue(violations.isEmpty)
    }

    func testExactTestHelpersStillProduceAReviewLead() async throws {
        let root = URL(fileURLWithPath: "/tmp/StrictSwiftDuplicationTestHelpers")
        let classification = SourceClassification(
            role: .test,
            targetName: "AppTests",
            source: .authoritativeTarget
        )
        let files = ["First", "Second"].map { name in
            SourceFile(
                url: root.appendingPathComponent("Tests/App/\(name)Tests.swift"),
                source: """
                import XCTest
                final class \(name)Tests: XCTestCase {
                    private func exerciseFixture() {
                \(sharedBody)
                    }
                }
                """,
                classification: classification
            )
        }

        let violations = await analyze(files, configuration: testConfiguration())

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].duplication?.classification, .exact)
    }
}
