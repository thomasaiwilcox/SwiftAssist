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
    public let sources: [CompilerEvidenceSource]

    public init(
        id: String,
        moduleName: String,
        compilerVersion: String,
        argumentsSHA256: String,
        diagnosticsSHA256: String,
        exitStatus: Int32,
        diagnosticsComplete: Bool,
        sources: [CompilerEvidenceSource]
    ) {
        self.id = id
        self.moduleName = moduleName
        self.compilerVersion = compilerVersion
        self.argumentsSHA256 = argumentsSHA256
        self.diagnosticsSHA256 = diagnosticsSHA256
        self.exitStatus = exitStatus
        self.diagnosticsComplete = diagnosticsComplete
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

/// Schema-v2 compiler evidence exchange format. It is intentionally separate
/// from StrictSwift findings so unbound diagnostics cannot be mistaken for an
/// analyzer report.
public struct CompilerEvidenceManifest: Codable, Sendable {
    public static let currentSchemaVersion = 2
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
            return "Unsupported compiler evidence schema \(schema); StrictSwift v2 requires schema 2."
        case .invalidFormat(let format):
            return "Invalid compiler evidence format '\(format)'; expected '\(CompilerEvidenceManifest.formatIdentifier)'."
        case .invalidManifest(let detail):
            return "Invalid compiler evidence manifest: \(detail)"
        case .sourceMismatch(let path, let expected, let actual):
            return "Compiler evidence source hash mismatch for '\(path)': expected \(expected), found \(actual). Regenerate evidence from the exact sources being analyzed."
        }
    }
}

/// Validated, immutable view of compiler evidence for one analysis run.
public struct CompilerEvidenceStore: Sendable {
    private static let manifestKeys: Set<String> = [
        "schema", "format", "producer", "invocations", "coverage", "findings",
    ]
    private static let invocationKeys: Set<String> = [
        "id", "moduleName", "compilerVersion", "argumentsSHA256",
        "diagnosticsSHA256", "exitStatus", "diagnosticsComplete", "sources",
    ]
    private static let sourceKeys: Set<String> = ["path", "sha256"]
    private static let coverageKeys: Set<String> = ["ruleId", "invocationIds"]
    private static let findingKeys: Set<String> = [
        "ruleId", "invocationId", "factKind", "diagnosticId",
        "declarationUSR", "message", "file", "line", "column",
        "matchedConstruct", "supportingContext",
    ]

    private let projectRoot: URL
    private let invocationsById: [String: CompilerInvocationEvidence]
    private let coveredPathsByRule: [String: Set<String>]
    private let findingsByRuleAndPath: [String: [String: [CompilerDiagnosticEvidence]]]
    public let manifestSHA256: String

    public static func load(
        from url: URL,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        compilerRuleIds: Set<String>
    ) throws -> CompilerEvidenceStore {
        guard let data = try? Data(contentsOf: url) else {
            throw CompilerEvidenceError.unreadable(url.path)
        }
        try validateJSONShape(data)
        let manifest: CompilerEvidenceManifest
        do {
            manifest = try JSONDecoder().decode(CompilerEvidenceManifest.self, from: data)
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
        return try CompilerEvidenceStore(
            manifest: manifest,
            manifestSHA256: SHA256Digest.hexDigest(data),
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            compilerRuleIds: compilerRuleIds
        )
    }

    private static func validateJSONShape(_ data: Data) throws {
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CompilerEvidenceError.invalidJSON(error.localizedDescription)
        }
        guard let object = raw as? [String: Any] else {
            throw CompilerEvidenceError.invalidManifest("top-level value must be an object")
        }
        guard let schema = object["schema"] as? Int else {
            throw CompilerEvidenceError.invalidManifest("integer schema is required")
        }
        guard schema == CompilerEvidenceManifest.currentSchemaVersion else {
            throw CompilerEvidenceError.unsupportedSchema(schema)
        }
        try rejectUnknownKeys(
            object,
            allowed: manifestKeys,
            path: "manifest"
        )
        if let invocations = object["invocations"] as? [[String: Any]] {
            for (index, invocation) in invocations.enumerated() {
                try rejectUnknownKeys(
                    invocation,
                    allowed: invocationKeys,
                    path: "invocations[\(index)]"
                )
                if let sources = invocation["sources"] as? [[String: Any]] {
                    for (sourceIndex, source) in sources.enumerated() {
                        try rejectUnknownKeys(
                            source,
                            allowed: sourceKeys,
                            path: "invocations[\(index)].sources[\(sourceIndex)]"
                        )
                    }
                }
            }
        }
        if let coverage = object["coverage"] as? [[String: Any]] {
            for (index, entry) in coverage.enumerated() {
                try rejectUnknownKeys(
                    entry,
                    allowed: coverageKeys,
                    path: "coverage[\(index)]"
                )
            }
        }
        if let findings = object["findings"] as? [[String: Any]] {
            for (index, finding) in findings.enumerated() {
                try rejectUnknownKeys(
                    finding,
                    allowed: findingKeys,
                    path: "findings[\(index)]"
                )
            }
        }
    }

