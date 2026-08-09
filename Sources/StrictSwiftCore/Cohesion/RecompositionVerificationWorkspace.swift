import Foundation
import SwiftParser
import SwiftSyntax

extension RecompositionVerifier {
    func validatePlanBindings(
        _ plan: RecompositionPlan,
        projectRoot: URL,
        configuration: Configuration
    ) throws {
        guard plan.toolVersion == RecompositionEngine.toolVersion else {
            throw RecompositionError.invalidPlan(
                "tool version \(plan.toolVersion) does not match \(RecompositionEngine.toolVersion)"
            )
        }
        guard plan.projectRootSHA256 == SHA256Digest.hexDigest(projectRoot.path) else {
            throw RecompositionError.invalidPlan("project root fingerprint changed")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard plan.configurationSHA256 ==
                SHA256Digest.hexDigest(try encoder.encode(configuration)) else {
            throw RecompositionError.invalidPlan("configuration fingerprint changed")
        }
        let topologyLines = plan.sources.sorted { $0.path < $1.path }.map {
            "\($0.path)|\($0.target)|\($0.module)|\($0.sourceRole.rawValue)|\($0.topologyProvenance.rawValue)"
        }
        guard plan.topologySHA256 ==
                SHA256Digest.hexDigest(topologyLines.joined(separator: "\n")) else {
            throw RecompositionError.invalidPlan("topology fingerprint is inconsistent")
        }
        let snapshotLines = plan.sources.sorted { $0.path < $1.path }.map {
            "\($0.path)|\($0.sha256)"
        }
        guard plan.sourceSnapshotSHA256 ==
                SHA256Digest.hexDigest(snapshotLines.joined(separator: "\n")) else {
            throw RecompositionError.invalidPlan("source snapshot fingerprint is inconsistent")
        }
        try validateCurrentSourceHashes(plan.sources, projectRoot: projectRoot)
    }

    func validateCurrentSourceHashes(
        _ sources: [RecompositionSourceSnapshot],
        projectRoot: URL
    ) throws {
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        for source in sources {
            let url = try resolver.containedURL(for: source.path)
            guard let digest = try? SHA256Digest.hexDigest(contentsOf: url),
                  digest == source.sha256 else {
                throw RecompositionError.staleSource(source.path)
            }
        }
    }

    func validateCanonicalPlanning(
        _ savedPlan: RecompositionPlan,
        projectRoot: URL,
        configuration: Configuration
    ) throws {
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: configuration.recomposition
        )
        let currentSources = try savedPlan.sources.map { snapshot in
            let url = try resolver.containedURL(for: snapshot.path)
            let moduleName: String
            switch snapshot.topologyProvenance {
            case .configured, .conventional:
                moduleName = "Unknown"
            case .explicitTarget, .projectEvidence, .swiftPM:
                moduleName = snapshot.module
            }
            return try SourceFile(
                url: url,
                moduleName: moduleName,
                classification: SourceClassification(
                    role: snapshot.sourceRole,
                    targetName: snapshot.topologyProvenance == .explicitTarget
                        ? snapshot.target
                        : nil,
                    source: snapshot.topologyProvenance == .explicitTarget
                        ? .authoritativeTarget
                        : .assumedProduction
                )
            )
        }
        let evidenceTargets = Dictionary(uniqueKeysWithValues: savedPlan.sources.compactMap {
            $0.topologyProvenance == .projectEvidence
                ? ($0.path, $0.target)
                : nil
        })
        let regenerated = try RecompositionPlanner(
            projectRoot: projectRoot,
            configuration: configuration,
            projectEvidenceTargets: evidenceTargets
        ).makePlan(sourceFiles: currentSources)
        guard regenerated.operations == savedPlan.operations,
              regenerated.sources == savedPlan.sources,
              regenerated.families == savedPlan.families else {
            throw RecompositionError.invalidPlan(
                "saved families or operations do not match a fresh deterministic planning pass"
            )
        }
    }

