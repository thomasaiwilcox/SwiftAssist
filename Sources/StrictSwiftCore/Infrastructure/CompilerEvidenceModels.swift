import Foundation

/// The kind of compiler-derived fact represented by a normalized finding.
public enum CompilerEvidenceFactKind: String, Codable, Equatable, Sendable {
    case diagnostic = "compiler-diagnostic"
    case resolvedCall = "resolved-call"
}

/// One exact source identity covered by a compiler invocation.
public struct CompilerEvidenceSource: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String

    public init(path: String, sha256: String) {
        self.path = path
        self.sha256 = sha256
    }
}

/// A completed compiler invocation whose complete diagnostic stream was
/// captured by the producer.
public struct CompilerInvocationEvidence: Codable, Sendable {
    public let id: String
    public let moduleName: String
    public let compilerVersion: String
    public let argumentsSHA256: String
    public let diagnosticsSHA256: String
    public let exitStatus: Int32
    public let diagnosticsComplete: Bool
    /// SHA-256 of the complete normalized resolved-call export, when this
    /// invocation supplies resolved-call coverage.
    public let resolvedCallsSHA256: String?
    public let resolvedCallsComplete: Bool?
    public let sources: [CompilerEvidenceSource]

    public init(
        id: String,
        moduleName: String,
        compilerVersion: String,
        argumentsSHA256: String,
        diagnosticsSHA256: String,
        exitStatus: Int32,
        diagnosticsComplete: Bool,
        resolvedCallsSHA256: String? = nil,
        resolvedCallsComplete: Bool? = nil,
        sources: [CompilerEvidenceSource]
    ) {
        self.id = id
        self.moduleName = moduleName
        self.compilerVersion = compilerVersion
        self.argumentsSHA256 = argumentsSHA256
        self.diagnosticsSHA256 = diagnosticsSHA256
        self.exitStatus = exitStatus
        self.diagnosticsComplete = diagnosticsComplete
        self.resolvedCallsSHA256 = resolvedCallsSHA256
        self.resolvedCallsComplete = resolvedCallsComplete
        self.sources = sources
    }
}

/// Declares which completed invocations provide complete evidence for a rule.
public struct CompilerRuleCoverage: Codable, Sendable {
    public let ruleId: String
    public let invocationIds: [String]

    public init(ruleId: String, invocationIds: [String]) {
        self.ruleId = ruleId
        self.invocationIds = invocationIds
    }
}

/// One finding normalized by a compiler integration. The invocation and exact
/// source hash are revalidated before it can become gateable.
public struct CompilerDiagnosticEvidence: Codable, Sendable {
    public let ruleId: String
    public let invocationId: String
    public let factKind: CompilerEvidenceFactKind
    public let diagnosticId: String?
    public let declarationUSR: String?
    public let message: String
    public let file: String
    public let line: Int
    public let column: Int
    public let matchedConstruct: String?
    public let supportingContext: [String: String]

    public init(
        ruleId: String,
        invocationId: String,
        factKind: CompilerEvidenceFactKind,
        diagnosticId: String? = nil,
        declarationUSR: String? = nil,
        message: String,
        file: String,
        line: Int,
        column: Int,
        matchedConstruct: String? = nil,
        supportingContext: [String: String] = [:]
    ) {
        self.ruleId = ruleId
        self.invocationId = invocationId
        self.factKind = factKind
        self.diagnosticId = diagnosticId
        self.declarationUSR = declarationUSR
        self.message = message
        self.file = file
        self.line = line
        self.column = column
        self.matchedConstruct = matchedConstruct
        self.supportingContext = supportingContext
    }
}

extension CompilerDiagnosticEvidence {
    static func canonicalOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.file != rhs.file { return lhs.file < rhs.file }
        if lhs.line != rhs.line { return lhs.line < rhs.line }
        if lhs.column != rhs.column { return lhs.column < rhs.column }
        if lhs.ruleId != rhs.ruleId { return lhs.ruleId < rhs.ruleId }
        if lhs.invocationId != rhs.invocationId { return lhs.invocationId < rhs.invocationId }
        if lhs.diagnosticId != rhs.diagnosticId {
            return (lhs.diagnosticId ?? "") < (rhs.diagnosticId ?? "")
        }
        if lhs.message != rhs.message { return lhs.message < rhs.message }
        return canonicalKey(lhs) < canonicalKey(rhs)
    }

    private static func canonicalKey(_ value: Self) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }
}

/// Schema-v3 compiler evidence exchange format. It is intentionally separate
/// from StrictSwift findings so unbound diagnostics cannot be mistaken for an
/// analyzer report.
public struct CompilerEvidenceManifest: Codable, Sendable {
    public static let currentSchemaVersion = 3
    public static let supportedSchemaVersions: Set<Int> = [2, 3]
    public static let formatIdentifier = "strictswift-compiler-evidence"

    public let schema: Int
    public let format: String
    public let producer: String
    public let invocations: [CompilerInvocationEvidence]
    public let coverage: [CompilerRuleCoverage]
    public let findings: [CompilerDiagnosticEvidence]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        invocations: [CompilerInvocationEvidence],
        coverage: [CompilerRuleCoverage],
        findings: [CompilerDiagnosticEvidence]
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.invocations = invocations
        self.coverage = coverage
        self.findings = findings
    }
}

/// A self-contained composition of independently authoritative compiler
/// evidence inputs. Components retain their native schemas and are validated
/// independently before their disjoint rule/source coverage is combined.
public struct CompilerEvidenceBundle: Codable, Sendable {
    public static let currentSchemaVersion = 1
    public static let formatIdentifier = "swiftassist-compiler-evidence-bundle"
    public static let maximumComponentCount = 64

    public let schema: Int
    public let format: String
    public let producer: String
    public let manifests: [CompilerEvidenceManifest]
    public let resolvedCallArtifacts: [CompilerResolvedCallArtifact]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        manifests: [CompilerEvidenceManifest],
        resolvedCallArtifacts: [CompilerResolvedCallArtifact]
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.manifests = manifests
        self.resolvedCallArtifacts = resolvedCallArtifacts
    }
}

public enum CompilerEvidenceError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case invalidJSON(String)
    case unsupportedSchema(Int)
    case invalidFormat(String)
    case invalidManifest(String)
    case sourceMismatch(path: String, expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            return "Compiler evidence could not be read at '\(path)'."
        case .invalidJSON(let detail):
            return "Invalid compiler evidence JSON: \(detail)"
        case .unsupportedSchema(let schema):
            return "Unsupported compiler evidence schema \(schema); SwiftAssist supports schemas 2 and 3."
        case .invalidFormat(let format):
            return "Invalid compiler evidence format '\(format)'; expected '\(CompilerEvidenceManifest.formatIdentifier)'."
        case .invalidManifest(let detail):
            return "Invalid compiler evidence manifest: \(detail)"
        case .sourceMismatch(let path, let expected, let actual):
            return "Compiler evidence source hash mismatch for '\(path)': expected \(expected), found \(actual). Regenerate evidence from the exact sources being analyzed."
        }
    }
}
