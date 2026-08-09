import Foundation

/// Stable compiler diagnostic ID to StrictSwift rule mapping. Rule selection is
/// never derived from localized diagnostic message text.
public struct CompilerDiagnosticRuleMapping: Codable, Hashable, Sendable {
    public let diagnosticId: String
    public let ruleId: String

    public init(diagnosticId: String, ruleId: String) {
        self.diagnosticId = diagnosticId
        self.ruleId = ruleId
    }
}

/// One compiler-resolved call exported by a build adapter. The enclosing
/// artifact is hashed as a whole by schema-3 compiler evidence.
public struct CompilerResolvedCall: Codable, Sendable {
    public let ruleId: String
    public let declarationUSR: String
    public let message: String
    public let file: String
    public let line: Int
    public let column: Int
    public let matchedConstruct: String?
    public let supportingContext: [String: String]

    public init(
        ruleId: String,
        declarationUSR: String,
        message: String,
        file: String,
        line: Int,
        column: Int,
        matchedConstruct: String? = nil,
        supportingContext: [String: String] = [:]
    ) {
        self.ruleId = ruleId
        self.declarationUSR = declarationUSR
        self.message = message
        self.file = file
        self.line = line
        self.column = column
        self.matchedConstruct = matchedConstruct
        self.supportingContext = supportingContext
    }
}

/// Complete normalized export produced by a semantic compiler integration.
public struct CompilerResolvedCallExportProvenance: Codable, Sendable {
    public static let sourceKitEngine = "swiftassist-sourcekit-cursorinfo"

    public let engine: String
    public let swiftVersion: String
    public let buildMetadataSHA256: String

    public init(
        engine: String = sourceKitEngine,
        swiftVersion: String,
        buildMetadataSHA256: String
    ) {
        self.engine = engine
        self.swiftVersion = swiftVersion
        self.buildMetadataSHA256 = buildMetadataSHA256
    }
}

public struct CompilerResolvedCallArtifact: Codable, Sendable {
    public static let currentSchemaVersion = 3
    public static let supportedSchemaVersions: Set<Int> = [1, 2, 3]
    public static let formatIdentifier = "strictswift-resolved-call-export"

    public let schema: Int
    public let format: String
    public let provenance: CompilerResolvedCallExportProvenance?
    public let sources: [CompilerEvidenceSource]?
    /// Exact rule families for which this export attests complete coverage.
    /// Present only in schema 3.
    public let coveredRuleIds: [String]?
    public let calls: [CompilerResolvedCall]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        provenance: CompilerResolvedCallExportProvenance? = nil,
        sources: [CompilerEvidenceSource]? = nil,
        coveredRuleIds: [String]? = nil,
        calls: [CompilerResolvedCall]
    ) {
        self.schema = schema
        self.format = format
        self.provenance = provenance
        self.sources = sources
        self.coveredRuleIds = coveredRuleIds
        self.calls = calls
    }
}

public struct CompilerEvidenceGenerationInvocation: Codable, Sendable {
    public let id: String
    public let moduleName: String
    public let compilerVersion: String
    public let arguments: String
    public let diagnostics: String
    public let exitStatus: Int32
    public let diagnosticsComplete: Bool
    public let resolvedCalls: String?
    public let resolvedCallsComplete: Bool?
    public let sources: [String]
    public let coveredRuleIds: [String]

    public init(
        id: String,
        moduleName: String,
        compilerVersion: String,
        arguments: String,
        diagnostics: String,
        exitStatus: Int32,
        diagnosticsComplete: Bool,
        resolvedCalls: String? = nil,
        resolvedCallsComplete: Bool? = nil,
        sources: [String],
        coveredRuleIds: [String]
    ) {
        self.id = id
        self.moduleName = moduleName
        self.compilerVersion = compilerVersion
        self.arguments = arguments
        self.diagnostics = diagnostics
        self.exitStatus = exitStatus
        self.diagnosticsComplete = diagnosticsComplete
        self.resolvedCalls = resolvedCalls
        self.resolvedCallsComplete = resolvedCallsComplete
        self.sources = sources
        self.coveredRuleIds = coveredRuleIds
    }
}

public struct CompilerEvidenceGenerationSpec: Codable, Sendable {
    public static let currentSchemaVersion = 3
    public static let supportedSchemaVersions: Set<Int> = [2, 3]
    public static let formatIdentifier = "strictswift-compiler-evidence-spec"

    public let schema: Int
    public let format: String
    public let producer: String
    public let diagnosticMappings: [CompilerDiagnosticRuleMapping]
    public let invocations: [CompilerEvidenceGenerationInvocation]

    public init(
        schema: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        producer: String,
        diagnosticMappings: [CompilerDiagnosticRuleMapping],
        invocations: [CompilerEvidenceGenerationInvocation]
    ) {
        self.schema = schema
        self.format = format
        self.producer = producer
        self.diagnosticMappings = diagnosticMappings
        self.invocations = invocations
    }
}
