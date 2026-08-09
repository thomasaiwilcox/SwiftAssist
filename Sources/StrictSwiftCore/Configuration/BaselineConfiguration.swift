import Foundation

/// Configuration for baseline files that track known violations
public struct BaselineConfiguration: Codable, Equatable, Sendable {
    /// Version of the baseline format
    public let schemaVersion: Int
    /// When the baseline was created
    public let created: Date
    /// Optional expiry date for temporary exceptions
    public let expires: Date?
    /// Known violations with fingerprints
    public let violations: [ViolationFingerprint]

    public init(
        schemaVersion: Int = 2,
        created: Date = Date(),
        expires: Date? = nil,
        violations: [ViolationFingerprint] = []
    ) {
        self.schemaVersion = schemaVersion
        self.created = created
        self.expires = expires
        self.violations = Set(violations).sorted()
    }

    /// Load baseline from file
    public static func load(from url: URL) throws -> BaselineConfiguration {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw BaselineError.documentTooLarge(StructuredDocumentLimits.evidenceOrState)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let baseline = try decoder.decode(BaselineConfiguration.self, from: data)
        try baseline.validate()
        return baseline
    }

    /// Save baseline to file
    public func save(to url: URL) throws {
        try validate()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url)
    }

    /// Validate both standalone and configuration-embedded baselines.
    public func validate() throws {
        guard schemaVersion == 2 else {
            throw BaselineError.unsupportedSchemaVersion(schemaVersion)
        }
        let knownRules = Set(RuleEngine.defaultRegistry.descriptors.map(\.id))
        if let unknown = violations.map(\.ruleId).sorted().first(where: { !knownRules.contains($0) }) {
            throw BaselineError.unknownRuleIdentifier(unknown)
        }
    }

    /// Check if baseline has expired
    public var isExpired: Bool {
        guard let expires = expires else { return false }
        return Date() > expires
    }

    /// Add a new violation to the baseline
    public func adding(violation: ViolationFingerprint) -> BaselineConfiguration {
        var violations = self.violations
        // Remove existing violation with same fingerprint if present
        violations.removeAll { $0 == violation }
        violations.append(violation)
        violations.sort()
        return BaselineConfiguration(
            schemaVersion: schemaVersion,
            created: created,
            expires: expires,
            violations: violations
        )
    }

    /// Remove violations that are no longer present
    public func removing(violations: [ViolationFingerprint]) -> BaselineConfiguration {
        let remainingViolations = self.violations.filter { !violations.contains($0) }
        return BaselineConfiguration(
            schemaVersion: schemaVersion,
            created: created,
            expires: expires,
            violations: remainingViolations
        )
    }
}

public enum BaselineError: Error, LocalizedError, Equatable {
    case unsupportedSchemaVersion(Int)
    case unknownRuleIdentifier(String)
    case documentTooLarge(Int)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version):
            return "Unsupported baseline schema \(version). StrictSwift v2 requires schemaVersion 2."
        case .unknownRuleIdentifier(let identifier):
            return "Baseline contains unknown v2 rule ID '\(identifier)'. Regenerate or migrate the baseline."
        case .documentTooLarge(let maximumBytes):
            return "Baseline document exceeds the \(maximumBytes)-byte limit."
        }
    }
}

/// Unique fingerprint for a violation
public struct ViolationFingerprint: Codable, Hashable, Comparable, Sendable {
    /// Rule that generated the violation
    public let ruleId: String
    /// File path relative to project root
    public let file: String
    /// Line number
    public let line: Int
    /// Stable FNV-1a fingerprint of the normalized finding identity
    public let fingerprint: String
    /// Optional structural finding ID. Nil preserves exact legacy line matching.
    public let stableId: String?
    /// Test role is recorded explicitly; nil preserves legacy production entries.
    public let sourceRole: SourceRole?

    public init(
        ruleId: String,
        file: String,
        line: Int,
        fingerprint: String,
        stableId: String? = nil,
        sourceRole: SourceRole? = nil
    ) {
        self.ruleId = ruleId
        self.file = file
        self.line = line
        self.fingerprint = fingerprint
        self.stableId = stableId
        self.sourceRole = sourceRole == .test ? .test : nil
    }

