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

public struct CompilerEvidenceGenerationInvocation: Codable, Sendable {
    public let id: String
    public let moduleName: String
    public let compilerVersion: String
    public let arguments: String
    public let diagnostics: String
    public let exitStatus: Int32
    public let diagnosticsComplete: Bool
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
        self.sources = sources
        self.coveredRuleIds = coveredRuleIds
    }
}

public struct CompilerEvidenceGenerationSpec: Codable, Sendable {
    public static let currentSchemaVersion = 2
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

public enum CompilerEvidenceProducer {
    public static func loadSpec(from url: URL) throws -> CompilerEvidenceGenerationSpec {
        guard let data = try? Data(contentsOf: url) else {
            throw EvidenceProductionError.unreadable(url.path)
        }
        try validateSpecShape(data)
        do {
            return try JSONDecoder().decode(CompilerEvidenceGenerationSpec.self, from: data)
        } catch let error as EvidenceProductionError {
            throw error
        } catch {
            throw EvidenceProductionError.invalidSpec(error.localizedDescription)
        }
    }

    public static func generate(
        spec: CompilerEvidenceGenerationSpec,
        projectRoot: URL,
        compilerRuleIds: Set<String>
    ) throws -> CompilerEvidenceManifest {
        guard spec.schema == CompilerEvidenceGenerationSpec.currentSchemaVersion else {
            throw EvidenceProductionError.unsupportedSchema(spec.schema)
        }
        guard spec.format == CompilerEvidenceGenerationSpec.formatIdentifier else {
            throw EvidenceProductionError.invalidFormat(spec.format)
        }
        guard !spec.producer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EvidenceProductionError.invalidSpec("producer must not be empty")
        }
        guard !spec.invocations.isEmpty else {
            throw EvidenceProductionError.invalidSpec("at least one compiler invocation is required")
        }
        let ids = spec.invocations.map(\.id)
        guard Set(ids).count == ids.count else {
            throw EvidenceProductionError.invalidSpec("compiler invocation IDs must be unique")
        }

        let mappings = try validatedMappings(spec.diagnosticMappings, compilerRuleIds: compilerRuleIds)
        let root = projectRoot.standardizedFileURL
        var invocations: [CompilerInvocationEvidence] = []
        var findings: [CompilerDiagnosticEvidence] = []
        var coverageByRule: [String: [String]] = [:]

        for invocation in spec.invocations.sorted(by: { $0.id < $1.id }) {
            let result = try generate(
                invocation: invocation,
                mappings: mappings,
                compilerRuleIds: compilerRuleIds,
                projectRoot: root
            )
            invocations.append(result.invocation)
            findings.append(contentsOf: result.findings)
            for ruleId in invocation.coveredRuleIds {
                coverageByRule[ruleId, default: []].append(invocation.id)
            }
        }

        let coverage = coverageByRule.keys.sorted().map { ruleId in
            CompilerRuleCoverage(
                ruleId: ruleId,
                invocationIds: Array(Set(coverageByRule[ruleId, default: []])).sorted()
            )
        }
        findings = deduplicatedDiagnostics(findings)
        return CompilerEvidenceManifest(
            producer: spec.producer,
            invocations: invocations,
            coverage: coverage,
            findings: findings
        )
    }

    private static func validatedMappings(
        _ mappings: [CompilerDiagnosticRuleMapping],
        compilerRuleIds: Set<String>
    ) throws -> [String: String] {
        guard !mappings.isEmpty else {
            throw EvidenceProductionError.invalidSpec("diagnosticMappings must not be empty")
        }
        let diagnosticIds = mappings.map(\.diagnosticId)
        guard Set(diagnosticIds).count == diagnosticIds.count else {
            throw EvidenceProductionError.invalidSpec("diagnostic IDs must map to exactly one rule")
        }
        var result: [String: String] = [:]
        for mapping in mappings {
            guard isStableIdentifier(mapping.diagnosticId) else {
                throw EvidenceProductionError.invalidSpec(
                    "invalid stable compiler diagnostic ID '\(mapping.diagnosticId)'"
                )
            }
            guard compilerRuleIds.contains(mapping.ruleId) else {
                throw EvidenceProductionError.invalidSpec(
                    "'\(mapping.ruleId)' is not a registered compiler-provenance rule"
                )
            }
            result[mapping.diagnosticId] = mapping.ruleId
        }
        return result
    }

