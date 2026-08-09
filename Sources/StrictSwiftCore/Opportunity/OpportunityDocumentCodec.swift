import Foundation
import Yams

enum OpportunityDocumentCodec {
    static func iso8601(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    static func loadInputMapping(from url: URL) throws -> [String: IntentValue] {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: OpportunityDocumentLimits.maximumRequestBytes
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw OpportunityDocumentError.invalidDocument(
                "request exceeds \(OpportunityDocumentLimits.maximumRequestBytes) bytes"
            )
        } catch let error as BoundedFileReadError {
            throw OpportunityDocumentError.invalidDocument(error.localizedDescription)
        }
        do {
            if url.pathExtension.lowercased() == "json" {
                guard let source = String(data: data, encoding: .utf8) else {
                    throw OpportunityDocumentError.invalidDocument("request is not valid UTF-8")
                }
                // JSONDecoder accepts duplicate object keys. Parse with Yams first
                // so request meaning cannot depend on decoder-specific key choice.
                _ = try Yams.load(yaml: source)
                return try JSONDecoder().decode([String: IntentValue].self, from: data)
            }
            return try YAMLDecoder().decode([String: IntentValue].self, from: data)
        } catch let error as OpportunityDocumentError {
            throw error
        } catch {
            throw OpportunityDocumentError.invalidDocument(error.localizedDescription)
        }
    }

    static func strictJSONDecode<T: Codable>(from url: URL) throws -> T {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: OpportunityDocumentLimits.maximumLedgerArtifactBytes
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw OpportunityDocumentError.invalidDocument(
                "ledger artifact exceeds \(OpportunityDocumentLimits.maximumLedgerArtifactBytes) bytes"
            )
        } catch let error as BoundedFileReadError {
            throw OpportunityDocumentError.invalidDocument(error.localizedDescription)
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw OpportunityDocumentError.invalidDocument("ledger artifact is not valid UTF-8")
        }
        do {
            // Keep duplicate-key handling consistent with signed trust documents.
            _ = try Yams.load(yaml: source)
        } catch {
            throw OpportunityDocumentError.invalidDocument(error.localizedDescription)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let value: T
        do {
            value = try decoder.decode(T.self, from: data)
        } catch {
            throw OpportunityDocumentError.invalidDocument(error.localizedDescription)
        }
        let canonical = try canonicalData(value)
        let suppliedObject = try JSONSerialization.jsonObject(with: data)
        let canonicalObject = try JSONSerialization.jsonObject(with: canonical)
        try rejectUnknownJSONKeys(suppliedObject, canonical: canonicalObject, path: "")
        return value
    }

    static func canonicalData<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func prettyData<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func requireIdentity(
        _ raw: [String: IntentValue],
        schema: Int,
        format: String
    ) throws {
        guard raw["schema"] == .integer(schema),
              raw["format"] == .string(format) else {
            throw OpportunityDocumentError.unsupportedSchema(
                "expected \(format) schema \(schema)"
            )
        }
    }

    static func rejectUnknown(
        _ object: [String: IntentValue],
        allowed: Set<String>,
        context: String
    ) throws {
        let unknown = Set(object.keys).subtracting(allowed)
        guard unknown.isEmpty else {
            throw OpportunityDocumentError.invalidDocument(
                "unknown \(context) key(s): \(unknown.sorted().joined(separator: ", "))"
            )
        }
    }

    static func strings(_ value: IntentValue?, path: String) throws -> [String] {
        guard let value else { return [] }
        guard let values = value.array,
              values.allSatisfy({ $0.string != nil }) else {
            throw OpportunityDocumentError.invalidDocument("\(path) must be a string array")
        }
        return values.compactMap(\.string)
    }

    static func optionalString(_ value: IntentValue?, path: String) throws -> String? {
        guard let value else { return nil }
        guard let string = value.string else {
            throw OpportunityDocumentError.invalidDocument("\(path) must be a string")
        }
        return string
    }

    static func decode<T: Decodable>(_ value: IntentValue?, path: String) throws -> T? {
        guard let value else { return nil }
        do {
            return try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
        } catch {
            throw OpportunityDocumentError.invalidDocument("\(path) is invalid: \(error.localizedDescription)")
        }
    }

    static func destination(_ value: IntentValue?) throws -> OpportunityInstitutionalDestination {
        guard let value else { return .undecided }
        guard let string = value.string,
              let destination = OpportunityInstitutionalDestination(rawValue: string) else {
            throw OpportunityDocumentError.invalidDocument("possibleDestination is invalid")
        }
        return destination
    }

    static func validatePortableRelativePath(_ path: String) throws {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("~"),
              !path.contains("\\") else {
            throw OpportunityDocumentError.unsafePath(path)
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw OpportunityDocumentError.unsafePath(path)
        }
    }

    private static func rejectUnknownJSONKeys(
        _ supplied: Any,
        canonical: Any,
        path: String
    ) throws {
        if let supplied = supplied as? [String: Any],
           let canonical = canonical as? [String: Any] {
            let unknown = Set(supplied.keys).subtracting(canonical.keys)
            if let key = unknown.sorted().first {
                throw OpportunityDocumentError.invalidDocument(
                    "unknown key '\(path.isEmpty ? key : path + "." + key)'"
                )
            }
            for key in supplied.keys.sorted() {
                guard let canonicalValue = canonical[key], let suppliedValue = supplied[key] else {
                    continue
                }
                try rejectUnknownJSONKeys(
                    suppliedValue,
                    canonical: canonicalValue,
                    path: path.isEmpty ? key : path + "." + key
                )
            }
        } else if let supplied = supplied as? [Any],
                  let canonical = canonical as? [Any],
                  supplied.count == canonical.count {
            for index in supplied.indices {
                try rejectUnknownJSONKeys(
                    supplied[index],
                    canonical: canonical[index],
                    path: "\(path)[\(index)]"
                )
            }
        }
    }
}
