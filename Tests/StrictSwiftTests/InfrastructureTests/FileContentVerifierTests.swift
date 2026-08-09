import Foundation
import XCTest
@testable import SwiftAssistCore

final class FileContentVerifierTests: XCTestCase {
    func testStreamsExactByteComparison() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-file-comparison-\(UUID().uuidString)")
        let url = directory.appendingPathComponent("fixture.bin")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let expected = Data((0..<131_073).map { UInt8(truncatingIfNeeded: $0) })
        try expected.write(to: url)
        XCTAssertTrue(try FileContentVerifier.contentsOfFile(at: url, equalTo: expected))
        XCTAssertFalse(try FileContentVerifier.contentsOfFile(at: url, equalTo: Data(expected.dropLast())))
        XCTAssertFalse(try FileContentVerifier.contentsOfFile(at: url, equalTo: expected + Data([0])))

        var changed = expected
        changed[65_536] ^= 0xff
        XCTAssertFalse(try FileContentVerifier.contentsOfFile(at: url, equalTo: changed))
    }

    func testEmptyFileComparison() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-empty-comparison-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data().write(to: url)

        XCTAssertTrue(try FileContentVerifier.contentsOfFile(at: url, equalTo: Data()))
        XCTAssertFalse(try FileContentVerifier.contentsOfFile(at: url, equalTo: Data([0])))
    }
}