    private static func generate(
        invocation: CompilerEvidenceGenerationInvocation,
        mappings: [String: String],
        compilerRuleIds: Set<String>,
        projectRoot: URL
    ) throws -> (invocation: CompilerInvocationEvidence, findings: [CompilerDiagnosticEvidence]) {
        guard !invocation.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !invocation.moduleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !invocation.compilerVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation ID, module name, and version must not be empty"
            )
        }
        guard (0...255).contains(invocation.exitStatus) else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' has an invalid exitStatus"
            )
        }
        guard invocation.diagnosticsComplete else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' must attest a complete diagnostic stream"
            )
        }
        let coveredRules = Set(invocation.coveredRuleIds)
        guard !coveredRules.isEmpty, coveredRules.count == invocation.coveredRuleIds.count else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' must declare unique coveredRuleIds"
            )
        }
        if let unknown = coveredRules.sorted().first(where: { !compilerRuleIds.contains($0) }) {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' references unknown compiler rule '\(unknown)'"
            )
        }
        if let unmapped = coveredRules.sorted().first(where: { !mappings.values.contains($0) }) {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' claims coverage for '\(unmapped)' without a diagnostic ID mapping"
            )
        }
        guard !invocation.sources.isEmpty,
              Set(invocation.sources).count == invocation.sources.count else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' must declare unique source paths"
            )
        }

        let argumentsData = try EvidenceInputPath.read(invocation.arguments, projectRoot: projectRoot)
        let arguments = try parseArguments(argumentsData, path: invocation.arguments)
        try validateDeterministicArguments(arguments, invocationId: invocation.id)
        let diagnosticsData = try EvidenceInputPath.read(invocation.diagnostics, projectRoot: projectRoot)
        guard let diagnostics = String(data: diagnosticsData, encoding: .utf8) else {
            throw EvidenceProductionError.invalidArtifact(
                path: invocation.diagnostics,
                detail: "diagnostic stream must be UTF-8"
            )
        }

        var sourceData: [String: Data] = [:]
        let sources = try invocation.sources.sorted().map { path -> CompilerEvidenceSource in
            let data = try EvidenceInputPath.read(path, projectRoot: projectRoot)
            sourceData[path] = data
            return CompilerEvidenceSource(path: path, sha256: SHA256Digest.hexDigest(data))
        }
        let findings = try parseDiagnostics(
            diagnostics,
            path: invocation.diagnostics,
            invocationId: invocation.id,
            mappings: mappings,
            coveredRules: coveredRules,
            sources: sourceData,
            projectRoot: projectRoot
        )
        return (
            CompilerInvocationEvidence(
                id: invocation.id,
                moduleName: invocation.moduleName,
                compilerVersion: invocation.compilerVersion,
                argumentsSHA256: SHA256Digest.hexDigest(argumentsData),
                diagnosticsSHA256: SHA256Digest.hexDigest(diagnosticsData),
                exitStatus: invocation.exitStatus,
                diagnosticsComplete: true,
                sources: sources
            ),
            findings
        )
    }

    private static func parseArguments(_ data: Data, path: String) throws -> [String] {
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: error.localizedDescription)
        }
        guard let values = raw as? [Any],
              values.allSatisfy({ ($0 as? String)?.isEmpty == false }) else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "compiler arguments must be a JSON array of non-empty strings"
            )
        }
        return values.compactMap { $0 as? String }
    }

    private static func validateDeterministicArguments(
        _ arguments: [String],
        invocationId: String
    ) throws {
        guard arguments.contains("-debug-diagnostic-names") else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocationId)' requires -debug-diagnostic-names"
            )
        }
        guard optionValue("-diagnostic-style", in: arguments) == "llvm" else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocationId)' requires -diagnostic-style llvm"
            )
        }
        guard optionValue("-locale", in: arguments) == "en" else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocationId)' requires -locale en"
            )
        }
    }

    private static func optionValue(_ option: String, in arguments: [String]) -> String? {
        var result: String?
        for (index, argument) in arguments.enumerated() {
            if argument.hasPrefix(option + "=") {
                result = String(argument.dropFirst(option.count + 1))
            } else if argument == option, arguments.indices.contains(index + 1) {
                result = arguments[index + 1]
            }
        }
        return result
    }

    private static func parseDiagnostics(
        _ diagnostics: String,
        path: String,
        invocationId: String,
        mappings: [String: String],
        coveredRules: Set<String>,
        sources: [String: Data],
        projectRoot: URL
    ) throws -> [CompilerDiagnosticEvidence] {
        let primaryPattern = #"^(.+):([0-9]+):([0-9]+): (error|warning): (.+) \[([A-Za-z0-9_.-]+)\](?: \[#[^\]]+\])?$"#
        let primaryPrefixPattern = #"^.+:[0-9]+:[0-9]+: (?:error|warning): "#
        let expression = try NSRegularExpression(pattern: primaryPattern)
        let prefixExpression = try NSRegularExpression(pattern: primaryPrefixPattern)
        var findings: [CompilerDiagnosticEvidence] = []
        for line in diagnostics.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = expression.firstMatch(in: line, range: range) else {
                if prefixExpression.firstMatch(in: line, range: range) != nil {
                    throw EvidenceProductionError.invalidArtifact(
                        path: path,
                        detail: "a primary compiler diagnostic lacks a stable diagnostic ID: \(line)"
                    )
                }
                continue
            }
            func capture(_ index: Int) -> String {
                guard let range = Swift.Range<String.Index>(match.range(at: index), in: line) else {
                    return ""
                }
                return String(line[range])
            }
            let diagnosticId = capture(6)
            guard let ruleId = mappings[diagnosticId], coveredRules.contains(ruleId) else {
                continue
            }
            let rawFile = capture(1)
            let file = try normalizedDiagnosticPath(rawFile, projectRoot: projectRoot)
            guard let data = sources[file] else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "mapped diagnostic source '\(file)' is not declared by invocation '\(invocationId)'"
                )
            }
            guard let lineNumber = Int(capture(2)), let column = Int(capture(3)),
                  lineNumber > 0, column > 0 else {
                throw EvidenceProductionError.invalidArtifact(path: path, detail: "diagnostic location is invalid")
            }
            let sourceLines = String(decoding: data, as: UTF8.self)
                .split(separator: "\n", omittingEmptySubsequences: false)
            guard lineNumber <= sourceLines.count,
                  column <= sourceLines[lineNumber - 1].utf8.count + 1 else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "diagnostic location is outside '\(file)'"
                )
            }
            let matched = sourceLines[lineNumber - 1].trimmingCharacters(in: .whitespaces)
            findings.append(CompilerDiagnosticEvidence(
                ruleId: ruleId,
                invocationId: invocationId,
                factKind: .diagnostic,
                diagnosticId: diagnosticId,
                message: capture(5),
                file: file,
                line: lineNumber,
                column: column,
                matchedConstruct: matched.isEmpty ? nil : matched,
                supportingContext: ["compilerDiagnosticSeverity": capture(4)]
            ))
        }
        return findings
    }

    private static func normalizedDiagnosticPath(_ path: String, projectRoot: URL) throws -> String {
        if path.hasPrefix("/") {
            let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL.path
            let normalized = URL(fileURLWithPath: path)
                .resolvingSymlinksInPath()
                .standardizedFileURL.path
            guard normalized.hasPrefix(root + "/") else {
                throw EvidenceProductionError.invalidSpec(
                    "compiler diagnostic path is outside the project root: '\(path)'"
                )
            }
            return String(normalized.dropFirst(root.count + 1))
        }
        try EvidenceInputPath.validateRelative(path)
        return path
    }

    private static func isStableIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "." || $0 == "-")
        }
    }

    private static func diagnosticOrder(
        _ lhs: CompilerDiagnosticEvidence,
        _ rhs: CompilerDiagnosticEvidence
    ) -> Bool {
        if lhs.file != rhs.file { return lhs.file < rhs.file }
        if lhs.line != rhs.line { return lhs.line < rhs.line }
        if lhs.column != rhs.column { return lhs.column < rhs.column }
        if lhs.ruleId != rhs.ruleId { return lhs.ruleId < rhs.ruleId }
        if lhs.diagnosticId != rhs.diagnosticId {
            return (lhs.diagnosticId ?? "") < (rhs.diagnosticId ?? "")
        }
        if lhs.message != rhs.message { return lhs.message < rhs.message }
        return canonicalKey(lhs) < canonicalKey(rhs)
    }

    private static func deduplicatedDiagnostics(
        _ findings: [CompilerDiagnosticEvidence]
    ) -> [CompilerDiagnosticEvidence] {
        var seen: Set<String> = []
        return findings.sorted(by: diagnosticOrder).filter { finding in
            seen.insert(canonicalKey(finding)).inserted
        }
    }

    private static func canonicalKey<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }

    private static func validateSpecShape(_ data: Data) throws {
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw EvidenceProductionError.invalidSpec(error.localizedDescription)
        }
        guard let object = raw as? [String: Any] else {
            throw EvidenceProductionError.invalidSpec("top-level value must be an object")
        }
        guard let schema = object["schema"] as? Int else {
            throw EvidenceProductionError.invalidSpec("integer schema is required")
        }
        guard schema == CompilerEvidenceGenerationSpec.currentSchemaVersion else {
            throw EvidenceProductionError.unsupportedSchema(schema)
        }
        try rejectUnknownKeys(
            object,
            allowed: ["schema", "format", "producer", "diagnosticMappings", "invocations"],
            path: "spec"
        )
        if let mappings = object["diagnosticMappings"] as? [[String: Any]] {
            for (index, mapping) in mappings.enumerated() {
                try rejectUnknownKeys(
                    mapping,
                    allowed: ["diagnosticId", "ruleId"],
                    path: "diagnosticMappings[\(index)]"
                )
            }
        }
        if let invocations = object["invocations"] as? [[String: Any]] {
            for (index, invocation) in invocations.enumerated() {
                try rejectUnknownKeys(
                    invocation,
                    allowed: [
                        "id", "moduleName", "compilerVersion", "arguments", "diagnostics",
                        "exitStatus", "diagnosticsComplete", "sources", "coveredRuleIds",
                    ],
                    path: "invocations[\(index)]"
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
            throw EvidenceProductionError.invalidSpec("unknown key '\(path).\(key)'")
        }
    }
}
