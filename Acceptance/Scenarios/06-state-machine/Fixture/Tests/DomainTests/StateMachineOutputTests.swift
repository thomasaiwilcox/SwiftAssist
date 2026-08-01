import Foundation
import Testing

@Test func generatedTransitionTableIsExplicitWhenPresent() throws {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let generated = root.appendingPathComponent("Sources/Generated/SwiftAssist/SyncMachine.swift")
    guard FileManager.default.fileExists(atPath: generated.path) else { return }
    let source = try String(contentsOf: generated, encoding: .utf8)
    #expect(source.contains("case (.idle, .start):"))
    #expect(source.contains("throw InvalidTransition"))
}
