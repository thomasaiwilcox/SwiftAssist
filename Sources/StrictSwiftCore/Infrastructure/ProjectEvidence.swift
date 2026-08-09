import Foundation
import Yams

public enum ProjectEvidenceError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case invalidJSON(String)
    case unsupportedSchema(Int)
    case invalidFormat(String)
    case invalidManifest(String)
    case factsMismatch(targetId: String, expected: String, actual: String)
    case inputMismatch(path: String, expected: String, actual: String)
    case sourceMismatch(path: String, expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            return "Project evidence could not be read at '\(path)'."
        case .invalidJSON(let detail):
            return "Invalid project evidence JSON: \(detail)"
        case .unsupportedSchema(let schema):
            return "Unsupported project evidence schema \(schema); StrictSwift v2 requires schema 2."
        case .invalidFormat(let format):
            return "Invalid project evidence format '\(format)'; expected '\(ProjectEvidenceManifest.formatIdentifier)'."
        case .invalidManifest(let detail):
            return "Invalid project evidence manifest: \(detail)"
        case .factsMismatch(let targetId, let expected, let actual):
            return "Project evidence facts hash mismatch for target '\(targetId)': expected \(expected), found \(actual)."
        case .inputMismatch(let path, let expected, let actual):
            return "Project evidence input hash mismatch for '\(path)': expected \(expected), found \(actual). Regenerate evidence from the exact project inputs being analyzed."
        case .sourceMismatch(let path, let expected, let actual):
            return "Project evidence source hash mismatch for '\(path)': expected \(expected), found \(actual). Regenerate evidence from the exact sources being analyzed."
        }
    }
}

/// Validated, immutable project evidence for one analysis run.
public struct ProjectEvidenceStore: Sendable {
    private let projectRoot: URL
    private let targetsById: [String: ProjectTargetEvidence]
    private let targetIdsBySourcePath: [String: Set<String>]
    private let coveredTargetIdsByRule: [String: Set<String>]
    private let findingsByRuleAndPath: [String: [String: [ProjectDiagnosticEvidence]]]
    private let anchorPathByTargetId: [String: String]
    public let manifestSHA256: String
    /// Completely validated target/configuration facts exposed read-only for
    /// repository policies such as strict memory safety.
    public let targets: [ProjectTargetEvidence]

