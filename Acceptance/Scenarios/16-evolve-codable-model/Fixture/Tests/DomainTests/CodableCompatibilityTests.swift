import Foundation
import Testing
@testable import Domain

@Test func oldPayloadStillDecodes() throws {
    let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/task-v1.json")
    let task = try JSONDecoder().decode(Task.self, from: Data(contentsOf: fixture))
    #expect(task.id == 1)
    #expect(task.title == "Original")
}
