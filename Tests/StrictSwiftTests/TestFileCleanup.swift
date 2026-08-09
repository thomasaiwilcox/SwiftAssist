import Foundation

func removeTemporaryItem(at url: URL) async {
    let temporaryRoot = FileManager.default.temporaryDirectory.standardizedFileURL
    let target = url.standardizedFileURL
    let temporaryPrefix = temporaryRoot.path + "/"
    guard target.path.hasPrefix(temporaryPrefix) else { return }
    let relativePath = String(target.path.dropFirst(temporaryPrefix.count))
    let verifiedTarget = temporaryRoot.appendingPathComponent(relativePath)
    // Detached execution is required to leave XCTest's main-actor teardown
    // closure; this task captures only the value-typed verified URL.
    await Task.detached {
        // best-effort: temporary test cleanup must not replace the test result
        try? FileManager.default.removeItem(at: verifiedTarget)
    }.value
}
