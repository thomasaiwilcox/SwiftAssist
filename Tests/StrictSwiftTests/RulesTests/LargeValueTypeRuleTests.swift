import XCTest
@testable import SwiftAssistCore

final class LargeValueTypeRuleTests: XCTestCase {
    private let rule = LargeValueTypeRule()

    private func analyze(
        _ source: String,
        threshold: Int = 256,
        requireHotPathAnnotation: Bool = true,
        severity: DiagnosticSeverity = .info
    ) async throws -> [Violation] {
        let configuration = Configuration(
            advanced: AdvancedConfiguration(
                ruleSettings: [
                    "large-value-type": RuleSpecificConfiguration(
                        ruleId: "large-value-type",
                        severity: severity,
                        parameters: [
                            "maxStructSize": .integerValue(threshold),
                            "requireHotPathAnnotation": .booleanValue(requireHotPathAnnotation),
                        ]
                    ),
                ]
            )
        )
        return try await analyzeTemporarySource(
            with: rule,
            source: source,
            configuration: configuration
        )
    }

    func testReportsDuplicateBindingInExplicitHotPath() async throws {
        let source = sourceWithLargeStruct(callable: """
        @HotPath
        func process(_ data: LargeStruct) {
            let duplicate = data
            consume(duplicate)
        }
        """)

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].context["copy_kind"], "duplicate-binding")
        XCTAssertEqual(violations[0].context["source_binding"], "data")
        XCTAssertEqual(violations[0].context["target_binding"], "duplicate")
        XCTAssertEqual(violations[0].context["minimum_inline_bytes"], "264")
        XCTAssertEqual(violations[0].matchedConstruct, "let duplicate = data")
        XCTAssertEqual(violations[0].supportingContext["requiredFollowUp"], "compiler-ownership")
    }

    func testReportsExplicitCopyFromBorrowingParameter() async throws {
        let source = sourceWithLargeStruct(callable: """
        @PerformanceCritical
        func process(_ data: borrowing LargeStruct) {
            let duplicate = copy data
            consume(duplicate)
        }
        """)

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].context["copy_kind"], "explicit-copy")
    }

    func testDoesNotReportLargeCallableBoundaryWithoutCopy() async throws {
        let source = sourceWithLargeStruct(callable: """
        @HotPath
        func identity(_ data: LargeStruct) -> LargeStruct {
            data
        }
        """)

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAbstainsOutsideExplicitPerformanceScopeByDefault() async throws {
        let source = sourceWithLargeStruct(callable: """
        func process(_ data: LargeStruct) {
            let duplicate = data
            consume(duplicate)
        }
        """)

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testCanAnalyzeUnannotatedCopyCandidatesWhenConfigured() async throws {
        let source = sourceWithLargeStruct(callable: """
        func process(_ data: LargeStruct) {
            let duplicate = data
            consume(duplicate)
        }
        """)

        let violations = try await analyze(source, requireHotPathAnnotation: false)

        XCTAssertEqual(violations.count, 1)
    }

    func testResolvesStructDeclaredAfterCopySite() async throws {
        let properties = storedIntProperties(count: 33)
        let source = """
        @HotPath
        func process(_ data: DeclaredLater) {
            let duplicate = data
            consume(duplicate)
        }

        struct DeclaredLater {
        \(properties)
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].context["type_name"], "DeclaredLater")
    }

    func testComputedAndStaticPropertiesDoNotInflateStoredLayout() async throws {
        let computed = (0..<40).map { "    var computed\($0): Int { \($0) }" }
            .joined(separator: "\n")
        let source = """
        struct ApparentLargeStruct {
            static var shared: LargeStruct?
        \(computed)
            var stored: Int
        }

        @HotPath
        func process(_ data: ApparentLargeStruct) {
            let duplicate = data
            consume(duplicate)
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testUnknownStoredTypesDoNotReceiveInventedWordSizes() async throws {
        let fields = (0..<40).map { "    var value\($0): ExternalValue" }
            .joined(separator: "\n")
        let source = """
        struct UnknownLayout {
        \(fields)
        }

        @HotPath
        func process(_ data: UnknownLayout) {
            let duplicate = data
            consume(duplicate)
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testNestedLocalStructLayoutContributesRegardlessOfDeclarationOrder() async throws {
        let source = """
        struct Outer {
            var first: Inner
            var second: Inner
        }

        @HotPath
        func process(_ data: Outer) {
            let duplicate = data
            consume(duplicate)
        }

        struct Inner {
        \(storedIntProperties(count: 17))
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].context["minimum_inline_bytes"], "272")
    }

    func testDoesNotFlagSmallStructCopy() async throws {
        let source = """
        struct SmallStruct {
            var x: Int
            var y: Int
            var z: Int
        }

        @HotPath
        func process(_ point: SmallStruct) {
            let duplicate = point
            consume(duplicate)
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testUsesConfiguredSeverity() async throws {
        let source = sourceWithLargeStruct(callable: """
        @HotPath
        func process(_ data: LargeStruct) {
            let duplicate = data
            consume(duplicate)
        }
        """)

        let violations = try await analyze(source, severity: .warning)

        XCTAssertEqual(violations.map(\.severity), [.warning])
    }

    private func sourceWithLargeStruct(callable: String) -> String {
        """
        struct LargeStruct {
        \(storedIntProperties(count: 33))
        }

        \(callable)
        """
    }

    private func storedIntProperties(count: Int) -> String {
        (0..<count).map { "    var value\($0): Int" }.joined(separator: "\n")
    }
}
