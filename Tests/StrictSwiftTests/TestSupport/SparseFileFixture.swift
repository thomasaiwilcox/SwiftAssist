import Foundation

func writeSparseFile(at url: URL, byteCount: Int) throws {
    precondition(byteCount >= 0)
    // strictswift:ignore test-isolation -- All callers pass UUID-scoped temporary file URLs.
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try Data().write(to: url)
    let handle = try FileHandle(forWritingTo: url)
    do {
        try handle.truncate(atOffset: UInt64(byteCount))
        try handle.close()
    } catch {
        // best-effort: fallback close must not replace a truncate failure
        try? handle.close()
        throw error
    }
}
