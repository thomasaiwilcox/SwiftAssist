import Foundation
import Yams

public struct TransformationVerificationPolicy: Codable, Hashable, Sendable {
    public let build: Bool
    public let test: Bool
    public let strictSwiftCheck: Bool
    public let commandTimeoutSeconds: Int

    public init(
        build: Bool = true,
        test: Bool = true,
        strictSwiftCheck: Bool = true,
        commandTimeoutSeconds: Int = 600
    ) {
        self.build = build
        self.test = test
        self.strictSwiftCheck = strictSwiftCheck
        self.commandTimeoutSeconds = commandTimeoutSeconds
    }
}

public struct TransformationPolicy: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public let schema: Int
    public let format: String
    public let budgets: ArchitectureBudgets
    public let managedRoot: String
    public let protectedPaths: [String]
    public let verification: TransformationVerificationPolicy

    public init(
        schema: Int = currentSchema,
        format: String = "swiftassist-transformation-policy",
        budgets: ArchitectureBudgets = ArchitectureBudgets(),
        managedRoot: String = "Sources/Generated/SwiftAssist",
        protectedPaths: [String] = [],
        verification: TransformationVerificationPolicy = TransformationVerificationPolicy()
    ) {
        self.schema = schema
        self.format = format
        self.budgets = budgets
        self.managedRoot = managedRoot
        self.protectedPaths = protectedPaths
        self.verification = verification
    }

    public static func discoverAndLoad(in root: URL) throws -> TransformationPolicy {
        let names = [
            ".swiftassist/transform.yml", ".swiftassist/transform.yaml",
            ".strictswift/transform.yml", ".strictswift/transform.yaml"
        ]
        guard let url = names.map({ root.appendingPathComponent($0) }).first(where: {
            FileManager.default.fileExists(atPath: $0.path)
        }) else { return TransformationPolicy() }
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw TransformationError.invalidIntent("transformation policy exceeds 2 MiB")
        }
        let policy = try YAMLDecoder().decode(
            TransformationPolicy.self,
            from: data
        )
        guard policy.schema == currentSchema,
              ["swiftassist-transformation-policy", "strictswift-transformation-policy"].contains(policy.format),
              policy.verification.commandTimeoutSeconds > 0 else {
            throw TransformationError.invalidIntent("invalid transformation policy")
        }
        try TransformationPathValidator.validate(policy.managedRoot)
        return policy
    }

    public func isProtected(_ path: String) -> Bool {
        protectedPaths.contains {
            ConfiguredDependencyPolicy.matches(pattern: $0, candidate: path)
        }
    }
}

extension TransformationPolicy {
    private enum CodingKeys: String, CodingKey {
        case schema, format, budgets, managedRoot, protectedPaths, verification
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schema: try container.decodeIfPresent(Int.self, forKey: .schema) ?? Self.currentSchema,
            format: try container.decodeIfPresent(String.self, forKey: .format) ?? "swiftassist-transformation-policy",
            budgets: try container.decodeIfPresent(ArchitectureBudgets.self, forKey: .budgets) ?? ArchitectureBudgets(),
            managedRoot: try container.decodeIfPresent(String.self, forKey: .managedRoot) ?? "Sources/Generated/SwiftAssist",
            protectedPaths: try container.decodeIfPresent([String].self, forKey: .protectedPaths) ?? [],
            verification: try container.decodeIfPresent(TransformationVerificationPolicy.self, forKey: .verification) ?? TransformationVerificationPolicy()
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(format, forKey: .format)
        try container.encode(budgets, forKey: .budgets)
        try container.encode(managedRoot, forKey: .managedRoot)
        try container.encode(protectedPaths, forKey: .protectedPaths)
        try container.encode(verification, forKey: .verification)
    }
}

extension TransformationVerificationPolicy {
    private enum CodingKeys: String, CodingKey {
        case build, test, strictSwiftCheck, commandTimeoutSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            build: try container.decodeIfPresent(Bool.self, forKey: .build) ?? true,
            test: try container.decodeIfPresent(Bool.self, forKey: .test) ?? true,
            strictSwiftCheck: try container.decodeIfPresent(Bool.self, forKey: .strictSwiftCheck) ?? true,
            commandTimeoutSeconds: try container.decodeIfPresent(Int.self, forKey: .commandTimeoutSeconds) ?? 600
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(build, forKey: .build)
        try container.encode(test, forKey: .test)
        try container.encode(strictSwiftCheck, forKey: .strictSwiftCheck)
        try container.encode(commandTimeoutSeconds, forKey: .commandTimeoutSeconds)
    }
}
