import Foundation

/// A rule violation found during analysis
public struct Violation: Codable, Hashable, Sendable {
    /// Unique identifier for the rule that generated this violation
    public let ruleId: String
    /// Category of the rule
    public let category: RuleCategory
    /// Severity of the violation
    public let severity: DiagnosticSeverity
    /// Human-readable message
    public let message: String
    /// Primary location of the violation
    public let location: Location
    /// Additional related locations (e.g., in circular dependencies)
    public let relatedLocations: [Location]
    /// Suggested fixes (human-readable descriptions)
    public let suggestedFixes: [String]
    /// Structured fixes that can be automatically applied
    public let structuredFixes: [StructuredFix]
    /// Context information for the violation
    public let context: [String: String]
    /// Evidence tier controlling whether this finding may gate CI.
    public let evidence: EvidenceTier
    /// Strongest analysis layer used to produce the finding.
    public let provenance: FindingProvenance
    /// Whether this finding is eligible to affect process exit status.
    public let gateable: Bool
    /// The exact source construct matched by the rule, when available.
    public let matchedConstruct: String?
    /// Supporting facts used to justify the result.
    public let supportingContext: [String: String]
    /// Typed review evidence for a repeated/similar-code finding.
    public let duplication: DuplicationDecisionPacket?
    /// Typed family evidence for physical source recomposition.
    public let recomposition: RecompositionDecisionPacket?
    /// Optional content-derived identity that is unique within the finding's portable file.
    public let stableIdentityKey: String?
    /// Classified deployment role. Nil decodes legacy cached findings as production.
    public let sourceRole: SourceRole?
    /// Authoritative target name when supplied by an integration.
    public let targetName: String?

    public init(
        ruleId: String,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        message: String,
        location: Location,
        relatedLocations: [Location] = [],
        suggestedFixes: [String] = [],
        structuredFixes: [StructuredFix] = [],
        context: [String: String] = [:],
        evidence: EvidenceTier = .advisory,
        provenance: FindingProvenance = .syntax,
        gateable: Bool? = nil,
        matchedConstruct: String? = nil,
        supportingContext: [String: String] = [:],
        duplication: DuplicationDecisionPacket? = nil,
        recomposition: RecompositionDecisionPacket? = nil,
        stableIdentityKey: String? = nil,
        sourceRole: SourceRole? = nil,
        targetName: String? = nil
    ) {
        self.ruleId = ruleId
        self.category = category
        self.severity = severity
        self.message = message
        self.location = location
        self.relatedLocations = relatedLocations
        self.suggestedFixes = suggestedFixes
        self.structuredFixes = structuredFixes
        self.context = context
        self.evidence = evidence
        self.provenance = provenance
        self.gateable = evidence == .deterministic && (gateable ?? true)
        self.matchedConstruct = matchedConstruct
        self.supportingContext = supportingContext
        self.duplication = duplication
        self.recomposition = recomposition
        self.stableIdentityKey = stableIdentityKey
        self.sourceRole = sourceRole
        self.targetName = targetName
    }

    /// Whether this violation has an edit admitted by the automatic allowlist.
    public var hasAutoFix: Bool {
        structuredFixes.contains(where: AutomaticFixPolicy.canApply)
    }

    /// Whether this finding contains human/agent-reviewable structured suggestions.
    public var hasStructuredSuggestions: Bool {
        !structuredFixes.isEmpty
    }

    /// Get the preferred structured fix, if any
    public var preferredFix: StructuredFix? {
        return structuredFixes.first(where: { $0.isPreferred }) ?? structuredFixes.first
    }

    /// Get only edits labelled behavior-equivalent. Automatic application still
    /// requires membership in `AutomaticFixPolicy.allowlistedRuleIDs`.
    public var equivalentFixes: [StructuredFix] {
        structuredFixes.filter { $0.safety == .equivalent }
    }

    /// Stable identifier for this violation that persists across runs.
    /// Used for tracking feedback and correlating violations over time.
    /// Format: 16-character hex string derived from hash of key properties.
    public var stableId: String {
        // FNV-1a is deliberately used on every platform so agent/cache IDs do
        // not change between Apple and Linux toolchains. Preserve the suffix
        // beginning at a conventional source root so modular projects do not
        // collapse every `Model.swift` into one identity, while checkouts in
        // different absolute directories still agree.
        let fileIdentity = Self.portableFileIdentity(location.file)
        let input: String
        if let stableIdentityKey {
            input = "\(ruleId)|\(fileIdentity)|\(stableIdentityKey)\(stableRoleSuffix)"
        } else {
            input = "\(ruleId)|\(fileIdentity)|\(location.line)|\(location.column)|\(message)\(stableRoleSuffix)"
        }
        return Self.stableHash(input)
    }

    /// Schema-2 baselines written before file-qualified structural IDs can
    /// still match their exact file through `ViolationBaselineIndex`.
    var legacyStructuralStableId: String? {
        stableIdentityKey.map {
            Self.stableHash("\(ruleId)|\($0)\(stableRoleSuffix)")
        }
    }

    private var stableRoleSuffix: String {
        sourceRole == .test ? "|test" : ""
    }

    private static func stableHash(_ input: String) -> String {
        let offsetBasis: UInt64 = 14695981039346656037
        let prime: UInt64 = 1099511628211
        var hashValue = offsetBasis
        for byte in input.utf8 {
            hashValue ^= UInt64(byte)
            hashValue = hashValue &* prime
        }
        return String(format: "%016llx", hashValue)
    }

