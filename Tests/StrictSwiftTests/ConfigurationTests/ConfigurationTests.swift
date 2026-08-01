import Foundation
@testable import StrictSwiftCore
import XCTest

final class ConfigurationTests: XCTestCase {
    func testProfileLoading() {
        let config = Profile.critical.configuration

        XCTAssertEqual(config.profile, .critical)
        XCTAssertEqual(config.rules.memory.severity, .error)
        XCTAssertEqual(config.rules.concurrency.severity, .error)
        XCTAssertEqual(config.rules.safety.severity, .error)
        XCTAssertEqual(config.rules.performance.severity, .warning)
    }

    func testConfigurationValidation() {
        var config = Configuration.default

        // Valid configuration should not throw
        XCTAssertNoThrow(try config.validate())

        // Invalid maxJobs should throw
        config = Configuration(maxJobs: 0)
        XCTAssertThrowsError(try config.validate()) { error in
            XCTAssertEqual(error as? ConfigurationError, .invalidMaxJobs)
        }
    }

    func testConfigurationMerging() throws {
        let merged = try Configuration.load(from: nil, profile: .critical)
        XCTAssertNotEqual(merged.include.count, 0)
    }

    func testBaselineConfiguration() throws {
        let baseline = BaselineConfiguration()

        XCTAssertFalse(baseline.isExpired)
        XCTAssertEqual(baseline.schemaVersion, 2)
        XCTAssertTrue(baseline.violations.isEmpty)

        let violation = ViolationFingerprint(
            ruleId: "test-rule",
            file: "test.swift",
            line: 1,
            fingerprint: "abc123"
        )

        let newBaseline = baseline.adding(violation: violation)
        XCTAssertEqual(newBaseline.violations.count, 1)
    }

    func testBaselineSaveRejectsNonV2SchemaAndUnknownRules() throws {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("strictswift-baseline-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: output) }

        XCTAssertThrowsError(try BaselineConfiguration(schemaVersion: 1).save(to: output)) {
            XCTAssertEqual($0 as? BaselineError, .unsupportedSchemaVersion(1))
        }
        let unknown = ViolationFingerprint(
            ruleId: "removed-rule",
            file: "Source.swift",
            line: 1,
            fingerprint: "fixture"
        )
        XCTAssertThrowsError(try BaselineConfiguration(violations: [unknown]).save(to: output)) {
            XCTAssertEqual($0 as? BaselineError, .unknownRuleIdentifier("removed-rule"))
        }
    }
    
    func testUseEnhancedRulesDefault() {
        let config = Configuration()
        XCTAssertFalse(config.useEnhancedRules, "useEnhancedRules should default to false")
    }
    
    func testUseEnhancedRulesEnabled() {
        let config = Configuration(useEnhancedRules: true)
        XCTAssertTrue(config.useEnhancedRules)
    }
}
