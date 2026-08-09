import XCTest
@testable import SwiftAssistCore

final class ImportTrackerTests: XCTestCase {
    func testImportLocationsSkipLeadingTriviaAndPreserveSelectiveKind() {
        let sourceFile = SourceFile(
            url: URL(fileURLWithPath: "/tmp/import-locations.swift"),
            source: """
            // Header comment
            import Foundation
            import struct CryptoKit.SHA256
            """
        )

        XCTAssertEqual(sourceFile.imports.map(\.moduleName), ["Foundation", "CryptoKit"])
        XCTAssertEqual(sourceFile.imports.map(\.kind), [.regular, .struct])
        XCTAssertEqual(sourceFile.imports.map(\.location.line), [2, 3])
        XCTAssertEqual(sourceFile.imports.map(\.location.column), [1, 1])
    }
}
