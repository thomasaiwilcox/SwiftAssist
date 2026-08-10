import XCTest
@testable import SwiftAssistCore

final class UnsafeDocumentationRuleTests: XCTestCase {

    private var rule: UnsafeDocumentationRule!

    override func setUp() {
        super.setUp()
        rule = UnsafeDocumentationRule()
    }

    // MARK: - Test Helpers

    private func analyze(_ source: String) async throws -> [Violation] {
        let (tempDir, sourceFile) = try makeTemporarySourceFixture(source: source)
        defer { removeTemporarySourceFixture(at: tempDir) }
        let config = Configuration.loadCritical()
        let context = AnalysisContext(configuration: config, projectRoot: tempDir)

        return await rule.analyze(sourceFile, in: context)
    }

    private func analyzeForceUnwrapWithEngine(_ source: String) async throws -> [Violation] {
        let (tempDir, sourceFile) = try makeTemporarySourceFixture(source: source)
        defer { removeTemporarySourceFixture(at: tempDir) }
        let configuration = Configuration.loadCritical()
        let context = AnalysisContext(configuration: configuration, projectRoot: tempDir)
        context.addSourceFile(sourceFile)
        let engine = try RuleEngine(rules: [ForceUnwrapRule(), UnsafeDocumentationRule()])
        return await engine.analyze(sourceFile, in: context, configuration: configuration)
    }

    // MARK: - Force Unwrap Tests

    func testDetectsForceUnwrapWithoutComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unsafe-documentation")
        XCTAssertTrue(violations.first?.message.contains("value!") ?? false)
        XCTAssertTrue(violations.first?.message.contains("SAFETY") ?? false)
    }

    func testAllowsForceUnwrapWithSafetyComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // SAFETY: value is guaranteed to be non-nil by initialization
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    func testAllowsForceUnwrapWithAdjacentInvariantRationale() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // The value is guaranteed non-nil by the initializer above.
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testDirectiveDoesNotHideAdjacentInvariantRationale() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // swift-format-ignore: NeverForceUnwrap
            // The value is always non-nil at this point.
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertTrue(violations.isEmpty)
    }

    func testMeaninglessAdjacentCommentDoesNotCountAsRationale() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // Fetch the value.
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
    }

    func testRecognizesConcreteInvariantRationalePhrases() async throws {
        let rationales = [
            "Chunks are never empty, so `.first!` is safe.",
            "The previous line established that both values are non-`nil`.",
            "Non-empty check above.",
            "`element` has a nil check above.",
            "This is always at most `upperBound` due to the guard above.",
            "The indices differ, so `position != endIndex`.",
        ]

        for rationale in rationales {
            let violations = try await analyze("""
            func example() {
                let value: Int? = 42
                // \(rationale)
                let result = value!
            }
            """)
            XCTAssertTrue(violations.isEmpty, rationale)
        }
    }

    func testBroadWordsAloneDoNotCountAsSafetyRationale() async throws {
        let comments = [
            "This is only temporary.",
            "This always crashes in debug.",
            "Cannot fix this today.",
            "This is safe.",
            "This is guaranteed to be fast.",
        ]

        for comment in comments {
            let violations = try await analyze("""
            func example() {
                let value: Int? = 42
                // \(comment)
                let result = value!
            }
            """)
            XCTAssertEqual(violations.count, 1, comment)
        }
    }

    func testGuaranteedSuccessfulOperationCountsAsSafetyRationale() async throws {
        let violations = try await analyze("""
        func example() throws {
            // The bundled fixture is guaranteed to decode successfully.
            try! dangerousOperation()
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testPriorBoundaryCheckCountsAsSafetyRationale() async throws {
        let violations = try await analyze("""
        func example(limit: Index) {
            // At start of function, `limit <= index`, and checked for
            // `limit == endIndex`.
            consume(
                offsetBy: -1,
                limitedBy: limit.inner!
            )
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testEngineCoalescesMissingDocumentationIntoForceFinding() async throws {
        let violations = try await analyzeForceUnwrapWithEngine("""
        func example() {
            let value: Int? = 42
            let result = value!
        }
        """)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "force-unwrap")
        XCTAssertEqual(violations.first?.context["documentationStatus"], "missing")
        XCTAssertTrue(violations.first?.gateable == true)
    }

    func testEngineDowngradesDocumentedForceFindingToAdvisory() async throws {
        let violations = try await analyzeForceUnwrapWithEngine("""
        func example() {
            let value: Int? = 42
            // The value is guaranteed non-nil by construction.
            let result = value!
        }
        """)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "force-unwrap")
        XCTAssertEqual(violations.first?.evidence, .advisory)
        XCTAssertFalse(violations.first?.gateable ?? true)
        XCTAssertEqual(violations.first?.context["documentationStatus"], "documented")
    }

    // MARK: - Force Try Tests

    func testDetectsForceTryWithoutComment() async throws {
        let source = """
        func example() throws {
            try! dangerousOperation()
        }

        func dangerousOperation() throws {
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unsafe-documentation")
        XCTAssertTrue(violations.first?.message.contains("try!") ?? false)
    }

    func testAllowsForceTryWithSafetyComment() async throws {
        let source = """
        func example() throws {
            // SAFETY: This operation is known to never fail in this context
            try! dangerousOperation()
        }

        func dangerousOperation() throws {
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - Force Cast Tests

    func testDetectsForceCastWithoutComment() async throws {
        let source = """
        func example() {
            let value: Any = "hello"
            let result = value as! String
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("as!") ?? false)
    }

    func testAllowsForceCastWithSafetyComment() async throws {
        let source = """
        func example() {
            let value: Any = "hello"
            // SAFETY: value is guaranteed to be a String by construction
            let result = value as! String
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - Unsafely Unwrapped Tests

    func testDetectsUnsafelyUnwrappedWithoutComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            let result = value.unsafelyUnwrapped
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unsafe-documentation")
        XCTAssertTrue(violations.first?.message.contains("unsafelyUnwrapped") ?? false)
    }

    func testAllowsUnsafelyUnwrappedWithSafetyComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // SAFETY: value is guaranteed non-nil by prior check
            let result = value.unsafelyUnwrapped
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - Unsafe Bit Cast Tests

    func testDetectsUnsafeBitCastWithoutComment() async throws {
        let source = """
        func example() {
            let value: Int = 42
            let result = unsafeBitCast(value, to: UInt.self)
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.ruleId, "unsafe-documentation")
        XCTAssertTrue(violations.first?.message.contains("unsafeBitCast") ?? false)
    }

    func testAllowsUnsafeBitCastWithSafetyComment() async throws {
        let source = """
        func example() {
            let value: Int = 42
            // SAFETY: Int and UInt have the same memory layout
            let result = unsafeBitCast(value, to: UInt.self)
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - Case Sensitivity Tests

    func testSafetyCommentIsCaseInsensitive() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // safety: lowercase works too
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    func testSafetyCommentWithDifferentCasing() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // Safety: Mixed case works
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    func testSafetyCommentRequiresAnExplanation() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // SAFETY:
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
    }

    // MARK: - Comment Position Tests

    func testSafetyCommentMustBePrecedingLine() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            let result = value! // SAFETY: same line doesn't count
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1, "Comment on same line should not be accepted")
    }

    func testSafetyCommentTooFarAway() async throws {
        let source = """
        func example() {
            // SAFETY: This comment is too far
            let value: Int? = 42
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1, "Comment not immediately before should not be accepted")
    }

    func testSafetyCommentSeparatedByBlankLineDoesNotCount() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            // SAFETY: value was initialized above

            let result = value!
        }
        """

        let violations = try await analyze(source)
        XCTAssertEqual(violations.count, 1)
    }

    // MARK: - Multiple Operations Tests

    func testMultipleUnsafeOpsEachNeedComment() async throws {
        let source = """
        func example() {
            let a: Int? = 1
            let b: Int? = 2
            let c: Int? = 3

            // SAFETY: a is guaranteed non-nil
            let x = a!
            let y = b!
            let z = c!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 2, "Should have violations for b! and c!")
        XCTAssertTrue(violations.contains(where: { $0.message.contains("b!") }))
        XCTAssertTrue(violations.contains(where: { $0.message.contains("c!") }))
    }

    func testEachOperationCanHaveItsOwnComment() async throws {
        let source = """
        func example() {
            let a: Int? = 1
            let b: Int? = 2
            let c: Int? = 3

            // SAFETY: a is guaranteed non-nil
            let x = a!
            // SAFETY: b is guaranteed non-nil
            let y = b!
            // SAFETY: c is guaranteed non-nil
            let z = c!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - Unsafe Pointer Tests

    func testDetectsUnsafePointerWithoutComment() async throws {
        let source = """
        func example() {
            let ptr = UnsafePointer<Int>.allocate(capacity: 1)
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("UnsafePointer") ?? false)
        XCTAssertEqual(violations.first?.evidence, .advisory)
        XCTAssertFalse(violations.first?.gateable ?? true)
    }

    func testDetectsUnsafeMutablePointerWithoutComment() async throws {
        let source = """
        func example() {
            let ptr = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
        XCTAssertTrue(violations.first?.message.contains("UnsafeMutablePointer") ?? false)
        XCTAssertEqual(violations.first?.evidence, .advisory)
        XCTAssertFalse(violations.first?.gateable ?? true)
    }

    func testAllowsUnsafePointerWithSafetyComment() async throws {
        let source = """
        func example() {
            // SAFETY: Pointer is deallocated properly after use
            let ptr = UnsafePointer<Int>.allocate(capacity: 1)
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    func testDoesNotMatchUserDefinedNameContainingUnsafePointerSpelling() async throws {
        let source = """
        func MyUnsafePointerFactory() -> Int { 1 }
        let value = MyUnsafePointerFactory()
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    // MARK: - Block Comment Tests

    func testRequiresExactLineSafetyCommentRatherThanBlockComment() async throws {
        let source = """
        func example() {
            let value: Int? = 42
            /* SAFETY: value is guaranteed non-nil by initialization */
            let result = value!
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 1)
    }

    // MARK: - Unchecked Sendable Tests

    func testDetectsUncheckedSendableWithoutSafetyDocumentation() async throws {
        let violations = try await analyze("""
        final class SharedState: @unchecked Sendable {
            private let lock = NSLock()
        }
        """)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.context["operation"], "unchecked-sendable")
        XCTAssertTrue(violations.first?.message.contains("@unchecked Sendable") ?? false)
    }

    func testAllowsUncheckedSendableWithVisibleInvariant() async throws {
        let violations = try await analyze("""
        /// SAFETY: `_state` is accessed only while `lock` is held.
        final class SharedState: @unchecked Sendable {
            private var _state = 0
            private let lock = NSLock()
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAllowsUncheckedSendableWithNearbyNaturalLanguageRationale() async throws {
        let violations = try await analyze("""
        // This type is safely sendable because all state is guarded by `lock`.
        final class SharedState: @unchecked Sendable {
            private var state = 0
            private let lock = NSLock()
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testAllowsCommonSendableInvariantWording() async throws {
        for rationale in [
            "Mutable state is confined to copy-on-write storage.",
            "The handle is safe to use from multiple threads after initialization.",
            "The wrapped value only contains other Sendable types.",
            "This test delegate is only used on one thread.",
        ] {
            let violations = try await analyze("""
            // \(rationale)
            final class SharedState: @unchecked Sendable {}
            """)
            XCTAssertTrue(violations.isEmpty, rationale)
        }
    }

    func testThreadUnsafeWarningIsNotAcceptedAsRationale() async throws {
        let violations = try await analyze("""
        // This object is not thread safe.
        final class SharedState: @unchecked Sendable {}
        """)

        XCTAssertEqual(violations.count, 1)
    }

    func testTypeNameInSafetyRationaleIsNotTreatedAsStalePrivateState() async throws {
        let violations = try await analyze("""
        /// SAFETY: State is guarded by a lock in `_SharedState`.
        final class SharedState: @unchecked Sendable {
            private let lock = NSLock()
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testCFunctionSuffixInSafetyRationaleIsNotTreatedAsPrivateState() async throws {
        let violations = try await analyze("""
        /// SAFETY: `ulistfmt_format` is thread safe after initialization.
        final class SharedState: @unchecked Sendable {}
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testBroadSafeClaimDoesNotDocumentUncheckedSendable() async throws {
        let violations = try await analyze("""
        // This type is safe.
        final class SharedState: @unchecked Sendable {
            private var state = 0
        }
        """)

        XCTAssertEqual(violations.count, 1)
    }

    func testDetectsSafetyDocumentationDetachedBySuppressionComment() async throws {
        let violations = try await analyze("""
        /// SAFETY: `_state` is accessed only while `lock` is held.
        // strictswift:ignore god-class -- fixture suppression
        final class SharedState: @unchecked Sendable {
            private var _state = 0
            private let lock = NSLock()
        }
        """)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.context["operation"], "unchecked-sendable")
        XCTAssertEqual(
            violations.first?.context["detached_safety_documentation"],
            "true"
        )
    }

    func testAllowsSuppressionBeforeAttachedSafetyDocumentation() async throws {
        let violations = try await analyze("""
        // strictswift:ignore god-class -- fixture suppression
        /// SAFETY: `_state` is accessed only while `lock` is held.
        final class SharedState: @unchecked Sendable {
            private var _state = 0
            private let lock = NSLock()
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testDetectsStalePrivateStateNameInUncheckedSendableDocumentation() async throws {
        let violations = try await analyze("""
        /// SAFETY: `_oldState` is accessed only while `lock` is held.
        final class SharedState: @unchecked Sendable {
            private var _state = 0
            private let lock = NSLock()
        }
        """)

        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations.first?.context["operation"], "unchecked-sendable")
        XCTAssertEqual(violations.first?.context["stale_private_identifiers"], "_oldState")
    }

    func testAllowsUncheckedSendableSafetyDocumentationInsideType() async throws {
        let violations = try await analyze("""
        final class StatelessRule: @unchecked Sendable {
            // SAFETY: The type has no mutable stored state.
            func analyze() {}
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    func testDoesNotRequireDocumentationForCheckedSendableConformance() async throws {
        let violations = try await analyze("""
        struct ImmutableValue: Sendable {
            let value: Int
        }
        """)

        XCTAssertTrue(violations.isEmpty)
    }

    // MARK: - Mixed Unsafe Operations Tests

    func testDetectsMixedUnsafeOperations() async throws {
        let source = """
        func example() {
            let opt: Int? = 42
            let any: Any = "hello"

            let a = opt!
            let b = any as! String
            try! dangerousOperation()
        }

        func dangerousOperation() throws {
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 3, "Should detect force unwrap, force cast, and force try")
    }

    func testDoesNotFlagSafeOptionalHandling() async throws {
        let source = """
        func example() {
            let value: Int? = 42

            // Safe optional handling - should not trigger violations
            if let unwrapped = value {
                print(unwrapped)
            }

            guard let unwrapped = value else { return }

            let result = value ?? 0

            let optional = value?.description
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    func testDoesNotFlagRegularTry() async throws {
        let source = """
        func example() {
            do {
                try dangerousOperation()
            } catch {
                print(error)
            }

            let result = try? dangerousOperation()
        }

        func dangerousOperation() throws {
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }

    func testDoesNotFlagConditionalCast() async throws {
        let source = """
        func example() {
            let value: Any = "hello"

            // Safe casting - should not trigger violations
            if let string = value as? String {
                print(string)
            }

            guard let string = value as? String else { return }
        }
        """

        let violations = try await analyze(source)

        XCTAssertEqual(violations.count, 0)
    }
}
