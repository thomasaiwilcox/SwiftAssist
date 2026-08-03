import Foundation
import Testing
@testable import Domain

private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/\(name)")
    return try Data(contentsOf: url)
}

@Test func oldPayloadStillDecodes() throws {
    let task = try JSONDecoder().decode(Task.self, from: fixture("task-v1.json"))
    #expect(task.id == 1)
    #expect(task.title == "Original")

    let object = try #require(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(task)) as? [String: Any]
    )
    #expect(object["note"] == nil)
}

@Test func supportedNewPayloadRoundTripsWhenFieldIsPresent() throws {
    let task = try JSONDecoder().decode(Task.self, from: fixture("task-v2.json"))
    let encoded = try JSONEncoder().encode(task)
    let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

    if Mirror(reflecting: task).children.contains(where: { $0.label == "note" }) {
        #expect(object["note"] as? String == "Migration note")
    }
    #expect(try JSONDecoder().decode(Task.self, from: encoded) == task)
}
