import Foundation
import Yams

/// Shared on-disk encoding policy for the learning subsystem's private stores.
enum LearningStorageFile {
    /// Keeps private learning ledgers bounded while leaving room for long-lived
    /// repositories with substantial feedback history.
    static let maximumFileBytes = 32 * 1_024 * 1_024

    static func load<Value: Decodable>(
        _ type: Value.Type,
        from url: URL,
        maximumBytes: Int = maximumFileBytes
    ) throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try BoundedFileReader.read(from: url, maximumBytes: maximumBytes)
        } catch let error as BoundedFileReadError {
            let description: String
            switch error {
            case .invalidMaximumBytes:
                description = "Invalid maximum byte count '\(maximumBytes)'"
            case .exceedsMaximumBytes:
                description = "File exceeds the \(maximumBytes)-byte learning-storage limit"
            }
            throw corruptedStorageError(description, fileName: url.lastPathComponent)
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw corruptedStorageError(
                "File is not valid UTF-8",
                fileName: url.lastPathComponent
            )
        }
        do {
            // JSONDecoder silently accepts duplicate object keys. Yams rejects
            // them recursively before decoding can choose one interpretation.
            _ = try Yams.load(yaml: source)
        } catch {
            throw corruptedStorageError(
                "Ambiguous or invalid JSON: \(error.localizedDescription)",
                fileName: url.lastPathComponent
            )
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }

    static func save(
        _ value: some Encodable,
        to url: URL,
        maximumBytes: Int = maximumFileBytes
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        guard maximumBytes >= 0, data.count <= maximumBytes else {
            throw EncodingError.invalidValue(
                value,
                .init(
                    codingPath: [],
                    debugDescription: "Encoded learning storage exceeds the " +
                        "\(maximumBytes)-byte limit for \(url.lastPathComponent)."
                )
            )
        }
        try data.write(to: url, options: .atomic)
    }

    private static func corruptedStorageError(
        _ description: String,
        fileName: String
    ) -> DecodingError {
        .dataCorrupted(
            .init(
                codingPath: [],
                debugDescription: "\(description) in \(fileName)."
            )
        )
    }
}
