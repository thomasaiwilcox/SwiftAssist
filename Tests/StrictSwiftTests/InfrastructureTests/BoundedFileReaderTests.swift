import Foundation
@testable import SwiftAssistCore
import XCTest

final class BoundedFileReaderTests: XCTestCase {
    func testReadsThroughExactLimitAndRejectsTheNextByte() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-bounded-reader-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("input.bin")
        let expected = Data(repeating: 0x41, count: 128 * 1_024)
        try expected.write(to: url, options: .atomic)

        XCTAssertEqual(
            try BoundedFileReader.read(from: url, maximumBytes: expected.count),
            expected
        )
        XCTAssertThrowsError(
            try BoundedFileReader.read(from: url, maximumBytes: expected.count - 1)
        ) { error in
            XCTAssertEqual(
                error as? BoundedFileReadError,
                .exceedsMaximumBytes(expected.count - 1)
            )
        }
    }

    func testRejectsInvalidLimitsBeforeOpeningTheFile() {
        let missing = URL(fileURLWithPath: "/definitely/missing/input.bin")

        XCTAssertThrowsError(
            try BoundedFileReader.read(from: missing, maximumBytes: -1)
        ) { error in
            XCTAssertEqual(error as? BoundedFileReadError, .invalidMaximumBytes(-1))
        }
        XCTAssertThrowsError(
            try BoundedFileReader.read(from: missing, maximumBytes: Int.max)
        ) { error in
            XCTAssertEqual(error as? BoundedFileReadError, .invalidMaximumBytes(Int.max))
        }
    }

    func testTestArtifactReaderEnforcesCallerSelectedBound() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-test-artifact-reader-\(UUID().uuidString)")
        let url = directory.appendingPathComponent("artifact.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeSparseFile(at: url, byteCount: 1_025)

        XCTAssertThrowsError(try readTestArtifact(from: url, maximumBytes: 1_024)) { error in
            XCTAssertEqual(error as? BoundedFileReadError, .exceedsMaximumBytes(1_024))
        }
    }
}
