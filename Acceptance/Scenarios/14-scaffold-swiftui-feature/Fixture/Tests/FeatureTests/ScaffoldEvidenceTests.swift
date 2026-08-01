import Foundation
import Testing

@Test func scaffoldRemainsCohesiveWhenPresent() throws {
    let output = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/Feature/Generated/TaskProgressFeature.swift")
    guard FileManager.default.fileExists(atPath: output.path) else { return }
    let source = try String(contentsOf: output, encoding: .utf8)
    #expect(!source.contains("protocol "))
    #expect(source.contains("@Observable"))
}