    func selectedFamilies(
        in plan: RecompositionPlan,
        requested: Set<String>?,
        approvals: Set<String>
    ) throws -> [RecompositionFamily] {
        let byID = Dictionary(uniqueKeysWithValues: plan.families.map { ($0.id, $0) })
        let selection: Set<String>
        if let requested {
            selection = requested.union(approvals)
        } else {
            selection = Set(plan.families.filter {
                $0.assessment == .automatic && !$0.operationIDs.isEmpty
            }.map(\.id)).union(approvals)
        }
        for id in selection where byID[id] == nil {
            throw RecompositionError.familyNotFound(id)
        }
        for id in approvals {
            guard let family = byID[id], family.assessment == .review else {
                throw RecompositionError.invalidPlan(
                    "approval '\(id)' does not identify a review family"
                )
            }
        }
        return try selection.sorted().map { id in
            guard let family = byID[id] else {
                throw RecompositionError.familyNotFound(id)
            }
            switch family.assessment {
            case .automatic:
                return family
            case .review:
                guard approvals.contains(id) else {
                    throw RecompositionError.approvalRequired(id)
                }
                return family
            case .protected:
                throw RecompositionError.verificationFailed(
                    "family '\(id)' is protected"
                )
            case .blocked:
                throw RecompositionError.verificationFailed(
                    "family '\(id)' is blocked"
                )
            }
        }
    }

    func validateOperationSet(
        _ operations: [RecompositionOperation],
        selectedFamilies: [RecompositionFamily],
        projectRoot: URL
    ) throws {
        if selectedFamilies.contains(where: { $0.operationIDs.isEmpty }) {
            throw RecompositionError.invalidPlan(
                "a selected review family is advisory-only and has no mechanical operations"
            )
        }
        guard Set(operations.map(\.path)).count == operations.count else {
            throw RecompositionError.invalidPlan(
                "selected families contain conflicting operations for the same path"
            )
        }
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        for operation in operations {
            _ = try resolver.containedURL(
                for: operation.path,
                allowMissingLeaf: operation.kind == .create
            )
            switch operation.kind {
            case .create:
                guard operation.expectedSHA256 == nil,
                      operation.newContent != nil,
                      operation.outputSHA256 != nil else {
                    throw RecompositionError.invalidPlan(
                        "invalid create operation '\(operation.id)'"
                    )
                }
            case .replace:
                guard operation.expectedSHA256 != nil,
                      operation.newContent != nil,
                      operation.outputSHA256 != nil else {
                    throw RecompositionError.invalidPlan(
                        "invalid replace operation '\(operation.id)'"
                    )
                }
            case .delete:
                guard operation.expectedSHA256 != nil,
                      operation.newContent == nil,
                      operation.outputSHA256 == nil else {
                    throw RecompositionError.invalidPlan(
                        "invalid delete operation '\(operation.id)'"
                    )
                }
            }
        }
    }

