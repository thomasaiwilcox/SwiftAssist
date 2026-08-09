import Foundation

/// Configuration value that can represent different types
public enum ConfigurationValue: Equatable, Hashable, Sendable {
    case stringValue(String)
    case integerValue(Int)
    case doubleValue(Double)
    case booleanValue(Bool)
    case arrayValue([ConfigurationValue])
    case stringArrayValue([String])
}

// Custom Codable implementation for ConfigurationValue
// This handles decoding primitive YAML values directly (15, "text", true)
// instead of the synthesized format ({"integerValue": {"_0": 15}})
extension ConfigurationValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        // Try to decode as primitive types first
        if let intValue = try? container.decode(Int.self) {
            self = .integerValue(intValue)
            return
        }
        if let doubleValue = try? container.decode(Double.self) {
            self = .doubleValue(doubleValue)
            return
        }
        if let boolValue = try? container.decode(Bool.self) {
            self = .booleanValue(boolValue)
            return
        }
        if let stringValue = try? container.decode(String.self) {
            self = .stringValue(stringValue)
            return
        }
        // Decode homogeneous string arrays first so descriptor defaults and
        // YAML string-list options preserve their declared v2 value type.
        if let stringArrayValue = try? container.decode([String].self) {
            self = .stringArrayValue(stringArrayValue)
            return
        }
        if let arrayValue = try? container.decode([ConfigurationValue].self) {
            self = .arrayValue(arrayValue)
            return
        }

        throw DecodingError.typeMismatch(
            ConfigurationValue.self,
            DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "Unable to decode ConfigurationValue"
            )
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .stringValue(let value):
            try container.encode(value)
        case .integerValue(let value):
            try container.encode(value)
        case .doubleValue(let value):
            try container.encode(value)
        case .booleanValue(let value):
            try container.encode(value)
        case .arrayValue(let values):
            try container.encode(values)
        case .stringArrayValue(let values):
            try container.encode(values)
        }
    }
}

extension ConfigurationValue {
    public var asString: String {
        switch self {
        case .stringValue(let value): return value
        case .integerValue(let value): return String(value)
        case .doubleValue(let value): return String(value)
        case .booleanValue(let value): return String(value)
        case .arrayValue(let values): return "[\(values.map(\.asString).joined(separator: ", "))]"
        case .stringArrayValue(let values): return "[\(values.joined(separator: ", "))]"
        }
    }

    public var asInt: Int? {
        switch self {
        case .integerValue(let value): return value
        case .stringValue(let value): return Int(value)
        default: return nil
        }
    }

    public var asBool: Bool? {
        switch self {
        case .booleanValue(let value): return value
        case .stringValue(let value): return Bool(value.lowercased())
        default: return nil
        }
    }

    public var asArray: [ConfigurationValue]? {
        switch self {
        case .arrayValue(let values): return values
        case .stringArrayValue(let values): return values.map { .stringValue($0) }
        default: return nil
        }
    }

    // Keep original names for backwards compatibility but deprecate them
    @available(*, deprecated, renamed: "asString")
    public var stringValue: String { asString }

    @available(*, deprecated, renamed: "asInt")
    public var integerValue: Int? { asInt }

    @available(*, deprecated, renamed: "asBool")
    public var boolValue: Bool? { asBool }

    @available(*, deprecated, renamed: "asArray")
    public var arrayValue: [ConfigurationValue]? { asArray }

    /// Create a ConfigurationValue from any value
    public static func create(_ value: Any) -> ConfigurationValue {
        // strictswift:ignore dynamic-cast -- This adapter recursively closes an explicitly untyped configuration boundary into ConfigurationValue.
        if let stringValue = value as? String {
            return .stringValue(stringValue)
        } else if let integerValue = value as? Int {
            return .integerValue(integerValue)
        } else if let doubleValue = value as? Double {
            return .doubleValue(doubleValue)
        } else if let booleanValue = value as? Bool {
            return .booleanValue(booleanValue)
        } else if let stringArrayValue = value as? [String] {
            return .stringArrayValue(stringArrayValue)
        } else if let arrayValue = value as? [Any] {
            return .arrayValue(arrayValue.map { create($0) })
        } else {
            // Fallback to string representation
            return .stringValue(String(describing: value))
        }
    }
}

/// Protocol for types that can be created from ConfigurationValue
public protocol ConfigurationValueRepresentable {
    init?(from value: ConfigurationValue)
}

// Default implementations for common types
extension Int: ConfigurationValueRepresentable {
    public init?(from value: ConfigurationValue) {
        switch value {
        case .integerValue(let intValue): self = intValue
        case .stringValue(let stringValue):
            if let intValue = Int(stringValue) {
                self = intValue
            } else {
                return nil
            }
        default: return nil
        }
    }
}

extension Double: ConfigurationValueRepresentable {
    public init?(from value: ConfigurationValue) {
        switch value {
        case .doubleValue(let doubleValue): self = doubleValue
        case .integerValue(let intValue): self = Double(intValue)
        case .stringValue(let stringValue):
            if let doubleValue = Double(stringValue) {
                self = doubleValue
            } else {
                return nil
            }
        default: return nil
        }
    }
}


extension Bool: ConfigurationValueRepresentable {
    public init?(from value: ConfigurationValue) {
        switch value {
        case .booleanValue(let boolValue): self = boolValue
        case .stringValue(let stringValue):
            switch stringValue.lowercased() {
            case "true", "yes", "1", "on": self = true
            case "false", "no", "0", "off": self = false
            default: return nil
            }
        default: return nil
        }
    }
}

extension String: ConfigurationValueRepresentable {
    public init?(from value: ConfigurationValue) {
        switch value {
        case .stringValue(let stringValue): self = stringValue
        default: self = value.asString
        }
    }
}

extension Array: ConfigurationValueRepresentable where Element: ConfigurationValueRepresentable {
    public init?(from value: ConfigurationValue) {
        guard let configValues = value.asArray else { return nil }
        var elements: [Element] = []
        elements.reserveCapacity(configValues.count)
        for configValue in configValues {
            guard let element = Element(from: configValue) else { return nil }
            elements.append(element)
        }
        self = elements
    }
}
