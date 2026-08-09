import Foundation
import Yams

public enum RepresentationPolicy: String, Codable, CaseIterable, Sendable {
    case lossless
    case versioned
    case projection
    case versionedExport = "versioned-export"
    case lossy
}

public struct RepresentationSymbol: Codable, Hashable, Sendable {
    public let module: String?
    public let symbol: String

    public init(module: String? = nil, symbol: String) {
        self.module = module
        self.symbol = symbol
    }
}

public struct RepresentationProjection: Codable, Hashable, Sendable {
    public let module: String?
    public let symbol: String
    public let policy: RepresentationPolicy
    public let lossPolicy: String?

    public init(
        module: String? = nil,
        symbol: String,
        policy: RepresentationPolicy,
        lossPolicy: String? = nil
    ) {
        self.module = module
        self.symbol = symbol
        self.policy = policy
        self.lossPolicy = lossPolicy
    }
}

public struct RepresentationFamily: Codable, Hashable, Sendable {
    public let id: String
    public let canonical: RepresentationSymbol
    public let projections: [RepresentationProjection]
}

public struct RepresentationRegistry: Codable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-representation-registry"

    public let schema: Int
    public let format: String
    public let families: [RepresentationFamily]

    public static func discover(in projectRoot: URL) throws -> RepresentationRegistry? {
        let candidates = [
            ".swiftassist/representations.yml", ".swiftassist/representations.yaml",
            ".strictswift/representations.yml", ".strictswift/representations.yaml",
        ].map { projectRoot.appendingPathComponent($0) }
        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            return nil
        }
        return try load(from: url)
    }

    public static func load(from url: URL) throws -> RepresentationRegistry {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw TransformationError.invalidIntent("representation registry exceeds 2 MiB")
        }
        let registry = try YAMLDecoder().decode(
            RepresentationRegistry.self,
            from: data
        )
        try registry.validate()
        return registry
    }

    public func family(matching symbol: String) -> RepresentationFamily? {
        families.first {
            $0.canonical.symbol == symbol || $0.projections.contains { $0.symbol == symbol }
        }
    }

    public func validate() throws {
        guard schema == Self.currentSchema, format == Self.formatIdentifier else {
            throw TransformationError.invalidIntent("invalid representation registry schema or format")
        }
        guard Set(families.map(\.id)).count == families.count else {
            throw TransformationError.invalidIntent("representation family IDs must be unique")
        }
        var assignedSymbols: [String: String] = [:]
        for family in families {
            guard isKebabCase(family.id), !family.canonical.symbol.isEmpty,
                  !family.projections.isEmpty else {
                throw TransformationError.invalidIntent("representation family identity and projections are required")
            }
            let symbols = [family.canonical.symbol] + family.projections.map(\.symbol)
            guard Set(symbols).count == symbols.count, symbols.allSatisfy({ !$0.isEmpty }) else {
                throw TransformationError.invalidIntent("representation symbols must be non-empty and unique within a family")
            }
            for symbol in symbols {
                if let existingFamily = assignedSymbols[symbol] {
                    throw TransformationError.invalidIntent(
                        "representation symbol '\(symbol)' belongs to both '\(existingFamily)' and '\(family.id)'"
                    )
                }
                assignedSymbols[symbol] = family.id
            }
            for projection in family.projections where projection.policy == .lossy {
                guard projection.lossPolicy?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                    throw TransformationError.invalidIntent(
                        "lossy projection '\(projection.symbol)' requires an explicit lossPolicy"
                    )
                }
            }
        }
    }

    private func isKebabCase(_ value: String) -> Bool {
        guard !value.isEmpty, value.first?.isLowercase == true,
              value.last?.isLetter == true || value.last?.isNumber == true,
              !value.contains("--") else { return false }
        return value.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }
    }
}