    func applyToShadow(
        _ operations: [RecompositionOperation],
        projectRoot: URL
    ) throws {
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        for operation in operations {
            let url = try resolver.containedURL(
                for: operation.path,
                allowMissingLeaf: operation.kind == .create
            )
            let currentDigest = try? SHA256Digest.hexDigest(contentsOf: url)
            if let expected = operation.expectedSHA256 {
                guard currentDigest == expected else {
                    throw RecompositionError.staleSource(operation.path)
                }
            } else if currentDigest != nil {
                throw RecompositionError.staleSource(operation.path)
            }
            switch operation.kind {
            case .create, .replace:
                guard let content = operation.newContent,
                      let outputHash = operation.outputSHA256,
                      SHA256Digest.hexDigest(content) == outputHash else {
                    throw RecompositionError.invalidPlan(
                        "invalid rendered output for '\(operation.path)'"
                    )
                }
                let tree = Parser.parse(source: content)
                let checker = RecompositionSyntaxErrorChecker(viewMode: .sourceAccurate)
                checker.walk(tree)
                guard !checker.hasErrors else {
                    throw RecompositionError.verificationFailed(
                        "rendered source does not parse: \(operation.path)"
                    )
                }
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try Data(content.utf8).write(to: url, options: .atomic)
                guard let writtenDigest = try? SHA256Digest.hexDigest(contentsOf: url),
                      writtenDigest == outputHash else {
                    throw RecompositionError.verificationFailed(
                        "rendered output hash mismatch: \(operation.path)"
                    )
                }
            case .delete:
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    func declarationSurfaceDigest(
        paths: [String],
        projectRoot: URL
    ) throws -> String {
        var declarations: [String] = []
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        for path in paths.sorted() {
            let url = try resolver.containedURL(for: path)
            let sourceFile = try SourceFile(url: url)
            let inventory = SourceDocumentInventory(
                sourceFile: sourceFile,
                projectRoot: projectRoot
            )
            declarations.append(
                contentsOf: inventory.items.compactMap { item in
                    if case .importDeclaration = item.kind { return nil }
                    return SHA256Digest.hexDigest(item.coreSource)
                }
            )
        }
        return SHA256Digest.hexDigest(declarations.sorted().joined(separator: "\n"))
    }

    func pathsAfterApplying(
        plan: RecompositionPlan,
        operations: [RecompositionOperation]
    ) -> [String] {
        var paths = Set(plan.sources.map(\.path))
        for operation in operations {
            switch operation.kind {
            case .create, .replace:
                paths.insert(operation.path)
            case .delete:
                paths.remove(operation.path)
            }
        }
        return paths.sorted()
    }

    func shadowDiffMatches(
        originalFileHashes: [String: String],
        operations: [RecompositionOperation],
        shadow: VerificationWorkspace
    ) -> Bool {
        var expected = originalFileHashes
        for operation in operations {
            switch operation.kind {
            case .create, .replace:
                guard let outputSHA256 = operation.outputSHA256 else {
                    return false
                }
                expected[operation.path] = outputSHA256
            case .delete:
                expected.removeValue(forKey: operation.path)
            }
        }
        guard let actual = try? shadow.fileHashes() else {
            return false
        }
        return actual == expected
    }

    func sourceDigest(paths: [String], projectRoot: URL) throws -> String {
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        let lines = try paths.sorted().map { path -> String in
            let digest = try SHA256Digest.hexDigest(contentsOf: resolver.containedURL(for: path))
            return "\(path)|\(digest)"
        }
        return SHA256Digest.hexDigest(lines.joined(separator: "\n"))
    }

    static func canonicalPlanSHA256(_ plan: RecompositionPlan) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return SHA256Digest.hexDigest(try encoder.encode(plan))
    }

    func normalizedDiagnostics(
        _ outputs: [String: String],
        workspace: URL,
        scratch: URL
    ) -> String {
        let diagnosticLines = outputs.keys.sorted().flatMap { name in
            outputs[name, default: ""].split(separator: "\n").compactMap { line -> String? in
                let value = String(line)
                guard value.contains("error:") || value.contains("warning:") else {
                    return nil
                }
                return normalizeOutput(value, workspace: workspace, scratch: scratch)
            }
        }
        return diagnosticLines.sorted().joined(separator: "\n")
    }

    func outputDigest(
        _ outputs: [String: String],
        names: [String],
        workspace: URL,
        scratch: URL
    ) -> String {
        let normalized = names.sorted().map { name in
            "\(name)\n\(normalizeOutput(outputs[name, default: ""], workspace: workspace, scratch: scratch))"
        }
        return SHA256Digest.hexDigest(normalized.joined(separator: "\n"))
    }

    func normalizeOutput(_ output: String, workspace: URL, scratch: URL) -> String {
        output
            .replacingOccurrences(of: workspace.path, with: "{workspace}")
            .replacingOccurrences(of: scratch.path, with: "{scratch}")
            .split(separator: "\n")
            .filter { !$0.hasPrefix("[") || !$0.contains("/") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func normalizedSymbolGraphDigest(under root: URL) -> String? {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return nil
        }
        var graphs: [String] = []
        for case let url as URL in enumerator
        where url.lastPathComponent.hasSuffix(".symbols.json") ||
                url.pathExtension == "symbolgraph" {
            guard let data = try? BoundedFileReader.read(
                    from: url,
                    maximumBytes: StructuredDocumentLimits.evidenceOrState
                  ),
                  let object = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }
            let normalized = removeSourceLocations(from: object)
            guard let encoded = try? JSONSerialization.data(
                withJSONObject: normalized,
                options: [.sortedKeys]
            ) else {
                continue
            }
            graphs.append(SHA256Digest.hexDigest(encoded))
        }
        guard !graphs.isEmpty else { return nil }
        return SHA256Digest.hexDigest(graphs.sorted().joined(separator: "\n"))
    }

    func removeSourceLocations(from value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            let pairs: [(String, Any)] = dictionary.compactMap { key, value in
                if key == "location" || key == "sourceOrigin" {
                    return nil
                }
                return (key, removeSourceLocations(from: value))
            }
            return Dictionary<String, Any>(uniqueKeysWithValues: pairs)
        }
        if let array = value as? [Any] {
            return array.map(removeSourceLocations)
        }
        return value
    }

    func commandFailureDetail(_ result: VerificationProcessResult) -> String {
        if result.timedOut {
            return "Command timed out."
        }
        let suffix = String(result.output.suffix(4_000))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return suffix.isEmpty
            ? "Command exited with status \(result.exitCode)."
            : "Command exited with status \(result.exitCode): \(suffix)"
    }

}

private final class RecompositionSyntaxErrorChecker: SyntaxVisitor {
    var hasErrors = false

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        if token.presence == .missing {
            hasErrors = true
            return .skipChildren
        }
        return .visitChildren
    }

    override func visit(_ node: UnexpectedNodesSyntax) -> SyntaxVisitorContinueKind {
        hasErrors = true
        return .skipChildren
    }
}