    public static func load(
        from url: URL,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        projectEvidenceRuleIds: Set<String>
    ) throws -> ProjectEvidenceStore {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw ProjectEvidenceError.invalidManifest("manifest exceeds 64 MiB")
        } catch {
            throw ProjectEvidenceError.unreadable(url.path)
        }
        try validateJSONShape(data)
        let manifest: ProjectEvidenceManifest
        do {
            manifest = try JSONDecoder().decode(ProjectEvidenceManifest.self, from: data)
        } catch {
            throw ProjectEvidenceError.invalidJSON(error.localizedDescription)
        }
        return try ProjectEvidenceStore(
            manifest: manifest,
            manifestSHA256: SHA256Digest.hexDigest(data),
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            projectEvidenceRuleIds: projectEvidenceRuleIds
        )
    }

    public func covers(ruleId: String, sourceFile: SourceFile) -> Bool {
        let path = relativePath(for: sourceFile.url)
        guard let sourceTargets = targetIdsBySourcePath[path], !sourceTargets.isEmpty,
              let coveredTargets = coveredTargetIdsByRule[ruleId] else {
            return false
        }
        return sourceTargets.isSubset(of: coveredTargets)
    }

    public func fullyCovers(ruleIds: Set<String>, sourceFiles: [SourceFile]) -> Bool {
        !ruleIds.isEmpty && ruleIds.allSatisfy { ruleId in
            !sourceFiles.isEmpty && sourceFiles.allSatisfy {
                covers(ruleId: ruleId, sourceFile: $0)
            }
        }
    }

    public func fullyCovers(ruleSources: [String: [SourceFile]]) -> Bool {
        !ruleSources.isEmpty && ruleSources.allSatisfy { ruleId, sourceFiles in
            !sourceFiles.isEmpty && sourceFiles.allSatisfy {
                covers(ruleId: ruleId, sourceFile: $0)
            }
        }
    }

    public func target(named name: String) -> ProjectTargetEvidence? {
        let matches = targets.filter { $0.name == name }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Returns one validated target name only when project evidence assigns
    /// this exact source hash to exactly one extracted target.
    func recompositionTargetName(for sourceFile: SourceFile) -> String? {
        let path = relativePath(for: sourceFile.url)
        guard let targetIDs = targetIdsBySourcePath[path],
              targetIDs.count == 1,
              let targetID = targetIDs.first,
              let target = targetsById[targetID],
              target.extractionComplete else {
            return nil
        }
        return target.name
    }

    public func violations(
        ruleId: String,
        sourceFile: SourceFile,
        category: RuleCategory,
        severity: DiagnosticSeverity,
        parameters: [String: ConfigurationValue]
    ) -> [Violation] {
        let path = relativePath(for: sourceFile.url)
        let supplied: [Violation] = findingsByRuleAndPath[ruleId]?[path, default: []].map { finding in
            let target = targetsById[finding.targetId]
            var context = finding.supportingContext
            context["projectEvidenceSHA256"] = manifestSHA256
            context["projectFactKind"] = finding.factKind.rawValue
            context["projectCheckIdentifier"] = finding.checkIdentifier
            context["targetId"] = finding.targetId
            if let target {
                context["targetName"] = target.name
                context["productType"] = target.productType
                context["platform"] = target.platform
                context["buildConfiguration"] = target.configuration
                context["targetFactsSHA256"] = target.factsSHA256
            }
            return Violation(
                ruleId: ruleId,
                category: category,
                severity: severity,
                message: finding.message,
                location: Location(file: sourceFile.url, line: finding.line, column: finding.column),
                evidence: .deterministic,
                provenance: .projectGraph,
                gateable: true,
                matchedConstruct: finding.matchedConstruct,
                supportingContext: context
            )
        } ?? []
        let policyTargets = targetIdsBySourcePath[path, default: []]
            .filter { anchorPathByTargetId[$0] == path }
            .sorted()
            .compactMap { targetsById[$0] }
        let policyRequest = ProjectEvidencePolicyRequest(
            ruleId: ruleId,
            sourceFile: sourceFile,
            category: category,
            severity: severity,
            parameters: parameters
        )
        return supplied + ProjectEvidencePolicyEvaluator(manifestSHA256: manifestSHA256)
            .violations(for: policyRequest, targets: policyTargets)
    }

    private init(
        manifest: ProjectEvidenceManifest,
        manifestSHA256: String,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        projectEvidenceRuleIds: Set<String>
    ) throws {
        try Self.validateManifestHeader(manifest)
        let root = projectRoot.standardizedFileURL
        let analyzedByPath = Dictionary(uniqueKeysWithValues: sourceFiles.map {
            (Self.relativePath(for: $0.url, projectRoot: root), $0)
        })
        let targetState = try Self.validateTargets(
            manifest.targets,
            projectRoot: root,
            analyzedByPath: analyzedByPath
        )
        let coverage = try Self.validateCoverage(
            manifest.coverage,
            projectEvidenceRuleIds: projectEvidenceRuleIds,
            targetsById: targetState.targetsById
        )
        let findings = try Self.validateFindings(
            manifest.findings,
            projectEvidenceRuleIds: projectEvidenceRuleIds,
            coveredTargetIdsByRule: coverage,
            targetsById: targetState.targetsById,
            analyzedByPath: analyzedByPath
        )

        self.projectRoot = root
        self.targetsById = targetState.targetsById
        self.targetIdsBySourcePath = targetState.targetIdsBySourcePath
        self.coveredTargetIdsByRule = coverage
        self.findingsByRuleAndPath = findings
        self.anchorPathByTargetId = targetState.anchorPathByTargetId
        self.manifestSHA256 = manifestSHA256
        self.targets = manifest.targets.sorted {
            ($0.name, $0.configuration, $0.id) < ($1.name, $1.configuration, $1.id)
        }
    }

    private static func validateManifestHeader(_ manifest: ProjectEvidenceManifest) throws {
        guard manifest.schema == ProjectEvidenceManifest.currentSchemaVersion else {
            throw ProjectEvidenceError.unsupportedSchema(manifest.schema)
        }
        guard manifest.format == ProjectEvidenceManifest.formatIdentifier else {
            throw ProjectEvidenceError.invalidFormat(manifest.format)
        }
        guard !manifest.producer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProjectEvidenceError.invalidManifest("producer must not be empty")
        }
        let targetIds = manifest.targets.map(\.id)
        guard !targetIds.isEmpty, Set(targetIds).count == targetIds.count else {
            throw ProjectEvidenceError.invalidManifest("target IDs must be non-empty and unique")
        }
    }

    private static func validateTargets(
        _ targets: [ProjectTargetEvidence],
        projectRoot: URL,
        analyzedByPath: [String: SourceFile]
    ) throws -> TargetValidationState {
        let targetsById = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0) })
        var targetIdsBySourcePath: [String: Set<String>] = [:]
        var anchorPathByTargetId: [String: String] = [:]
        for target in targets {
            try validateTargetIdentityAndFacts(target)
            let sourcePaths = target.sources.map(\.path)
            guard !sourcePaths.isEmpty, Set(sourcePaths).count == sourcePaths.count else {
                throw ProjectEvidenceError.invalidManifest("target '\(target.id)' must contain unique source paths")
            }
            let inputPaths = target.inputs.map(\.path)
            guard !inputPaths.isEmpty, Set(inputPaths).count == inputPaths.count else {
                throw ProjectEvidenceError.invalidManifest("target '\(target.id)' must contain unique project input paths")
            }

            for source in target.sources {
                try validateSource(source, projectRoot: projectRoot, analyzedByPath: analyzedByPath)
                targetIdsBySourcePath[source.path, default: []].insert(target.id)
            }
            anchorPathByTargetId[target.id] = target.sources
                .map(\.path)
                .filter { analyzedByPath[$0] != nil }
                .sorted()
                .first

            for input in target.inputs {
                try validateInput(input, projectRoot: projectRoot)
            }
        }
        return TargetValidationState(
            targetsById: targetsById,
            targetIdsBySourcePath: targetIdsBySourcePath,
            anchorPathByTargetId: anchorPathByTargetId
        )
    }

    private static func validateTargetIdentityAndFacts(_ target: ProjectTargetEvidence) throws {
        guard !target.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !target.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !target.productType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !target.platform.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !target.configuration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProjectEvidenceError.invalidManifest("target identity, product type, platform, and configuration must not be empty")
        }
        guard target.extractionComplete else {
            throw ProjectEvidenceError.invalidManifest("target '\(target.id)' does not attest complete project extraction")
        }
        guard isSHA256(target.factsSHA256) else {
            throw ProjectEvidenceError.invalidManifest("target '\(target.id)' has an invalid factsSHA256")
        }
        let actual = try target.facts.canonicalSHA256()
        guard actual == target.factsSHA256 else {
            throw ProjectEvidenceError.factsMismatch(
                targetId: target.id,
                expected: target.factsSHA256,
                actual: actual
            )
        }
        try validate(facts: target.facts, targetId: target.id)
    }

    private static func validateSource(
        _ source: ProjectEvidenceSource,
        projectRoot: URL,
        analyzedByPath: [String: SourceFile]
    ) throws {
        try validateRelativePath(source.path)
        guard isSHA256(source.sha256) else {
            throw ProjectEvidenceError.invalidManifest("source '\(source.path)' has an invalid SHA-256")
        }
        let sourceURL = try containedURL(for: source.path, projectRoot: projectRoot, kind: "source")
        let actual: String
        if let analyzed = analyzedByPath[source.path] {
            actual = analyzed.contentSHA256
        } else {
            guard let digest = try? SHA256Digest.hexDigest(contentsOf: sourceURL) else {
                throw ProjectEvidenceError.invalidManifest("source '\(source.path)' is unreadable")
            }
            actual = digest
        }
        guard actual == source.sha256 else {
            throw ProjectEvidenceError.sourceMismatch(
                path: source.path,
                expected: source.sha256,
                actual: actual
            )
        }
    }

    private static func validateInput(_ input: ProjectEvidenceInput, projectRoot: URL) throws {
        try validateRelativePath(input.path)
        guard isSHA256(input.sha256) else {
            throw ProjectEvidenceError.invalidManifest("input '\(input.path)' has an invalid SHA-256")
        }
        let url = try containedURL(for: input.path, projectRoot: projectRoot, kind: "project input")
        guard let actual = try? SHA256Digest.hexDigest(contentsOf: url) else {
            throw ProjectEvidenceError.invalidManifest("project input '\(input.path)' is unreadable")
        }
        guard actual == input.sha256 else {
            throw ProjectEvidenceError.inputMismatch(
                path: input.path,
                expected: input.sha256,
                actual: actual
            )
        }
    }

    private static func validateCoverage(
        _ coverageEntries: [ProjectRuleCoverage],
        projectEvidenceRuleIds: Set<String>,
        targetsById: [String: ProjectTargetEvidence]
    ) throws -> [String: Set<String>] {
        let coveredRuleIds = coverageEntries.map(\.ruleId)
        guard Set(coveredRuleIds).count == coveredRuleIds.count else {
            throw ProjectEvidenceError.invalidManifest("coverage rule IDs must be unique")
        }
        var coveredTargetIdsByRule: [String: Set<String>] = [:]
        for coverage in coverageEntries {
            guard projectEvidenceRuleIds.contains(coverage.ruleId) else {
                throw ProjectEvidenceError.invalidManifest("'\(coverage.ruleId)' is not a registered project-evidence rule")
            }
            let ids = Set(coverage.targetIds)
            guard !ids.isEmpty, ids.count == coverage.targetIds.count else {
                throw ProjectEvidenceError.invalidManifest("coverage for '\(coverage.ruleId)' must contain unique target IDs")
            }
            for targetId in ids where targetsById[targetId] == nil {
                throw ProjectEvidenceError.invalidManifest("coverage for '\(coverage.ruleId)' references unknown target '\(targetId)'")
            }
            coveredTargetIdsByRule[coverage.ruleId] = ids
        }
        return coveredTargetIdsByRule
    }

    private static func validateFindings(
        _ findings: [ProjectDiagnosticEvidence],
        projectEvidenceRuleIds: Set<String>,
        coveredTargetIdsByRule: [String: Set<String>],
        targetsById: [String: ProjectTargetEvidence],
        analyzedByPath: [String: SourceFile]
    ) throws -> [String: [String: [ProjectDiagnosticEvidence]]] {
        var findingsByRuleAndPath: [String: [String: [ProjectDiagnosticEvidence]]] = [:]
        for finding in findings {
            guard projectEvidenceRuleIds.contains(finding.ruleId),
                  let coveredTargets = coveredTargetIdsByRule[finding.ruleId],
                  coveredTargets.contains(finding.targetId),
                  let target = targetsById[finding.targetId] else {
                throw ProjectEvidenceError.invalidManifest("finding for '\(finding.ruleId)' is not backed by declared target coverage")
            }
            guard finding.factKind == ProjectEvidenceFactKind.expected(forRuleId: finding.ruleId) else {
                throw ProjectEvidenceError.invalidManifest("finding for '\(finding.ruleId)' has incompatible fact kind '\(finding.factKind.rawValue)'")
            }
            try Self.validateRelativePath(finding.file)
            guard target.sources.contains(where: { $0.path == finding.file }) else {
                throw ProjectEvidenceError.invalidManifest("finding source '\(finding.file)' is not part of target '\(finding.targetId)'")
            }
            guard !finding.checkIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !finding.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  finding.line > 0,
                  finding.column > 0 else {
                throw ProjectEvidenceError.invalidManifest("finding check identifiers, messages, and 1-based locations are required")
            }
            if let analyzed = analyzedByPath[finding.file] {
                let lines = analyzed.source().split(separator: "\n", omittingEmptySubsequences: false)
                guard finding.line <= lines.count,
                      finding.column <= lines[finding.line - 1].utf8.count + 1 else {
                    throw ProjectEvidenceError.invalidManifest("finding location for '\(finding.file)' is outside the source file")
                }
            }
            findingsByRuleAndPath[finding.ruleId, default: [:]][finding.file, default: []].append(finding)
        }
        return findingsByRuleAndPath
    }

    private struct TargetValidationState {
        let targetsById: [String: ProjectTargetEvidence]
        let targetIdsBySourcePath: [String: Set<String>]
        let anchorPathByTargetId: [String: String]
    }

    private static func validateJSONShape(_ data: Data) throws {
        try rejectDuplicateJSONKeys(data)
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ProjectEvidenceError.invalidJSON(error.localizedDescription)
        }
        guard let object = raw as? [String: Any] else {
            throw ProjectEvidenceError.invalidManifest("top-level value must be an object")
        }
        guard let schema = object["schema"] as? Int else {
            throw ProjectEvidenceError.invalidManifest("integer schema is required")
        }
        guard schema == ProjectEvidenceManifest.currentSchemaVersion else {
            throw ProjectEvidenceError.unsupportedSchema(schema)
        }
        try rejectUnknownKeys(
            object,
            allowed: ["schema", "format", "producer", "targets", "coverage", "findings"],
            path: "manifest"
        )
        try validateTargetJSONShapes(object["targets"])
        try rejectUnknownKeys(
            inObjectArray: object["coverage"],
            allowed: ["ruleId", "targetIds"],
            path: "coverage"
        )
        try rejectUnknownKeys(
            inObjectArray: object["findings"],
            allowed: [
                "ruleId", "targetId", "factKind", "checkIdentifier",
                "message", "file", "line", "column", "matchedConstruct",
                "supportingContext",
            ],
            path: "findings"
        )
    }

    private static func rejectDuplicateJSONKeys(_ data: Data) throws {
        guard let source = String(data: data, encoding: .utf8) else {
            throw ProjectEvidenceError.invalidJSON("manifest is not valid UTF-8")
        }
        do {
            // JSONDecoder and JSONSerialization silently choose one duplicate.
            // Yams rejects duplicate mapping keys recursively before either runs.
            _ = try Yams.load(yaml: source)
        } catch {
            throw ProjectEvidenceError.invalidJSON(error.localizedDescription)
        }
    }

    private static func validateTargetJSONShapes(_ rawTargets: Any?) throws {
        guard let targets = rawTargets as? [[String: Any]] else { return }
        for (index, target) in targets.enumerated() {
            let path = "targets[\(index)]"
            try rejectUnknownKeys(
                target,
                allowed: [
                    "id", "name", "productType", "platform", "configuration",
                    "extractionComplete", "factsSHA256", "facts", "sources", "inputs",
                ],
                path: path
            )
            try rejectUnknownKeys(
                inObject: target["facts"],
                allowed: [
                    "buildSettings", "entitlements", "infoPlist", "resources",
                    "privacyAccessedAPITypes", "iCloudContainers", "appGroups",
                    "backgroundModes", "persistence",
                ],
                path: "\(path).facts"
            )
            try rejectUnknownKeys(
                inObjectArray: target["sources"],
                allowed: ["path", "sha256"],
                path: "\(path).sources"
            )
            try rejectUnknownKeys(
                inObjectArray: target["inputs"],
                allowed: ["kind", "path", "sha256"],
                path: "\(path).inputs"
            )
        }
    }

    private static func rejectUnknownKeys(
        inObject rawObject: Any?,
        allowed: Set<String>,
        path: String
    ) throws {
        guard let object = rawObject as? [String: Any] else { return }
        try rejectUnknownKeys(object, allowed: allowed, path: path)
    }

    private static func rejectUnknownKeys(
        inObjectArray rawObjects: Any?,
        allowed: Set<String>,
        path: String
    ) throws {
        guard let objects = rawObjects as? [[String: Any]] else { return }
        for (index, object) in objects.enumerated() {
            try rejectUnknownKeys(object, allowed: allowed, path: "\(path)[\(index)]")
        }
    }

    private static func validate(facts: ProjectTargetFacts, targetId: String) throws {
        let collections: [(String, [String])] = [
            ("resources", facts.resources),
            ("privacyAccessedAPITypes", facts.privacyAccessedAPITypes),
            ("iCloudContainers", facts.iCloudContainers),
            ("appGroups", facts.appGroups),
            ("backgroundModes", facts.backgroundModes),
        ]
        for (name, values) in collections {
            guard values.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  Set(values).count == values.count else {
                throw ProjectEvidenceError.invalidManifest("target '\(targetId)' facts.\(name) must contain unique non-empty values")
            }
        }
    }

    private static func rejectUnknownKeys(
        _ object: [String: Any],
        allowed: Set<String>,
        path: String
    ) throws {
        if let key = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw ProjectEvidenceError.invalidManifest("unknown key '\(path).\(key)'")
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
            throw ProjectEvidenceError.invalidManifest("paths must be normalized paths relative to the project root: '\(path)'")
        }
    }

    private static func containedURL(
        for path: String,
        projectRoot: URL,
        kind: String
    ) throws -> URL {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = projectRoot.appendingPathComponent(path)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard candidate.path.hasPrefix(root.path + "/") else {
            throw ProjectEvidenceError.invalidManifest(
                "\(kind) path escapes the project root through a symbolic link: '\(path)'"
            )
        }
        return candidate
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
