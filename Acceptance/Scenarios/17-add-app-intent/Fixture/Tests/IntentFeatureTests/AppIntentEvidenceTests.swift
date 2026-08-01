import Foundation
import Testing

@Test func generatedIntentDelegatesWhenPresent() throws {
    let output = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/IntentFeature/Generated/CompleteTaskIntent.swift")
    guard FileManager.default.fileExists(atPath: output.path) else { return }
    let source = try String(contentsOf: output, encoding: .utf8)
    #expect(source.components(separatedBy: "CompleteTaskCommand.perform").count == 2)
}
