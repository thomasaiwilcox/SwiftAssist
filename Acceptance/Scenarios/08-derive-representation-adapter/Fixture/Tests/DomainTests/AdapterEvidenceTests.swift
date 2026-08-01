import Foundation
import Testing

@Test func retainedHistoricalFixtureIsValidJSON() throws {
    let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/task-v1.json")
    _ = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture))
}

@Test func generatedAdapterIsSymmetricWhenPresent() throws {
    let output = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources/Domain/Generated/TaskAdapter.swift")
    guard FileManager.default.fileExists(atPath: output.path) else { return }
    let source = try String(contentsOf: output, encoding: .utf8)
    #expect(source.contains("id: representation.id"))
    #expect(source.contains("storedTitle: domain.title"))
}
