import Foundation

final class ChangeReviewFixture {
    let root: URL
    let before: URL
    let candidate: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-review-tests-\(UUID().uuidString)")
        before = root.appendingPathComponent("before")
        candidate = root.appendingPathComponent("candidate")
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
    }

    func write(_ path: String, in root: URL, source: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(source.utf8).write(to: url)
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}
