import Foundation

struct MemoryReviewFixture {
    let root: URL
    let baseline: URL
    let candidate: URL
    let policyURL: URL

    init(baseline baselineSource: String, candidate candidateSource: String, policy: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-memory-review-\(UUID().uuidString)")
        baseline = root.appendingPathComponent("baseline")
        candidate = root.appendingPathComponent("candidate")
        for directory in [baseline, candidate] {
            let source = directory.appendingPathComponent("Sources/App/Evaluator.swift")
            try FileManager.default.createDirectory(
                at: source.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try (directory == baseline ? baselineSource : candidateSource).write(
                to: source,
                atomically: true,
                encoding: .utf8
            )
        }
        policyURL = candidate.appendingPathComponent(".swiftassist/memory.yml")
        try FileManager.default.createDirectory(
            at: policyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try policy.write(to: policyURL, atomically: true, encoding: .utf8)
    }

    func remove() {
        // best-effort: fixture teardown must not replace the test result
        try? FileManager.default.removeItem(at: root)
    }
}
