import Foundation

public enum CompilerEvidenceProducer {
    private static let resolvedCallRuleIds: Set<String> = [
        "main-actor-blocking", "critical-section-await",
    ]

    public static func loadSpec(from url: URL) throws -> CompilerEvidenceGenerationSpec {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceGenerationSpec
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw EvidenceProductionError.invalidSpec("spec exceeds 16 MiB")
        } catch {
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
        guard CompilerEvidenceGenerationSpec.supportedSchemaVersions.contains(spec.schema) else {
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
                schema: spec.schema,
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
            schema: spec.schema,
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
        schema: Int,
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
        guard invocation.exitStatus == 0 else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' did not complete successfully"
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
        let diagnosticCoveredRules = schema == 3
            ? coveredRules.subtracting(resolvedCallRuleIds)
            : coveredRules
        if let unmapped = diagnosticCoveredRules.sorted().first(where: { !mappings.values.contains($0) }) {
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
        var findings = try parseDiagnostics(
            diagnostics,
            path: invocation.diagnostics,
            invocationId: invocation.id,
            mappings: mappings,
            coveredRules: coveredRules,
            sources: sourceData,
            projectRoot: projectRoot
        )
        let resolvedExport = try resolvedCallExport(
            invocation: invocation,
            schema: schema,
            coveredRules: coveredRules,
            sources: sourceData,
            projectRoot: projectRoot
        )
        findings.append(contentsOf: resolvedExport.findings)
        return (
            CompilerInvocationEvidence(
                id: invocation.id,
                moduleName: invocation.moduleName,
                compilerVersion: invocation.compilerVersion,
                argumentsSHA256: SHA256Digest.hexDigest(argumentsData),
                diagnosticsSHA256: SHA256Digest.hexDigest(diagnosticsData),
                exitStatus: invocation.exitStatus,
                diagnosticsComplete: true,
                resolvedCallsSHA256: resolvedExport.sha256,
                resolvedCallsComplete: resolvedExport.complete,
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

    private static func resolvedCallExport(
        invocation: CompilerEvidenceGenerationInvocation,
        schema: Int,
        coveredRules: Set<String>,
        sources: [String: Data],
        projectRoot: URL
    ) throws -> (sha256: String?, complete: Bool?, findings: [CompilerDiagnosticEvidence]) {
        if schema == 2 {
            guard invocation.resolvedCalls == nil, invocation.resolvedCallsComplete == nil else {
                throw EvidenceProductionError.invalidSpec(
                    "schema-2 invocation '\(invocation.id)' must not contain resolved-call export fields"
                )
            }
            return (nil, nil, [])
        }

        let resolvedCoverage = coveredRules.intersection(resolvedCallRuleIds)
        let hasPath = invocation.resolvedCalls != nil
        let hasCompleteness = invocation.resolvedCallsComplete != nil
        guard hasPath == hasCompleteness else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' must provide both resolvedCalls and resolvedCallsComplete"
            )
        }
        if !resolvedCoverage.isEmpty {
            guard let path = invocation.resolvedCalls, invocation.resolvedCallsComplete == true else {
                throw EvidenceProductionError.invalidSpec(
                    "compiler invocation '\(invocation.id)' requires a complete resolved-call export for \(resolvedCoverage.sorted().joined(separator: ", "))"
                )
            }
            let data = try EvidenceInputPath.read(path, projectRoot: projectRoot)
            let artifact = try decodeResolvedCallArtifact(data, path: path)
            if artifact.schema == 3 {
                let exportedCoverage = Set(artifact.coveredRuleIds ?? [])
                guard resolvedCoverage.isSubset(of: exportedCoverage) else {
                    throw EvidenceProductionError.invalidArtifact(
                        path: path,
                        detail: "resolved-call coverage does not include \(resolvedCoverage.sorted().joined(separator: ", "))"
                    )
                }
            }
            try validateResolvedCallArtifactBinding(
                artifact,
                invocationId: invocation.id,
                sources: sources,
                path: path
            )
            let findings = try artifact.calls.map { call in
                guard resolvedCoverage.contains(call.ruleId) else {
                    throw EvidenceProductionError.invalidArtifact(
                        path: path,
                        detail: "resolved call for '\(call.ruleId)' is not covered by invocation '\(invocation.id)'"
                    )
                }
                guard let source = sources[call.file] else {
                    throw EvidenceProductionError.invalidArtifact(
                        path: path,
                        detail: "resolved-call source '\(call.file)' is not declared by invocation '\(invocation.id)'"
                    )
                }
                try validateResolvedCall(
                    call,
                    artifactSchema: artifact.schema,
                    source: source,
                    path: path
                )
                return CompilerDiagnosticEvidence(
                    ruleId: call.ruleId,
                    invocationId: invocation.id,
                    factKind: .resolvedCall,
                    declarationUSR: call.declarationUSR,
                    message: call.message,
                    file: call.file,
                    line: call.line,
                    column: call.column,
                    matchedConstruct: call.matchedConstruct,
                    supportingContext: call.supportingContext
                )
            }
            return (SHA256Digest.hexDigest(data), true, findings)
        }

        guard invocation.resolvedCalls == nil, invocation.resolvedCallsComplete == nil else {
            throw EvidenceProductionError.invalidSpec(
                "compiler invocation '\(invocation.id)' supplies a resolved-call export without resolved-call rule coverage"
            )
        }
        return (nil, nil, [])
    }

    static func decodeResolvedCallArtifact(
        _ data: Data,
        path: String
    ) throws -> CompilerResolvedCallArtifact {
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: error.localizedDescription)
        }
        guard let object = raw as? [String: Any] else {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: "top-level value must be an object")
        }
        guard let schema = object["schema"] as? Int,
              CompilerResolvedCallArtifact.supportedSchemaVersions.contains(schema) else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "resolved-call export schema must be 1, 2, or 3"
            )
        }
        let topLevelKeys: Set<String>
        switch schema {
        case 1:
            topLevelKeys = ["schema", "format", "calls"]
        case 2:
            topLevelKeys = ["schema", "format", "provenance", "sources", "calls"]
        default:
            topLevelKeys = [
                "schema", "format", "provenance", "sources", "coveredRuleIds", "calls",
            ]
        }
        try validateResolvedCallArtifactShape(
            object,
            topLevelKeys: topLevelKeys,
            path: path
        )
        let artifact: CompilerResolvedCallArtifact
        do {
            artifact = try JSONDecoder().decode(CompilerResolvedCallArtifact.self, from: data)
        } catch {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: error.localizedDescription)
        }
        guard artifact.format == CompilerResolvedCallArtifact.formatIdentifier else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "invalid format '\(artifact.format)'"
            )
        }
        if artifact.schema == 1 {
            guard artifact.provenance == nil,
                  artifact.sources == nil,
                  artifact.coveredRuleIds == nil else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "schema-1 resolved-call exports must not contain provenance, sources, or coverage"
                )
            }
        } else {
            try validateResolvedCallProvenance(artifact, path: path)
            if artifact.schema == 2 {
                guard artifact.coveredRuleIds == nil else {
                    throw EvidenceProductionError.invalidArtifact(
                        path: path,
                        detail: "schema-2 resolved-call exports must not contain coveredRuleIds"
                    )
                }
            } else {
                try validateResolvedCallCoverage(artifact, path: path)
            }
        }
        return artifact
    }

    private static func validateResolvedCallArtifactShape(
        _ object: [String: Any],
        topLevelKeys: Set<String>,
        path: String
    ) throws {
        try rejectArtifactUnknownKeys(object, allowed: topLevelKeys, path: path)
        if let provenance = object["provenance"] as? [String: Any] {
            try rejectArtifactUnknownKeys(
                provenance,
                allowed: ["engine", "swiftVersion", "buildMetadataSHA256"],
                path: "\(path).provenance"
            )
        }
        if let sources = object["sources"] as? [[String: Any]] {
            for (index, source) in sources.enumerated() {
                try rejectArtifactUnknownKeys(
                    source,
                    allowed: ["path", "sha256"],
                    path: "\(path).sources[\(index)]"
                )
            }
        }
        if let calls = object["calls"] as? [[String: Any]] {
            for (index, call) in calls.enumerated() {
                try rejectArtifactUnknownKeys(
                    call,
                    allowed: [
                        "ruleId", "declarationUSR", "message", "file", "line", "column",
                        "matchedConstruct", "supportingContext",
                    ],
                    path: "\(path).calls[\(index)]"
                )
            }
        }
    }

    private static func validateResolvedCallProvenance(
        _ artifact: CompilerResolvedCallArtifact,
        path: String
    ) throws {
        guard let provenance = artifact.provenance,
              let sources = artifact.sources,
              !sources.isEmpty else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "schema-2 and schema-3 resolved-call exports require provenance and non-empty sources"
            )
        }
        guard provenance.engine == CompilerResolvedCallExportProvenance.sourceKitEngine,
              !provenance.swiftVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              isSHA256(provenance.buildMetadataSHA256) else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "resolved-call provenance is invalid"
            )
        }
    }

    private static func validateResolvedCallCoverage(
        _ artifact: CompilerResolvedCallArtifact,
        path: String
    ) throws {
        let coverage = artifact.coveredRuleIds ?? []
        let allowed = resolvedCallRuleIds
        guard !coverage.isEmpty,
              coverage == coverage.sorted(),
              Set(coverage).count == coverage.count,
              Set(coverage).isSubset(of: allowed) else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "schema-3 coveredRuleIds must be a non-empty, sorted subset of supported resolved-call rules"
            )
        }
        if let uncoveredCall = artifact.calls.first(where: { !Set(coverage).contains($0.ruleId) }) {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "resolved call for '\(uncoveredCall.ruleId)' is outside declared artifact coverage"
            )
        }
    }

    private static func validateResolvedCallArtifactBinding(
        _ artifact: CompilerResolvedCallArtifact,
        invocationId: String,
        sources: [String: Data],
        path: String
    ) throws {
        guard artifact.schema >= 2 else { return }
        let exportedSources = artifact.sources ?? []
        let exportedPaths = exportedSources.map(\.path)
        guard exportedPaths == exportedPaths.sorted(),
              Set(exportedPaths).count == exportedPaths.count else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "resolved-call sources must be unique and sorted"
            )
        }
        let expected = sources.keys.sorted().map {
            CompilerEvidenceSource(path: $0, sha256: SHA256Digest.hexDigest(sources[$0] ?? Data()))
        }
        guard exportedSources.count == expected.count,
              zip(exportedSources, expected).allSatisfy({ exported, expected in
                  exported.path == expected.path && exported.sha256 == expected.sha256
              }) else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "resolved-call sources do not match invocation '\(invocationId)'"
            )
        }
    }

    private static func validateResolvedCall(
        _ call: CompilerResolvedCall,
        artifactSchema: Int,
        source: Data,
        path: String
    ) throws {
        do {
            try EvidenceInputPath.validateRelative(call.file)
        } catch {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: error.localizedDescription)
        }
        guard !call.declarationUSR.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !call.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              call.line > 0,
              call.column > 0 else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "resolved calls require a declaration USR, message, and 1-based location"
            )
        }
        let lines = String(decoding: source, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false)
        guard call.line <= lines.count,
              call.column <= lines[call.line - 1].utf8.count + 1 else {
            throw EvidenceProductionError.invalidArtifact(
                path: path,
                detail: "resolved-call location is outside '\(call.file)'"
            )
        }
        if call.ruleId == "main-actor-blocking" {
            guard call.supportingContext["isMainActorIsolated"] == "true",
                  call.supportingContext["knownBlockingAPI"] == "true" else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "main-actor-blocking requires isMainActorIsolated=true and knownBlockingAPI=true"
                )
            }
        } else if call.ruleId == "critical-section-await" {
            guard call.supportingContext["lockDeclarationUSR"]?.isEmpty == false,
                  call.supportingContext["lockScope"]?.isEmpty == false else {
                throw EvidenceProductionError.invalidArtifact(
                    path: path,
                    detail: "critical-section-await requires lockDeclarationUSR and lockScope"
                )
            }
            if artifactSchema == 3 {
                guard call.supportingContext["knownCriticalSectionAPI"] == "true",
                      call.supportingContext["lockInstanceUSR"]?.isEmpty == false else {
                    throw EvidenceProductionError.invalidArtifact(
                        path: path,
                        detail: "schema-3 critical-section-await requires knownCriticalSectionAPI=true and lockInstanceUSR"
                    )
                }
            }
        }
    }

    private static func rejectArtifactUnknownKeys(
        _ object: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw EvidenceProductionError.invalidArtifact(path: path, detail: "unknown key '\(key)'")
        }
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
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

    static func parseDiagnostics(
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

    static func deduplicatedDiagnostics(
        _ findings: [CompilerDiagnosticEvidence]
    ) -> [CompilerDiagnosticEvidence] {
        var seen: Set<String> = []
        return findings.sorted(by: CompilerDiagnosticEvidence.canonicalOrder).filter { finding in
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
        guard CompilerEvidenceGenerationSpec.supportedSchemaVersions.contains(schema) else {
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
                let schema2Keys: Set<String> = [
                    "id", "moduleName", "compilerVersion", "arguments", "diagnostics",
                    "exitStatus", "diagnosticsComplete", "sources", "coveredRuleIds",
                ]
                try rejectUnknownKeys(
                    invocation,
                    allowed: schema == 2 ? schema2Keys : schema2Keys.union([
                        "resolvedCalls", "resolvedCallsComplete",
                    ]),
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
