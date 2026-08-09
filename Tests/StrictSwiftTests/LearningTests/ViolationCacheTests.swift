import XCTest
@testable import SwiftAssistCore

/// Tests for stable violation IDs and the violation cache
final class ViolationCacheTests: XCTestCase {

    // MARK: - Stable ID Tests

    func testStableIdConsistency() async throws {
        // Create a violation
        let violation = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/test/MyFile.swift"),
                line: 42,
                column: 10
            )
        )

        // The stable ID should be consistent
        let id1 = violation.stableId
        let id2 = violation.stableId
        XCTAssertEqual(id1, id2, "Stable ID should be consistent across calls")
    }

    func testStableIdFormat() async throws {
        let violation = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/test/MyFile.swift"),
                line: 42,
                column: 10
            )
        )

        let stableId = violation.stableId

        // Should be 16 hex characters
        XCTAssertEqual(stableId.count, 16)

        // Should only contain hex characters
        let hexCharacters = CharacterSet(charactersIn: "0123456789abcdef")
        XCTAssertTrue(stableId.unicodeScalars.allSatisfy { hexCharacters.contains($0) })
    }

    func testStableIdDifferentForDifferentViolations() async throws {
        let violation1 = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/test/MyFile.swift"),
                line: 42,
                column: 10
            )
        )

        // Different message should give different ID
        let violation2 = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Another force unwrap",
            location: Location(
                file: URL(fileURLWithPath: "/test/MyFile.swift"),
                line: 42,
                column: 10
            )
        )

        // Different line should give different ID
        let violation3 = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/test/MyFile.swift"),
                line: 100,
                column: 10
            )
        )

        // Different rule should give different ID
        let violation4 = Violation(
            ruleId: "force-try",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/test/MyFile.swift"),
                line: 42,
                column: 10
            )
        )

        XCTAssertNotEqual(violation1.stableId, violation2.stableId)
        XCTAssertNotEqual(violation1.stableId, violation3.stableId)
        XCTAssertNotEqual(violation1.stableId, violation4.stableId)
    }

    func testStableIdPortableAcrossPaths() async throws {
        // The stable ID should be the same regardless of full path
        // (only uses filename, not directory)

        let violation1 = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/Users/alice/project/MyFile.swift"),
                line: 42,
                column: 10
            )
        )

        let violation2 = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/Users/bob/work/MyFile.swift"),
                line: 42,
                column: 10
            )
        )

        XCTAssertEqual(violation1.stableId, violation2.stableId,
                       "Stable ID should be portable across different directory paths")
    }

    func testStableIdDistinguishesModulesAndColumns() async throws {
        let firstModule = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/checkout-a/Sources/FeatureA/Model.swift"),
                line: 42,
                column: 10
            )
        )
        let secondModule = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/checkout-b/Sources/FeatureB/Model.swift"),
                line: 42,
                column: 10
            )
        )
        let secondColumn = Violation(
            ruleId: firstModule.ruleId,
            category: firstModule.category,
            severity: firstModule.severity,
            message: firstModule.message,
            location: Location(
                file: URL(fileURLWithPath: "/checkout-c/Sources/FeatureA/Model.swift"),
                line: 42,
                column: 20
            )
        )

        XCTAssertNotEqual(firstModule.stableId, secondModule.stableId)
        XCTAssertNotEqual(firstModule.stableId, secondColumn.stableId)
    }

    func testStructuralStableIdIncludesPortableFileIdentity() {
        let firstCheckout = Violation(
            ruleId: "function-length",
            category: .complexity,
            severity: .warning,
            message: "Function is too long",
            location: Location(
                file: URL(fileURLWithPath: "/checkout-a/Sources/FeatureA/Subject.swift"),
                line: 20,
                column: 5
            ),
            stableIdentityKey: "callable:Subject.evaluate(Int)"
        )
        let secondCheckout = Violation(
            ruleId: firstCheckout.ruleId,
            category: firstCheckout.category,
            severity: firstCheckout.severity,
            message: firstCheckout.message,
            location: Location(
                file: URL(fileURLWithPath: "/checkout-b/Sources/FeatureA/Subject.swift"),
                line: 40,
                column: 5
            ),
            stableIdentityKey: firstCheckout.stableIdentityKey
        )
        let separateFile = Violation(
            ruleId: firstCheckout.ruleId,
            category: firstCheckout.category,
            severity: firstCheckout.severity,
            message: firstCheckout.message,
            location: Location(
                file: URL(fileURLWithPath: "/checkout-a/Sources/FeatureB/Subject.swift"),
                line: 20,
                column: 5
            ),
            stableIdentityKey: firstCheckout.stableIdentityKey
        )

        XCTAssertEqual(firstCheckout.stableId, secondCheckout.stableId)
        XCTAssertNotEqual(firstCheckout.stableId, separateFile.stableId)
    }

    // MARK: - Cache Tests

    func testCacheStoreAndLookup() async throws {
        let cache = ViolationCache.shared
        await cache.clear()

        let violation = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .warning,
            message: "Force unwrap detected",
            location: Location(
                file: URL(fileURLWithPath: "/test/MyFile.swift"),
                line: 42,
                column: 10
            )
        )

        await cache.storeViolations([violation])

        let retrieved = await cache.lookup(violation.stableId)
        XCTAssertNotNil(retrieved)
        XCTAssertEqual(retrieved?.ruleId, "force-unwrap")
        XCTAssertEqual(retrieved?.line, 42)
    }

    func testCacheLookupMissing() async throws {
        let cache = ViolationCache.shared
        await cache.clear()

        let retrieved = await cache.lookup("nonexistent_id")
        XCTAssertNil(retrieved)
    }

    func testCacheMultipleViolations() async throws {
        let cache = ViolationCache.shared
        await cache.clear()

        let violations = [
            Violation(
                ruleId: "force-unwrap",
                category: .safety,
                severity: .warning,
                message: "Force unwrap 1",
                location: Location(file: URL(fileURLWithPath: "/test/A.swift"), line: 10, column: 5)
            ),
            Violation(
                ruleId: "force-try",
                category: .safety,
                severity: .error,
                message: "Force try",
                location: Location(file: URL(fileURLWithPath: "/test/B.swift"), line: 20, column: 8)
            ),
            Violation(
                ruleId: "retain_cycle",
                category: .safety,
                severity: .warning,
                message: "Potential retain cycle",
                location: Location(file: URL(fileURLWithPath: "/test/C.swift"), line: 30, column: 1)
            )
        ]

        await cache.storeViolations(violations)

        let count = await cache.count()
        XCTAssertEqual(count, 3)

        // Verify each can be retrieved
        for violation in violations {
            let retrieved = await cache.lookup(violation.stableId)
            XCTAssertNotNil(retrieved, "Should find violation with id \(violation.stableId)")
            XCTAssertEqual(retrieved?.ruleId, violation.ruleId)
        }
    }

    func testCacheClear() async throws {
        let cache = ViolationCache.shared

        let violation = Violation(
            ruleId: "test_rule",
            category: .safety,
            severity: .warning,
            message: "Test",
            location: Location(file: URL(fileURLWithPath: "/test/T.swift"), line: 1, column: 1)
        )

        await cache.storeViolations([violation])
        let countBefore = await cache.count()
        XCTAssertGreaterThan(countBefore, 0)

        await cache.clear()

        let countAfter = await cache.count()
        XCTAssertEqual(countAfter, 0)
    }

    func testCachedViolationProperties() async throws {
        let cache = ViolationCache.shared
        await cache.clear()

        let violation = Violation(
            ruleId: "force-unwrap",
            category: .safety,
            severity: .error,
            message: "Test message",
            location: Location(
                file: URL(fileURLWithPath: "/path/to/TestFile.swift"),
                line: 99,
                column: 15
            )
        )

        await cache.storeViolations([violation])

        let cached = await cache.lookup(violation.stableId)
        XCTAssertNotNil(cached)
        XCTAssertEqual(cached?.stableId, violation.stableId)
        XCTAssertEqual(cached?.ruleId, "force-unwrap")
        XCTAssertEqual(cached?.category, RuleCategory.safety.rawValue)
        XCTAssertEqual(cached?.severity, DiagnosticSeverity.error.rawValue)
        XCTAssertEqual(cached?.evidence, EvidenceTier.advisory.rawValue)
        XCTAssertEqual(cached?.provenance, FindingProvenance.syntax.rawValue)
        XCTAssertFalse(cached?.gateable ?? true)
        XCTAssertEqual(cached?.message, "Test message")
        XCTAssertTrue(cached?.filePath.hasSuffix("TestFile.swift") ?? false)
        XCTAssertEqual(cached?.line, 99)
        XCTAssertEqual(cached?.column, 15)
    }

    // MARK: - Cache Size Limit Tests

    func testCacheMaxEntriesLimit() async throws {
        let cache = ViolationCache.shared
        await cache.clear()

        // Create more violations than the limit
        let maxEntries = 10
        var violations: [Violation] = []
        for i in 0..<20 {
            violations.append(Violation(
                ruleId: "rule_\(i)",
                category: .safety,
                severity: .warning,
                message: "Violation \(i)",
                location: Location(file: URL(fileURLWithPath: "/test/File\(i).swift"), line: i, column: 1)
            ))
        }

        await cache.storeViolations(violations, maxEntries: maxEntries)

        let count = await cache.count()
        XCTAssertEqual(count, maxEntries, "Cache should respect maxEntries limit")
    }

    func testCacheKeepsRecentViolationsWhenTruncating() async throws {
        let cache = ViolationCache.shared
        await cache.clear()

        // Create violations with identifiable messages
        var violations: [Violation] = []
        for i in 0..<10 {
            violations.append(Violation(
                ruleId: "rule",
                category: .safety,
                severity: .warning,
                message: "Violation number \(i)",
                location: Location(file: URL(fileURLWithPath: "/test/File\(i).swift"), line: i, column: 1)
            ))
        }

        // Store with limit of 5
        await cache.storeViolations(violations, maxEntries: 5)

        // Should have the last 5 violations (indices 5-9)
        let allViolations = await cache.allViolations()
        XCTAssertEqual(allViolations.count, 5)

        // Verify the last violation is included
        let lastViolation = try XCTUnwrap(violations.last)
        let retrieved = await cache.lookup(lastViolation.stableId)
        XCTAssertNotNil(retrieved, "Should keep recent violations")
    }

    func testCacheDefaultMaxEntries() async throws {
        // Just verify the constant exists and has a reasonable value
        XCTAssertEqual(ViolationCache.defaultMaxEntries, 5000)
    }

    func testCacheWithUnlimitedEntries() async throws {
        let cache = ViolationCache.shared
        await cache.clear()

        // Create a reasonable number of violations
        var violations: [Violation] = []
        for i in 0..<100 {
            violations.append(Violation(
                ruleId: "rule_\(i)",
                category: .safety,
                severity: .warning,
                message: "Violation \(i)",
                location: Location(file: URL(fileURLWithPath: "/test/File\(i).swift"), line: i, column: 1)
            ))
        }

        // Store with very high limit (effectively unlimited for this test)
        await cache.storeViolations(violations, maxEntries: 100000)

        let count = await cache.count()
        XCTAssertEqual(count, 100, "All violations should be stored when under limit")
    }
}
