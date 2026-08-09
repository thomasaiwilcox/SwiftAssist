import Foundation
import XCTest
@testable import SwiftAssistCore

extension LearningSystemTests {
    func createTestViolation(ruleId: String, line: Int) -> Violation {
        let location = Location(
            file: URL(fileURLWithPath: "/test/file.swift"),
            line: line,
            column: 1
        )
        return Violation(
            ruleId: ruleId,
            category: .safety,
            severity: .warning,
            message: "Test violation",
            location: location
        )
    }

    func writeCorrectionFixture(
        version: Int = 1,
        _ corrections: [LearnedCorrections.CorrectionEntry]
    ) throws {
        try correctionFixtureData(version: version, corrections).write(
            to: tempDir.appendingPathComponent(LearnedCorrections.defaultFileName),
            options: .atomic
        )
    }

    func correctionFixtureData(
        version: Int = 1,
        _ corrections: [LearnedCorrections.CorrectionEntry]
    ) throws -> Data {
        let fixture = CorrectionStorageFixture(
            version: version,
            lastUpdated: Date(timeIntervalSince1970: 0),
            corrections: corrections
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(fixture)
    }

    func writeStatisticsFixture(
        version: Int = 1,
        rules: [PatternStatistics.RuleStatistics],
        patterns: [PatternStatistics.PatternStats]
    ) throws {
        let fixture = StatisticsStorageFixture(
            version: version,
            lastUpdated: Date(timeIntervalSince1970: 0),
            ruleStatistics: rules,
            patternStatistics: patterns
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(fixture).write(
            to: tempDir.appendingPathComponent(PatternStatistics.defaultFileName),
            options: .atomic
        )
    }

    func statisticsLoadError(_ statistics: PatternStatistics) async -> Error? {
        do {
            try await statistics.load()
            return nil
        } catch {
            return error
        }
    }

    func correctionsLoadError(_ corrections: LearnedCorrections) async -> Error? {
        do {
            try await corrections.load()
            return nil
        } catch {
            return error
        }
    }

    func assertLearningDataCorruption(
        _ error: Error?,
        field: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let error else {
            XCTFail("Expected a data-corrupted decoding error", file: file, line: line)
            return
        }
        guard case let DecodingError.dataCorrupted(context) = error else {
            XCTFail(
                "Expected a data-corrupted decoding error, got \(String(describing: error))",
                file: file,
                line: line
            )
            return
        }
        XCTAssertTrue(
            context.debugDescription.contains(field),
            context.debugDescription,
            file: file,
            line: line
        )
    }

    struct CorrectionStorageFixture: Encodable {
        let version: Int
        let lastUpdated: Date
        let corrections: [LearnedCorrections.CorrectionEntry]
    }

    struct StatisticsStorageFixture: Encodable {
        let version: Int
        let lastUpdated: Date
        let ruleStatistics: [PatternStatistics.RuleStatistics]
        let patternStatistics: [PatternStatistics.PatternStats]
    }

    struct LearningStorageFixture: Codable, Equatable {
        let value: Int
    }
}
