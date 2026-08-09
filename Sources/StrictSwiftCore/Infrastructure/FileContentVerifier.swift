import Foundation

/// Compares a file with known bytes without eagerly materializing the file.
public enum FileContentVerifier {
    private static let chunkBytes = 64 * 1_024

    private enum ComparisonStep {
        case more
        case end
        case mismatch
    }

    public static func contentsOfFile(at url: URL, equalTo expected: Data) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { handle.closeFile() }

        var offset = 0
        let compareNextChunk = { () throws -> ComparisonStep in
            guard let chunk = try handle.read(upToCount: chunkBytes), !chunk.isEmpty else {
                return .end
            }
            guard chunk.count <= expected.count - offset else { return .mismatch }
            let matches = expected.withUnsafeBytes { expectedBytes in
                chunk.withUnsafeBytes { actualBytes in
                    expectedBytes[offset..<(offset + chunk.count)].elementsEqual(actualBytes)
                }
            }
            guard matches else { return .mismatch }
            offset += chunk.count
            return .more
        }
        while true {
            let step: ComparisonStep
#if canImport(ObjectiveC)
            step = try autoreleasepool(invoking: compareNextChunk)
#else
            step = try compareNextChunk()
#endif
            switch step {
            case .more:
                continue
            case .end:
                return offset == expected.count
            case .mismatch:
                return false
            }
        }
    }
}
