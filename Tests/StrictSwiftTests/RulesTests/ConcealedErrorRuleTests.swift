import XCTest
import Foundation
@testable import SwiftAssistCore

final class ConcealedErrorRuleTests: XCTestCase {

    /// Exact empty catches belong to swallowed-error in schema v2.
    func testDoesNotDuplicateEmptyCatch() async throws {
        let source = """
        class MyClass {
            func process() {
                do {
                    try performWork()
                } catch {
                    // Empty catch
                }
            }

            func performWork() throws {}
        }
        """

        let violations = try await analyzeTemporarySource(with: ConcealedErrorRule(), source: source)

        XCTAssertEqual(violations.count, 0)
    }

    /// Exact logging-only catches belong to swallowed-error in schema v2.
    func testDoesNotDuplicateLoggingOnlyCatch() async throws {
        let source = """
        class MyClass {
            func process() {
                do {
                    try performWork()
                } catch {
                    print("Error occurred: \\(error)")
                }
            }

            func performWork() throws {}
        }
        """

        let violations = try await analyzeTemporarySource(with: ConcealedErrorRule(), source: source)

        XCTAssertEqual(violations.count, 0)
    }

    func testDetectsMinimalStateResetThatMayConcealFailure() async throws {
        let source = """
        class MyClass {
            var value: Int?

            func process() {
                do {
                    try performWork()
                } catch {
                    value = nil
                }
            }

            func performWork() throws {}
        }
        """
        let (tempDir, sourceFile) = try makeTemporarySourceFixture(source: source)
        defer { removeTemporarySourceFixture(at: tempDir) }
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: tempDir)

        let violations = await ConcealedErrorRule().analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 1)
    }

    func testAllowsCatchThatCallsAnErrorPresenter() async throws {
        let source = """
        func process() async {
            do {
                try await performWork()
            } catch {
                await show(error)
            }
        }
        """
        let (tempDir, sourceFile) = try makeTemporarySourceFixture(source: source)
        defer { removeTemporarySourceFixture(at: tempDir) }
        let context = AnalysisContext(configuration: .loadCritical(), projectRoot: tempDir)

        let violations = await ConcealedErrorRule().analyze(sourceFile, in: context)

        XCTAssertEqual(violations.count, 0)
    }

    /// Test that the rule allows proper error propagation
    func testAllowsErrorPropagation() async throws {
        let source = """
        class MyClass {
            func process() throws {
                do {
                    try performWork()
                } catch {
                    throw error
                }
            }

            func performWork() throws {}
        }
        """

        let violations = try await analyzeTemporarySource(with: ConcealedErrorRule(), source: source)

        XCTAssertEqual(violations.count, 0, "Should not flag catch that propagates error")
    }

    /// Test that the rule allows proper recovery with return
    func testAllowsProperRecoveryWithReturn() async throws {
        let source = """
        class MyClass {
            func process() -> Int? {
                do {
                    try performWork()
                    return 42
                } catch {
                    return nil
                }
            }

            func performWork() throws {}
        }
        """

        let violations = try await analyzeTemporarySource(with: ConcealedErrorRule(), source: source)

        XCTAssertEqual(violations.count, 0, "Should not flag catch with proper return recovery")
    }

    func testAllowsBareReturnAfterCancellation() async throws {
        let source = """
        func wait() async {
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                return
            }
        }
        """

        let violations = try await analyzeTemporarySource(with: ConcealedErrorRule(), source: source)

        XCTAssertTrue(violations.isEmpty)
    }
}
