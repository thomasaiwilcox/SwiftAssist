import Foundation

public enum TransformationIntentValueKind: String, Codable, CaseIterable, Sendable {
    case string
    case integer
    case double
    case number
    case boolean
    case object
    case stringArray = "string-array"
    case objectArray = "object-array"
}

public struct TransformationIntentField: Codable, Hashable, Sendable {
    public let name: String
    public let kind: TransformationIntentValueKind
    public let required: Bool
    public let allowedStringValues: [String]
    public let fields: [TransformationIntentField]

    public init(
        _ name: String,
        kind: TransformationIntentValueKind,
        required: Bool = false,
        allowedStringValues: [String] = [],
        fields: [TransformationIntentField] = []
    ) {
        self.name = name
        self.kind = kind
        self.required = required
        self.allowedStringValues = allowedStringValues.sorted()
        self.fields = fields.sorted { $0.name < $1.name }
    }

    public static func string(
        _ name: String,
        required: Bool = false,
        allowed: [String] = []
    ) -> TransformationIntentField {
        TransformationIntentField(
            name,
            kind: .string,
            required: required,
            allowedStringValues: allowed
        )
    }

    public static func strings(
        _ name: String,
        required: Bool = false
    ) -> TransformationIntentField {
        TransformationIntentField(name, kind: .stringArray, required: required)
    }

    public static func object(
        _ name: String,
        required: Bool = false,
        fields: [TransformationIntentField]
    ) -> TransformationIntentField {
        TransformationIntentField(name, kind: .object, required: required, fields: fields)
    }

    public static func objects(
        _ name: String,
        required: Bool = false,
        fields: [TransformationIntentField]
    ) -> TransformationIntentField {
        TransformationIntentField(name, kind: .objectArray, required: required, fields: fields)
    }
}

public struct TransformationIntentSchemaDescriptor: Codable, Hashable, Sendable {
    public let version: Int
    public let rejectsUnknownKeys: Bool
    public let fields: [TransformationIntentField]

    public init(
        version: Int = 1,
        rejectsUnknownKeys: Bool = true,
        fields: [TransformationIntentField]
    ) {
        self.version = version
        self.rejectsUnknownKeys = rejectsUnknownKeys
        self.fields = fields.sorted { $0.name < $1.name }
    }

    public static let permissive = TransformationIntentSchemaDescriptor(
        version: 1,
        rejectsUnknownKeys: false,
        fields: []
    )

    public func validate(_ intent: TransformationIntent) throws {
        guard version > 0 else {
            throw TransformationError.invalidIntent("intent schema version must be positive")
        }
        let metadata: Set<String> = ["schema", "format", "id", "recipe"]
        let supplied = Set(intent.values.keys).subtracting(metadata)
        let declared = Set(fields.map(\.name))
        if rejectsUnknownKeys {
            let unknown = supplied.subtracting(declared)
            guard unknown.isEmpty else {
                throw TransformationError.invalidIntent(
                    "unknown intent key(s): \(unknown.sorted().joined(separator: ", "))"
                )
            }
        }
        for field in fields {
            guard let value = intent.values[field.name] else {
                if field.required {
                    throw TransformationError.invalidIntent("\(field.name) is required")
                }
                continue
            }
            try validateValue(value, field: field, path: field.name)
        }
    }

    private func validateValue(
        _ value: IntentValue,
        field: TransformationIntentField,
        path: String
    ) throws {
        switch field.kind {
        case .string:
            try validateString(value, field: field, path: path)
        case .integer:
            guard case .integer = value else { throw wrongType(path, expected: field.kind) }
        case .double:
            guard case .double = value else { throw wrongType(path, expected: field.kind) }
        case .number:
            try validateNumber(value, path: path)
        case .boolean:
            guard case .boolean = value else { throw wrongType(path, expected: field.kind) }
        case .stringArray:
            try validateStringArray(value, path: path)
        case .object:
            guard let object = value.object else { throw wrongType(path, expected: field.kind) }
            try validateObject(object, fields: field.fields, path: path)
        case .objectArray:
            try validateObjectArray(value, fields: field.fields, path: path)
        }
    }

    private func validateString(
        _ value: IntentValue,
        field: TransformationIntentField,
        path: String
    ) throws {
        guard let string = value.string else { throw wrongType(path, expected: field.kind) }
        if !field.allowedStringValues.isEmpty,
           !field.allowedStringValues.contains(string) {
            throw TransformationError.invalidIntent(
                "\(path) must be one of: \(field.allowedStringValues.joined(separator: ", "))"
            )
        }
    }

    private func validateNumber(_ value: IntentValue, path: String) throws {
        switch value {
        case .integer, .double:
            return
        default:
            throw wrongType(path, expected: .number)
        }
    }

    private func validateStringArray(_ value: IntentValue, path: String) throws {
        guard let values = value.array,
              values.allSatisfy({ $0.string != nil }) else {
            throw wrongType(path, expected: .stringArray)
        }
    }

    private func validateObjectArray(
        _ value: IntentValue,
        fields: [TransformationIntentField],
        path: String
    ) throws {
        guard let values = value.array else { throw wrongType(path, expected: .objectArray) }
        for (index, element) in values.enumerated() {
            guard let object = element.object else {
                throw wrongType("\(path)[\(index)]", expected: .object)
            }
            try validateObject(object, fields: fields, path: "\(path)[\(index)]")
        }
    }

    private func validateObject(
        _ object: [String: IntentValue],
        fields: [TransformationIntentField],
        path: String
    ) throws {
        let declared = Set(fields.map(\.name))
        if rejectsUnknownKeys {
            let unknown = Set(object.keys).subtracting(declared)
            guard unknown.isEmpty else {
                throw TransformationError.invalidIntent(
                    "unknown \(path) key(s): \(unknown.sorted().joined(separator: ", "))"
                )
            }
        }
        for field in fields {
            guard let value = object[field.name] else {
                if field.required {
                    throw TransformationError.invalidIntent("\(path).\(field.name) is required")
                }
                continue
            }
            try validateValue(value, field: field, path: "\(path).\(field.name)")
        }
    }

    private func wrongType(
        _ path: String,
        expected: TransformationIntentValueKind
    ) -> TransformationError {
        .invalidIntent("\(path) must be \(expected.rawValue)")
    }
}
