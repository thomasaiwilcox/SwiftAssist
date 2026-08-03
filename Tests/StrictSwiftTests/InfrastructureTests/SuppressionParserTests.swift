import XCTest
@testable import SwiftAssistCore

final class SuppressionTrackerTests: XCTestCase {
    func testStringLiteralCannotDeclareFileSuppression() {
        let source = #"let marker = "// strictswift:ignore-file all""#

        let tracker = SuppressionTracker(source: source)

        XCTAssertEqual(tracker.directiveCount, 0)
        XCTAssertFalse(tracker.isSuppressed(ruleId: "force-unwrap", line: 1))
    }

    func testBlockCommentCannotSmuggleLineDirective() {
        let source = """
        /*
         // strictswift:ignore-file all
        */
        let value = optional!
        """

        let tracker = SuppressionTracker(source: source)

        XCTAssertEqual(tracker.directiveCount, 0)
        XCTAssertFalse(tracker.isSuppressed(ruleId: "force-unwrap", line: 4))
    }

    func testDirectiveKeywordRequiresTokenBoundary() {
        let source = """
        // strictswift:ignore-filed all
        let value = optional!
        """

        let tracker = SuppressionTracker(source: source)

        XCTAssertEqual(tracker.directiveCount, 0)
        XCTAssertFalse(tracker.isSuppressed(ruleId: "force-unwrap", line: 2))
    }

    func testFileDirectiveMustBeStandalone() {
        let source = "let value = optional! // strictswift:ignore-file all"

        let tracker = SuppressionTracker(source: source)

        XCTAssertEqual(tracker.directiveCount, 0)
        XCTAssertFalse(tracker.isSuppressed(ruleId: "force-unwrap", line: 1))
    }

    func testEmptyRuleListCannotBecomeAllRules() {
        let source = """
        // strictswift:ignore , ,
        let value = optional!
        """

        let tracker = SuppressionTracker(source: source)

        XCTAssertEqual(tracker.directiveCount, 0)
        XCTAssertFalse(tracker.isSuppressed(ruleId: "force-unwrap", line: 2))
    }

    func testReasonPreservesAdditionalDoubleHyphens() throws {
        let source = """
        // strictswift:ignore force-unwrap -- tracked -- issue-42
        let value = optional!
        """

        let suppression = try XCTUnwrap(SuppressionParser.parse(source: source).first)

        XCTAssertEqual(suppression.reason, "tracked -- issue-42")
    }

    func testCRLFSourceUsesPhysicalLineNumbers() {
        let source = "// strictswift:ignore force-unwrap\r\nlet value = optional!\r\n"

        let tracker = SuppressionTracker(source: source)

        XCTAssertTrue(tracker.isSuppressed(ruleId: "force-unwrap", line: 2))
        XCTAssertFalse(tracker.isSuppressed(ruleId: "force-unwrap", line: 3))
    }

    func testValidDirectivesRetainFileLineAndRegionSemantics() {
        let source = """
        // strictswift:ignore force-unwrap
        let forced = optional!
        let cast = value as! Item // strictswift:ignore force-cast
        // strictswift:ignore-start data-race
        mutateSharedState()
        // strictswift:ignore-end
        print("visible")
        // strictswift:ignore-file print-in-production
        """

        let tracker = SuppressionTracker(source: source)

        XCTAssertTrue(tracker.isSuppressed(ruleId: "force-unwrap", line: 2))
        XCTAssertTrue(tracker.isSuppressed(ruleId: "force-cast", line: 3))
        XCTAssertTrue(tracker.isSuppressed(ruleId: "data-race", line: 5))
        XCTAssertFalse(tracker.isSuppressed(ruleId: "data-race", line: 7))
        XCTAssertTrue(tracker.isSuppressed(ruleId: "print-in-production", line: 7))
        XCTAssertFalse(tracker.isSuppressed(ruleId: "force-unwrap", line: 7))
    }

    func testSourceFileUsesCanonicalSyntaxTreeForSuppressions() {
        let source = #"let marker = "// strictswift:ignore-file all""#
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/SuppressionFixture.swift"),
            source: source
        )

        XCTAssertEqual(sourceFile.suppressionTracker.directiveCount, 0)
        XCTAssertFalse(
            sourceFile.suppressionTracker.isSuppressed(ruleId: "force-unwrap", line: 1)
        )
    }
}
