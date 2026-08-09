import Foundation

package enum BoundedFileReadError: Error, Equatable, LocalizedError, Sendable {
    case invalidMaximumBytes(Int)
    case exceedsMaximumBytes(Int)

    package var errorDescription: String? {
        switch self {
        case .invalidMaximumBytes(let maximumBytes):
            "Maximum byte count must be between zero and Int.max - 1; got \(maximumBytes)."
        case .exceedsMaximumBytes(let maximumBytes):
            "File exceeds the \(maximumBytes)-byte limit."
        }
    }
}

package enum BoundedFileReader {
    private static let chunkBytes = 64 * 1_024

    package static func read(from url: URL, maximumBytes: Int) throws -> Data {
        guard maximumBytes >= 0, maximumBytes < Int.max else {
            throw BoundedFileReadError.invalidMaximumBytes(maximumBytes)
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { handle.closeFile() }

        let readLimit = maximumBytes + 1
        var data = Data()
        data.reserveCapacity(min(readLimit, chunkBytes))
        while data.count < readLimit {
            let requestedBytes = min(chunkBytes, readLimit - data.count)
            guard let chunk = try handle.read(upToCount: requestedBytes),
                  !chunk.isEmpty else {
                break
            }
            data.append(chunk)
        }
        guard data.count <= maximumBytes else {
            throw BoundedFileReadError.exceedsMaximumBytes(maximumBytes)
        }
        return data
    }
}
