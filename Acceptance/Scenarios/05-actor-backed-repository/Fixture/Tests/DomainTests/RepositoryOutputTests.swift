import Foundation
import Testing

@Test func generatedRepositoryIsCohesiveWhenPresent() throws {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let generated = root.appendingPathComponent("Sources/Domain/ItemRepository.swift")
    guard FileManager.default.fileExists(atPath: generated.path) else { return }
    let source = try String(contentsOf: generated, encoding: .utf8)
    #expect(source.contains("public protocol ItemRepositoryProtocol"))
    #expect(source.contains("public actor ItemRepository"))
    #expect(!source.contains("Factory"))
    #expect(!source.contains("ServiceLocator"))
}