    static func portableFileIdentity(_ file: URL) -> String {
        let conventionalRoots: Set<String> = [
            "Sources", "Tests", "Plugins", "AppleTargets"
        ]
        let components = file.standardizedFileURL.pathComponents
        if let rootIndex = components.lastIndex(where: conventionalRoots.contains) {
            return components[rootIndex...].joined(separator: "/")
        }
        return file.lastPathComponent
    }
}

/// Violation builder for easier construction
public struct ViolationBuilder {
    public let ruleId: String
    public let category: RuleCategory
    public let location: Location

    private var severity: DiagnosticSeverity = .warning
    private var message: String = ""
    private var relatedLocations: [Location] = []
    private var suggestedFixes: [String] = []
    private var structuredFixes: [StructuredFix] = []
    private var context: [String: String] = [:]
    private var matchedConstruct: String?
    private var supportingContext: [String: String] = [:]
    private var stableIdentityKey: String?
    private var advisoryReason: String?

    public init(ruleId: String, category: RuleCategory, location: Location) {
        self.ruleId = ruleId
        self.category = category
        self.location = location
    }

    public func severity(_ severity: DiagnosticSeverity) -> ViolationBuilder {
        var builder = self
        builder.severity = severity
        return builder
    }

    public func message(_ message: String) -> ViolationBuilder {
        var builder = self
        builder.message = message
        return builder
    }

    public func addRelatedLocation(_ location: Location) -> ViolationBuilder {
        var builder = self
        builder.relatedLocations.append(location)
        return builder
    }

    public func suggestFix(_ fix: String) -> ViolationBuilder {
        var builder = self
        builder.suggestedFixes.append(fix)
        return builder
    }

    /// Add a structured fix that can be automatically applied
    public func addStructuredFix(_ fix: StructuredFix) -> ViolationBuilder {
        var builder = self
        builder.structuredFixes.append(fix)
        return builder
    }

    /// Add a structured fix using a builder closure
    public func addStructuredFix(
        title: String,
        kind: FixKind,
        configure: (inout StructuredFixBuilder) -> Void
    ) -> ViolationBuilder {
        var fixBuilder = StructuredFixBuilder(title: title, kind: kind, ruleId: ruleId)
        configure(&fixBuilder)
        return addStructuredFix(fixBuilder.build())
    }

    public func addContext(key: String, value: String) -> ViolationBuilder {
        var builder = self
        builder.context[key] = value
        return builder
    }

    public func matchedConstruct(_ construct: String) -> ViolationBuilder {
        var builder = self
        builder.matchedConstruct = construct
        return builder
    }

    /// Attach a content-derived identity that is stable within one portable file.
    /// The key must distinguish separate constructs in that file without using source offsets.
    public func stableIdentityKey(_ key: String) -> ViolationBuilder {
        var builder = self
        builder.stableIdentityKey = key
        return builder
    }

    public func addSupportingContext(key: String, value: String) -> ViolationBuilder {
        var builder = self
        builder.supportingContext[key] = value
        return builder
    }

    /// Downgrade this individual finding to a non-gating review lead.
    ///
    /// Rule metadata remains the upper authority bound: an advisory rule can
    /// never use this API to promote one of its findings to deterministic.
    public func advisory(reason: String) -> ViolationBuilder {
        var builder = self
        builder.advisoryReason = reason
        builder.supportingContext["advisoryReason"] = reason
        return builder
    }

    public func build() -> Violation {
        Violation(
            ruleId: ruleId,
            category: category,
            severity: severity,
            message: message,
            location: location,
            relatedLocations: relatedLocations,
            suggestedFixes: suggestedFixes,
            structuredFixes: structuredFixes,
            context: context,
            // Rules historically emit advisory raw findings and RuleEngine
            // raises them to the descriptor's evidence tier. Preserve that
            // direct-rule contract; `advisoryReason` is the explicit marker
            // that prevents promotion for one finding.
            evidence: .advisory,
            gateable: false,
            matchedConstruct: matchedConstruct,
            supportingContext: supportingContext,
            stableIdentityKey: stableIdentityKey
        )
    }
}

enum ViolationOrdering {
    static func deduplicated(_ violations: [Violation]) -> [Violation] {
        var seen = Set<Key>()
        return violations
            .sorted(by: precedes)
            .filter { seen.insert(Key($0)).inserted }
    }

    private static func precedes(_ lhs: Violation, _ rhs: Violation) -> Bool {
        Key(lhs) < Key(rhs)
    }

    private struct Key: Hashable, Comparable {
        let file: String
        let line: Int
        let column: Int
        let ruleID: String
        let message: String

        init(_ violation: Violation) {
            file = violation.location.file.path
            line = violation.location.line
            column = violation.location.column
            ruleID = violation.ruleId
            message = violation.message
        }

        static func < (lhs: Key, rhs: Key) -> Bool {
            if lhs.file != rhs.file { return lhs.file < rhs.file }
            if lhs.line != rhs.line { return lhs.line < rhs.line }
            if lhs.column != rhs.column { return lhs.column < rhs.column }
            if lhs.ruleID != rhs.ruleID { return lhs.ruleID < rhs.ruleID }
            return lhs.message < rhs.message
        }
    }
}