    private static func rejectUnknownKeys(
        _ object: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw CompilerEvidenceError.invalidManifest("unknown key '\(path).\(key)'")
        }
    }

    public func covers(ruleId: String, sourceFile: SourceFile) -> Bool {
        coveredPathsByRule[ruleId]?.contains(relativePath(for: sourceFile.url)) == true
    }

    public func fullyCovers(ruleIds: Set<String>, sourceFiles: [SourceFile]) -> Bool {
        ruleIds.allSatisfy { ruleId in
            sourceFiles.allSatisfy { covers(ruleId: ruleId, sourceFile: $0) }
        }
    }

    public func fullyCovers(ruleSources: [String: [SourceFile]]) -> Bool {
        !ruleSources.isEmpty && ruleSources.allSatisfy { ruleId, sourceFiles in
            !sourceFiles.isEmpty && sourceFiles.allSatisfy {
                covers(ruleId: ruleId, sourceFile: $0)
            }
        }
    }

    public func violations(
        ruleId: String,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity
    ) -> [Violation] {
        let relativePath = relativePath(for: sourceFile.url)
        return findingsByRuleAndPath[ruleId]?[relativePath, default: []].map { finding in
            let invocation = invocationsById[finding.invocationId]
            var context = finding.supportingContext
            context["compilerInvocationId"] = finding.invocationId
            context["compilerEvidenceSHA256"] = manifestSHA256
            context["compilerFactKind"] = finding.factKind.rawValue
            if let diagnosticId = finding.diagnosticId {
                context["compilerDiagnosticId"] = diagnosticId
            }
            if let declarationUSR = finding.declarationUSR {
                context["resolvedDeclarationUSR"] = declarationUSR
            }
            if let invocation {
                context["compilerVersion"] = invocation.compilerVersion
                context["moduleName"] = invocation.moduleName
            }
            return Violation(
                ruleId: ruleId,
                category: category,
                severity: severity,
                message: finding.message,
                location: Location(file: sourceFile.url, line: finding.line, column: finding.column),
                evidence: .deterministic,
                provenance: .compiler,
                gateable: true,
                matchedConstruct: finding.matchedConstruct,
                supportingContext: context
            )
        } ?? []
    }

    private init(
        manifest: CompilerEvidenceManifest,
        manifestSHA256: String,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        compilerRuleIds: Set<String>
    ) throws {
        try Self.validateManifestHeader(manifest)
        let analyzedByRelativePath = Dictionary(uniqueKeysWithValues: sourceFiles.map {
            (Self.relativePath(for: $0.url, projectRoot: projectRoot), $0)
        })
        let invocationState = try Self.validateInvocations(
            manifest.invocations,
            projectRoot: projectRoot,
            analyzedByRelativePath: analyzedByRelativePath
        )
        let coverageState = try Self.validateCoverage(
            manifest.coverage,
            compilerRuleIds: compilerRuleIds,
            invocationsById: invocationState.invocationsById,
            sourceHashesByInvocation: invocationState.sourceHashesByInvocation
        )
        let findings = try Self.validateFindings(
            manifest.findings,
            compilerRuleIds: compilerRuleIds,
            invocationIdsByRule: coverageState.invocationIdsByRule,
            sourceHashesByInvocation: invocationState.sourceHashesByInvocation,
            analyzedByRelativePath: analyzedByRelativePath
        )

        self.projectRoot = projectRoot.standardizedFileURL
        self.invocationsById = invocationState.invocationsById
        self.coveredPathsByRule = coverageState.coveredPathsByRule
        self.findingsByRuleAndPath = findings
        self.manifestSHA256 = manifestSHA256
    }

    private static func validateManifestHeader(_ manifest: CompilerEvidenceManifest) throws {
        guard manifest.schema == CompilerEvidenceManifest.currentSchemaVersion else {
            throw CompilerEvidenceError.unsupportedSchema(manifest.schema)
        }
        guard manifest.format == CompilerEvidenceManifest.formatIdentifier else {
            throw CompilerEvidenceError.invalidFormat(manifest.format)
        }
        guard !manifest.producer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CompilerEvidenceError.invalidManifest("producer must not be empty")
        }
        let invocationIds = manifest.invocations.map(\.id)
        guard Set(invocationIds).count == invocationIds.count else {
            throw CompilerEvidenceError.invalidManifest("invocation IDs must be unique")
        }
    }

    private static func validateInvocations(
        _ invocations: [CompilerInvocationEvidence],
        projectRoot: URL,
        analyzedByRelativePath: [String: SourceFile]
    ) throws -> InvocationValidationState {
        let invocationsById = Dictionary(uniqueKeysWithValues: invocations.map { ($0.id, $0) })
        var sourceHashesByInvocation: [String: [String: String]] = [:]
        for invocation in invocations {
            guard !invocation.id.isEmpty, !invocation.moduleName.isEmpty, !invocation.compilerVersion.isEmpty else {
                throw CompilerEvidenceError.invalidManifest("invocation ID, module name, and compiler version must not be empty")
            }
            guard Self.isSHA256(invocation.argumentsSHA256) else {
                throw CompilerEvidenceError.invalidManifest("invocation '\(invocation.id)' has an invalid argumentsSHA256")
            }
            guard Self.isSHA256(invocation.diagnosticsSHA256) else {
                throw CompilerEvidenceError.invalidManifest("invocation '\(invocation.id)' has an invalid diagnosticsSHA256")
            }
            guard (0...255).contains(invocation.exitStatus) else {
                throw CompilerEvidenceError.invalidManifest("invocation '\(invocation.id)' has an invalid exitStatus")
            }
            guard invocation.diagnosticsComplete else {
                throw CompilerEvidenceError.invalidManifest("invocation '\(invocation.id)' does not attest a complete diagnostic stream")
            }
            let paths = invocation.sources.map(\.path)
            guard !paths.isEmpty, Set(paths).count == paths.count else {
                throw CompilerEvidenceError.invalidManifest("invocation '\(invocation.id)' must contain unique source paths")
            }
            var hashes: [String: String] = [:]
            for source in invocation.sources {
                hashes[source.path] = source.sha256
                try validateSource(
                    source,
                    projectRoot: projectRoot,
                    analyzedByRelativePath: analyzedByRelativePath
                )
            }
            sourceHashesByInvocation[invocation.id] = hashes
        }
        return InvocationValidationState(
            invocationsById: invocationsById,
            sourceHashesByInvocation: sourceHashesByInvocation
        )
    }

    private static func validateSource(
        _ source: CompilerEvidenceSource,
        projectRoot: URL,
        analyzedByRelativePath: [String: SourceFile]
    ) throws {
        try validateRelativePath(source.path)
        guard isSHA256(source.sha256) else {
            throw CompilerEvidenceError.invalidManifest("source '\(source.path)' has an invalid SHA-256")
        }
        let sourceURL = try containedURL(for: source.path, projectRoot: projectRoot)
        let actual: String
        if let analyzed = analyzedByRelativePath[source.path] {
            actual = analyzed.contentSHA256
        } else {
            guard let data = try? Data(contentsOf: sourceURL) else {
                throw CompilerEvidenceError.invalidManifest("source '\(source.path)' is unreadable")
            }
            actual = SHA256Digest.hexDigest(data)
        }
        guard actual == source.sha256 else {
            throw CompilerEvidenceError.sourceMismatch(
                path: source.path,
                expected: source.sha256,
                actual: actual
            )
        }
    }

    private static func validateCoverage(
        _ coverageEntries: [CompilerRuleCoverage],
        compilerRuleIds: Set<String>,
        invocationsById: [String: CompilerInvocationEvidence],
        sourceHashesByInvocation: [String: [String: String]]
    ) throws -> CoverageValidationState {
        let coveredRuleIds = coverageEntries.map(\.ruleId)
        guard Set(coveredRuleIds).count == coveredRuleIds.count else {
            throw CompilerEvidenceError.invalidManifest("coverage rule IDs must be unique")
        }
        var coveredPathsByRule: [String: Set<String>] = [:]
        var invocationIdsByRule: [String: Set<String>] = [:]
        for coverage in coverageEntries {
            guard compilerRuleIds.contains(coverage.ruleId) else {
                throw CompilerEvidenceError.invalidManifest("'\(coverage.ruleId)' is not a registered compiler-provenance rule")
            }
            let ids = Set(coverage.invocationIds)
            guard !ids.isEmpty, ids.count == coverage.invocationIds.count else {
                throw CompilerEvidenceError.invalidManifest("coverage for '\(coverage.ruleId)' must contain unique invocation IDs")
            }
            for invocationId in ids where invocationsById[invocationId] == nil {
                throw CompilerEvidenceError.invalidManifest("coverage for '\(coverage.ruleId)' references unknown invocation '\(invocationId)'")
            }
            invocationIdsByRule[coverage.ruleId] = ids
            coveredPathsByRule[coverage.ruleId] = ids.reduce(into: Set<String>()) { paths, invocationId in
                paths.formUnion(sourceHashesByInvocation[invocationId, default: [:]].keys)
            }
        }
        return CoverageValidationState(
            coveredPathsByRule: coveredPathsByRule,
            invocationIdsByRule: invocationIdsByRule
        )
    }

    private static func validateFindings(
        _ findings: [CompilerDiagnosticEvidence],
        compilerRuleIds: Set<String>,
        invocationIdsByRule: [String: Set<String>],
        sourceHashesByInvocation: [String: [String: String]],
        analyzedByRelativePath: [String: SourceFile]
    ) throws -> [String: [String: [CompilerDiagnosticEvidence]]] {
        var findingsByRuleAndPath: [String: [String: [CompilerDiagnosticEvidence]]] = [:]
        for finding in findings {
            guard compilerRuleIds.contains(finding.ruleId),
                  let coveredInvocationIds = invocationIdsByRule[finding.ruleId],
                  coveredInvocationIds.contains(finding.invocationId) else {
                throw CompilerEvidenceError.invalidManifest("finding for '\(finding.ruleId)' is not backed by declared coverage")
            }
            try Self.validateRelativePath(finding.file)
            guard sourceHashesByInvocation[finding.invocationId]?[finding.file] != nil else {
                throw CompilerEvidenceError.invalidManifest("finding source '\(finding.file)' is not part of invocation '\(finding.invocationId)'")
            }
            try Self.validate(finding: finding)
            if let analyzed = analyzedByRelativePath[finding.file] {
                let lines = analyzed.source().split(separator: "\n", omittingEmptySubsequences: false)
                guard finding.line <= lines.count,
                      finding.column <= lines[finding.line - 1].utf8.count + 1 else {
                    throw CompilerEvidenceError.invalidManifest("finding location for '\(finding.file)' is outside the source file")
                }
            }
            findingsByRuleAndPath[finding.ruleId, default: [:]][finding.file, default: []].append(finding)
        }
        return findingsByRuleAndPath
    }

    private struct InvocationValidationState {
        let invocationsById: [String: CompilerInvocationEvidence]
        let sourceHashesByInvocation: [String: [String: String]]
    }

    private struct CoverageValidationState {
        let coveredPathsByRule: [String: Set<String>]
        let invocationIdsByRule: [String: Set<String>]
    }

    private static func validate(finding: CompilerDiagnosticEvidence) throws {
        guard !finding.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              finding.line > 0,
              finding.column > 0 else {
            throw CompilerEvidenceError.invalidManifest("finding messages and 1-based locations are required")
        }
        switch finding.factKind {
        case .diagnostic:
            guard let id = finding.diagnosticId,
                  !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  finding.declarationUSR == nil else {
                throw CompilerEvidenceError.invalidManifest("compiler-diagnostic findings require diagnosticId and must not contain declarationUSR")
            }
        case .resolvedCall:
            guard let usr = finding.declarationUSR,
                  !usr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  finding.diagnosticId == nil else {
                throw CompilerEvidenceError.invalidManifest("resolved-call findings require declarationUSR and must not contain diagnosticId")
            }
            guard ["main-actor-blocking", "critical-section-await"].contains(finding.ruleId) else {
                throw CompilerEvidenceError.invalidManifest("resolved-call evidence is not valid for rule '\(finding.ruleId)'")
            }
            if finding.ruleId == "main-actor-blocking" {
                guard finding.supportingContext["isMainActorIsolated"] == "true",
                      finding.supportingContext["knownBlockingAPI"] == "true" else {
                    throw CompilerEvidenceError.invalidManifest(
                        "main-actor-blocking resolved-call evidence requires isMainActorIsolated=true and knownBlockingAPI=true"
                    )
                }
            }
            if finding.ruleId == "critical-section-await" {
                guard let lockUSR = finding.supportingContext["lockDeclarationUSR"],
                      !lockUSR.isEmpty,
                      let lockScope = finding.supportingContext["lockScope"],
                      !lockScope.isEmpty else {
                    throw CompilerEvidenceError.invalidManifest(
                        "critical-section-await resolved-call evidence requires lockDeclarationUSR and lockScope"
                    )
                }
            }
        }
    }

    private func relativePath(for file: URL) -> String {
        Self.relativePath(for: file, projectRoot: projectRoot)
    }

    private static func relativePath(for file: URL, projectRoot: URL) -> String {
        let root = projectRoot.standardizedFileURL.path
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(root + "/") else { return path }
        return String(path.dropFirst(root.count + 1))
    }

    private static func validateRelativePath(_ path: String) throws {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw CompilerEvidenceError.invalidManifest("source paths must be normalized paths relative to the project root: '\(path)'")
        }
    }

    private static func containedURL(for path: String, projectRoot: URL) throws -> URL {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = projectRoot.appendingPathComponent(path)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard candidate.path.hasPrefix(root.path + "/") else {
            throw CompilerEvidenceError.invalidManifest(
                "source path escapes the project root through a symbolic link: '\(path)'"
            )
        }
        return candidate
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