    /// Create fingerprint from a violation
    public init(violation: Violation, projectRoot: URL) {
        self.ruleId = violation.ruleId
        let relativeFile = violation.location.file.path
            .replacingOccurrences(of: projectRoot.path, with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.file = relativeFile
        self.line = violation.location.line
        self.fingerprint = Self.fingerprint(for: violation, relativeFile: relativeFile)
        self.stableId = violation.stableIdentityKey == nil ? nil : violation.stableId
        self.sourceRole = violation.sourceRole == .test ? .test : nil
    }

    /// Generate fingerprint for a violation using deterministic hashing
    private static func fingerprint(for violation: Violation, relativeFile: String) -> String {
        let content = "\(violation.ruleId):\(relativeFile):\(violation.location.line):\(violation.message)"
        let data = Data(content.utf8)

        // Simple deterministic hash function (FNV-1a 64-bit variant)
        // This provides a stable hash across processes and platforms
        let fnvOffsetBasis: UInt64 = 14695981039346656037
        let fnvPrime: UInt64 = 1099511628211

        var hash = fnvOffsetBasis
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* fnvPrime
        }

        return String(hash, radix: 16, uppercase: false)
    }

    public static func < (lhs: ViolationFingerprint, rhs: ViolationFingerprint) -> Bool {
        if lhs.file != rhs.file {
            return lhs.file < rhs.file
        }
        if lhs.line != rhs.line {
            return lhs.line < rhs.line
        }
        if lhs.sourceRole != rhs.sourceRole {
            return (lhs.sourceRole?.rawValue ?? "") < (rhs.sourceRole?.rawValue ?? "")
        }
        if lhs.ruleId != rhs.ruleId {
            return lhs.ruleId < rhs.ruleId
        }
        if lhs.stableId != rhs.stableId {
            return (lhs.stableId ?? "") < (rhs.stableId ?? "")
        }
        return lhs.fingerprint < rhs.fingerprint
    }

    fileprivate var legacyIdentity: ViolationFingerprint {
        ViolationFingerprint(
            ruleId: ruleId,
            file: file,
            line: line,
            fingerprint: fingerprint,
            sourceRole: sourceRole
        )
    }

    fileprivate var structuralIdentity: StructuralBaselineIdentity? {
        stableId.map {
            StructuralBaselineIdentity(
                ruleId: ruleId,
                file: file,
                stableId: $0,
                sourceRole: sourceRole
            )
        }
    }
}

private struct StructuralBaselineIdentity: Hashable {
    let ruleId: String
    let file: String
    let stableId: String
    let sourceRole: SourceRole?
}

/// Pre-indexed baseline membership that preserves schema-2 compatibility.
/// Structural entries match only their exact structural identity; entries from
/// older baseline files retain the original line-and-message fingerprint path.
struct ViolationBaselineIndex {
    private let structuralIdentities: Set<StructuralBaselineIdentity>
    private let legacyIdentities: Set<ViolationFingerprint>

    init(_ baseline: BaselineConfiguration) {
        structuralIdentities = Set(baseline.violations.compactMap(\.structuralIdentity))
        legacyIdentities = Set(
            baseline.violations
                .filter { $0.stableId == nil }
                .map(\.legacyIdentity)
        )
    }

    func contains(_ violation: Violation, projectRoot: URL) -> Bool {
        let fingerprint = ViolationFingerprint(violation: violation, projectRoot: projectRoot)
        if let identity = fingerprint.structuralIdentity,
           structuralIdentities.contains(identity) {
            return true
        }
        if let legacyStableId = violation.legacyStructuralStableId,
           structuralIdentities.contains(StructuralBaselineIdentity(
               ruleId: fingerprint.ruleId,
               file: fingerprint.file,
               stableId: legacyStableId,
               sourceRole: fingerprint.sourceRole
           )) {
            return true
        }
        return legacyIdentities.contains(fingerprint.legacyIdentity)
    }
}
