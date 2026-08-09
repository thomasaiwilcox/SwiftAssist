import Foundation
import Yams

public enum IntentValue: Codable, Hashable, Sendable {
    case string(String)
    case integer(Int)
    case double(Double)
    case boolean(Bool)
    case array([IntentValue])
    case object([String: IntentValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .boolean(value) }
        else if let value = try? container.decode(Int.self) { self = .integer(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([IntentValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: IntentValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .boolean(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var bool: Bool? {
        if case .boolean(let value) = self { return value }
        return nil
    }

    public var array: [IntentValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var object: [String: IntentValue]? {
        if case .object(let value) = self { return value }
        return nil
    }
}

public struct TransformationIntent: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let acceptedFormats: Set<String> = [
        "swiftassist-transformation-intent",
        "strictswift-transformation-intent"
    ]

    public let schema: Int
    public let format: String
    public let id: String
    public let recipe: String
    public let values: [String: IntentValue]

    public var recipeID: String {
        recipe.split(separator: "@", maxSplits: 1).first.map(String.init) ?? recipe
    }

    public var recipeVersion: Int? {
        let components = recipe.split(separator: "@", maxSplits: 1)
        return components.count == 2 ? Int(components[1]) : nil
    }

    public var ownership: SourceOwnershipMode? {
        string("ownership").flatMap(SourceOwnershipMode.init(rawValue:))
    }

    public func value(_ path: String) -> IntentValue? {
        let components = path.split(separator: ".").map(String.init)
        guard let first = components.first, var current = values[first] else { return nil }
        for component in components.dropFirst() {
            guard case .object(let object) = current, let next = object[component] else { return nil }
            current = next
        }
        return current
    }

    public func string(_ path: String) -> String? { value(path)?.string }
    public func bool(_ path: String) -> Bool? { value(path)?.bool }
    public func strings(_ path: String) -> [String]? { value(path)?.array?.compactMap(\.string) }
    public func object(_ path: String) -> [String: IntentValue]? { value(path)?.object }

    public var canonicalData: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(values)) ?? Data()
    }

    public var sha256: String { SHA256Digest.hexDigest(canonicalData) }

    public static func load(from url: URL) throws -> TransformationIntent {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw TransformationError.invalidIntent("intent document exceeds 2 MiB")
        }
        let decoded: [String: IntentValue]
        if url.pathExtension.lowercased() == "json" {
            decoded = try JSONDecoder().decode([String: IntentValue].self, from: data)
        } else {
            decoded = try YAMLDecoder().decode([String: IntentValue].self, from: data)
        }
        guard case .integer(let schema)? = decoded["schema"], schema == currentSchema else {
            throw TransformationError.invalidIntent("schema must be exactly \(currentSchema)")
        }
        guard case .string(let format)? = decoded["format"], acceptedFormats.contains(format) else {
            throw TransformationError.invalidIntent("format must be swiftassist-transformation-intent")
        }
        guard case .string(let id)? = decoded["id"], TransformationIdentifier.isValid(id) else {
            throw TransformationError.invalidIntent(
                "id must be a portable identifier using letters, numbers, '.', '_' or '-'"
            )
        }
        guard case .string(let recipe)? = decoded["recipe"],
              TransformationIdentifier.isValidVersionedRecipeReference(recipe) else {
            throw TransformationError.invalidIntent(
                "recipe must be an exact recipe@version using lowercase kebab-case and a positive canonical version"
            )
        }
        return TransformationIntent(
            schema: schema,
            format: format,
            id: id,
            recipe: recipe,
            values: decoded
        )
    }
}
