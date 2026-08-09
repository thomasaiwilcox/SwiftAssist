import Foundation

extension ChangeReviewPipeline {
    func validatedLineage(in workspace: WorkspaceSnapshot) throws -> ValidatedLineage {
        var plans: [String: SavedLineagePlan] = [:]
        var proofValues: [(path: String, data: Data, proof: TransformationProofBundle)] = []
        let decoder = JSONDecoder()
        for directoryName in [".swiftassist", ".strictswift"] {
            let directory = workspace.projectRoot.appendingPathComponent(directoryName)
            guard let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            ) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "json" {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                let data = try BoundedFileReader.read(from: url, maximumBytes: StructuredDocumentLimits.evidenceOrState)
                let path = WorkspaceLoader.relativePath(url, from: workspace.projectRoot)
                if let plan = try? decoder.decode(TransformationPlan.self, from: data),
                   (try? plan.validateContract()) != nil, plan.ownership == .managed {
                    let hash = SHA256Digest.hexDigest(data)
                    let managed = validatedManagedPaths(
                        for: plan,
                        projectRoot: workspace.projectRoot
                    )
                    guard !managed.isEmpty else { continue }
                    plans[hash] = SavedLineagePlan(
                        plan: plan, path: path, sha256: hash, managedPaths: managed.sorted()
                    )
                } else if let proof = try? decoder.decode(TransformationProofBundle.self, from: data),
                          proof.schemaVersion == 1,
                          proof.format == "swiftassist-transformation-proof",
                          SHA256Digest.isCanonicalHexDigest(proof.planSHA256),
                          SHA256Digest.isCanonicalHexDigest(proof.beforeSourceSnapshotSHA256),
                          SHA256Digest.isCanonicalHexDigest(proof.afterSourceSnapshotSHA256) {
                    proofValues.append((path, data, proof))
                }
            }
        }
        var artifacts: [ReviewLineageArtifact] = plans.values.map { saved in
            ReviewLineageArtifact(
                kind: "transformation-plan", path: saved.path, sha256: saved.sha256,
                planSHA256: nil, intentID: saved.plan.intentID, recipe: saved.plan.recipe,
                affectedPaths: saved.managedPaths,
                affectedSymbols: saved.plan.operations
                    .filter { saved.managedPaths.contains($0.path) }
                    .flatMap(\.affectedSymbols).sorted(),
                verificationStatus: nil
            )
        }
        for value in proofValues {
            guard let saved = plans[value.proof.planSHA256],
                  value.proof.intentID == saved.plan.intentID,
                  value.proof.recipe == saved.plan.recipe,
                  value.proof.afterSourceSnapshotSHA256 == workspace.sourceSnapshotSHA256 else { continue }
            artifacts.append(ReviewLineageArtifact(
                kind: "transformation-proof", path: value.path,
                sha256: SHA256Digest.hexDigest(value.data),
                planSHA256: value.proof.planSHA256,
                intentID: saved.plan.intentID, recipe: saved.plan.recipe,
                affectedPaths: saved.managedPaths,
                affectedSymbols: saved.plan.operations
                    .filter { saved.managedPaths.contains($0.path) }
                    .flatMap(\.affectedSymbols).sorted(),
                verificationStatus: value.proof.status.rawValue
            ))
        }
        let managedPaths = Set(plans.values.flatMap(\.managedPaths)).sorted()
        let managedBytes = managedPaths.reduce(0) { total, path in
            let url = workspace.projectRoot.appendingPathComponent(path)
            return total + ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        var durations: [String: Int] = [:]
        for value in proofValues
        where plans[value.proof.planSHA256] != nil &&
            value.proof.afterSourceSnapshotSHA256 == workspace.sourceSnapshotSHA256 {
            for command in value.proof.commands {
                let phase = command.argv.contains(where: { $0 == "test" || $0.contains("test") })
                    ? "test"
                    : command.argv.contains(where: { $0 == "build" || $0.contains("build") }) ? "build" : "other"
                durations[phase, default: 0] += Int((command.durationSeconds * 1_000).rounded())
            }
        }
        return ValidatedLineage(
            artifacts: artifacts.sorted { ($0.kind, $0.path) < ($1.kind, $1.path) },
            managedPaths: managedPaths, managedBytes: managedBytes,
            commandDurationsMilliseconds: durations
        )
    }

    func validatedManagedPaths(
        for plan: TransformationPlan,
        projectRoot: URL
    ) -> [String] {
        plan.operations.compactMap { operation -> String? in
            guard operation.kind != .delete,
                  let output = operation.outputSHA256 else { return nil }
            let sourceURL = projectRoot.appendingPathComponent(operation.path)
            guard let sourceData = try? BoundedFileReader.read(
                    from: sourceURL,
                    maximumBytes: StructuredDocumentLimits.evidenceOrState
                  ),
                  SHA256Digest.hexDigest(sourceData) == output,
                  let source = String(data: sourceData, encoding: .utf8),
                  source.contains("Generated by SwiftAssist"),
                  source.contains("Recipe: \(plan.recipe)"),
                  source.contains("Intent: \(plan.intentID)") else { return nil }
            return operation.path
        }
    }

    func contentSnapshot(at root: URL) throws -> ContentSnapshot {
        try rejectInScopeSubmodules(at: root)
        let gitFiles = VerificationProcessRunner.run(
            executable: "git",
            arguments: ["-C", root.path, "ls-files", "-z", "--cached", "--others"],
            workingDirectory: root,
            timeoutSeconds: 60
        )
        if gitFiles.exitCode == 0 {
            let paths = gitFiles.output.split(separator: "\0").map(String.init).sorted()
            var entries: [ReviewContentEntry] = []
            for path in paths where !isExcluded(path) {
                guard !path.hasPrefix("../"), !path.hasPrefix("/") else {
                    throw ReviewError.invalidRequest("Git returned unsafe snapshot path '\(path)'")
                }
                let url = root.appendingPathComponent(path)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true {
                    throw ReviewError.invalidRequest("review snapshots do not follow symbolic link '\(path)'")
                }
                guard values.isRegularFile == true else { continue }
                let digest = try SHA256Digest.fileDigest(contentsOf: url)
                entries.append(ReviewContentEntry(
                    path: path,
                    sha256: digest.hexDigest,
                    byteCount: digest.byteCount
                ))
            }
            return finalizedContentSnapshot(entries)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        ) else { return ContentSnapshot(entries: [], sha256: SHA256Digest.hexDigest("")) }
        var entries: [ReviewContentEntry] = []
        for case let url as URL in enumerator {
            let path = WorkspaceLoader.relativePath(url, from: root)
            if isExcluded(path) {
                enumerator.skipDescendants()
                continue
            }
            let components = path.split(separator: "/").map(String.init)
            if components.contains(where: Self.excludedComponents.contains) {
                enumerator.skipDescendants()
                continue
            }
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                throw ReviewError.invalidRequest("review snapshots do not follow symbolic link '\(path)'")
            }
            guard values.isRegularFile == true else { continue }
            let digest = try SHA256Digest.fileDigest(contentsOf: url)
            entries.append(ReviewContentEntry(
                path: path,
                sha256: digest.hexDigest,
                byteCount: digest.byteCount
            ))
        }
        return finalizedContentSnapshot(entries)
    }

    func rejectInScopeSubmodules(at root: URL) throws {
        let topLevel = VerificationProcessRunner.run(
            executable: "git", arguments: ["-C", root.path, "rev-parse", "--show-toplevel"],
            workingDirectory: root, timeoutSeconds: 30
        )
        guard topLevel.exitCode == 0 else {
            if FileManager.default.fileExists(atPath: root.appendingPathComponent(".gitmodules").path) {
                throw ReviewError.invalidRequest("review snapshots do not support submodules")
            }
            return
        }
        let repositoryRoot = URL(
            fileURLWithPath: topLevel.output.trimmingCharacters(in: .whitespacesAndNewlines)
        ).standardizedFileURL
        let scope = WorkspaceLoader.relativePath(root, from: repositoryRoot)
        let status = VerificationProcessRunner.run(
            executable: "git", arguments: ["-C", repositoryRoot.path, "submodule", "status", "--recursive"],
            workingDirectory: repositoryRoot, timeoutSeconds: 30
        )
        guard status.exitCode == 0 else { return }
        let paths = status.output.split(separator: "\n").compactMap { line -> String? in
            let fields = line.drop(while: { $0 == " " || $0 == "-" || $0 == "+" || $0 == "U" })
                .split(whereSeparator: { $0 == " " || $0 == "\t" })
            return fields.count >= 2 ? String(fields[1]) : nil
        }
        let inScope = paths.filter { scope.isEmpty || $0 == scope || $0.hasPrefix(scope + "/") }
        guard inScope.isEmpty else {
            throw ReviewError.invalidRequest(
                "review snapshots do not support in-scope submodules: \(inScope.sorted().joined(separator: ", "))"
            )
        }
    }

    func repositoryUsesGitLFS(_ root: URL) -> Bool {
        guard let source = try? String(
            contentsOf: root.appendingPathComponent(".gitattributes"), encoding: .utf8
        ) else { return false }
        return source.range(of: "filter\\s*=\\s*lfs", options: .regularExpression) != nil
    }

    func finalizedContentSnapshot(_ values: [ReviewContentEntry]) -> ContentSnapshot {
        let entries = values.sorted { $0.path < $1.path }
        let identity = entries.map { "\($0.path)|\($0.sha256)|\($0.byteCount)" }.joined(separator: "\n")
        return ContentSnapshot(entries: entries, sha256: SHA256Digest.hexDigest(identity))
    }

    func documentIdentity<T: Encodable>(_ value: T?) -> String {
        guard let value else { return SHA256Digest.hexDigest("none") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256Digest.hexDigest((try? encoder.encode(value)) ?? Data())
    }

    func uniqueDuplicationPackets(_ violations: [Violation]) -> [DuplicationDecisionPacket] {
        var values: [String: DuplicationDecisionPacket] = [:]
        for packet in violations.compactMap(\.duplication) { values[packet.groupId] = packet }
        return values.keys.sorted().compactMap { values[$0] }
    }

    func uniqueFragmentationPackets(_ violations: [Violation]) -> [RecompositionDecisionPacket] {
        var values: [String: RecompositionDecisionPacket] = [:]
        for packet in violations.compactMap(\.recomposition) { values[packet.familyID] = packet }
        return values.keys.sorted().compactMap { values[$0] }
    }

    func reviewEvidenceRecords(
        files: [ReviewFileDelta], findings: [ReviewFindingLead],
        policyResults: [ReviewPolicyResult], requirements: [ReviewRequirementResult],
        lineage: [ReviewLineageArtifact], benchmarks: [ReviewBenchmarkReference]
    ) -> [ReviewEvidenceRecord] {
        var records = files.map { value in
            ReviewEvidenceRecord(
                id: SHA256Digest.hexDigest("workspace-delta|\(value.kind.rawValue)|\(value.previousPath ?? "")|\(value.path)|\(value.beforeSHA256 ?? "")|\(value.afterSHA256 ?? "")"),
                source: .workspaceDelta, classification: .deterministic,
                basis: "Exact repository-content SHA-256 identities.",
                artifactSHA256: value.afterSHA256 ?? value.beforeSHA256,
                paths: [value.previousPath, value.path].compactMap { $0 }.sorted(), symbols: []
            )
        }
        records += findings.map { value in
            ReviewEvidenceRecord(
                id: value.stableID, source: .analysisFinding,
                classification: value.evidence == .deterministic ? .deterministic : .advisory,
                basis: "Configured rule \(value.ruleID) using \(value.provenance.rawValue) evidence.",
                artifactSHA256: nil, paths: [value.path], symbols: []
            )
        }
        records += policyResults.map { value in
            ReviewEvidenceRecord(
                id: SHA256Digest.hexDigest("policy|\(value.id)|\(value.detail)"),
                source: .explicitReviewPolicy, classification: value.classification,
                basis: value.detail, artifactSHA256: nil, paths: [], symbols: []
            )
        }
        records += requirements.map { value in
            ReviewEvidenceRecord(
                id: SHA256Digest.hexDigest("requirement|\(value.id)|\(value.outcome.rawValue)|\(value.evidence.joined(separator: "|"))"),
                source: value.acceptedEvidence.isEmpty ? .featureSpecification : .testExecution,
                classification: value.outcome == .review ? .advisory :
                    value.outcome == .unproven || value.outcome == .unassessable ? .unproven : .policyDeterministic,
                basis: value.evidence.joined(separator: " "), artifactSHA256: nil,
                paths: [], symbols: []
            )
        }
        records += lineage.map { value in
            ReviewEvidenceRecord(
                id: value.sha256,
                source: value.kind == "transformation-proof" ? .transformationProof : .workspaceDelta,
                classification: .deterministic,
                basis: "Validated SwiftAssist \(value.kind) for intent \(value.intentID).",
                artifactSHA256: value.sha256, paths: value.affectedPaths,
                symbols: value.affectedSymbols
            )
        }
        records += benchmarks.map { value in
            ReviewEvidenceRecord(
                id: value.sha256, source: .historicalComparison,
                classification: .deterministic,
                basis: "Explicit agent benchmark run \(value.run.taskID) (\(value.run.method.rawValue)).",
                artifactSHA256: value.sha256, paths: [value.path], symbols: []
            )
        }
        return records.sorted { ($0.source.rawValue, $0.id) < ($1.source.rawValue, $1.id) }
    }

    func configurationIdentity(_ configuration: Configuration, root: URL) -> String {
        for path in [
            ".swiftassist.yml", "swiftassist.yml", ".swiftassist/config.yml",
            ".strictswift.yml", "strictswift.yml", ".strictswift/config.yml",
        ] {
            if let digest = try? SHA256Digest.hexDigest(
                contentsOf: root.appendingPathComponent(path)
            ) {
                return digest
            }
        }
        let defaults = [configuration.schema.description, configuration.profile.rawValue,
                        configuration.include.sorted().joined(separator: "\0"),
                        configuration.exclude.sorted().joined(separator: "\0")].joined(separator: "|")
        return SHA256Digest.hexDigest(defaults)
    }

    func isExcluded(_ path: String) -> Bool {
        if path.hasPrefix(".swiftassist/artifacts/") || path.hasPrefix(".swiftassist/runs/") ||
            path.hasPrefix(".swiftassist/reviews/") || path.hasPrefix(".strictswift/artifacts/") ||
            path.hasPrefix(".strictswift/runs/") || path.hasPrefix(".strictswift/reviews/") {
            return true
        }
        return path.split(separator: "/").map(String.init).contains(where: Self.excludedComponents.contains)
    }

    func fileDeltas(base: [ReviewContentEntry], candidate: [ReviewContentEntry]) -> [ReviewFileDelta] {
        let old = Dictionary(uniqueKeysWithValues: base.map { ($0.path, $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.map { ($0.path, $0) })
        var removed = Set(old.keys).subtracting(Set(new.keys))
        var added = Set(new.keys).subtracting(Set(old.keys))
        var result: [ReviewFileDelta] = []
        let removedByHash = Dictionary(grouping: removed.compactMap { path in
            old[path].map { (path: path, entry: $0) }
        }, by: { $0.entry.sha256 })
        let addedByHash = Dictionary(grouping: added.compactMap { path in
            new[path].map { (path: path, entry: $0) }
        }, by: { $0.entry.sha256 })
        for hash in Set(removedByHash.keys).intersection(addedByHash.keys).sorted() {
            guard let former = removedByHash[hash], former.count == 1,
                  let latter = addedByHash[hash], latter.count == 1 else { continue }
            let before = former[0].path, after = latter[0].path
            removed.remove(before); added.remove(after)
            result.append(ReviewFileDelta(
                kind: .moved, path: after, previousPath: before,
                beforeSHA256: hash, afterSHA256: hash, byteDelta: 0
            ))
        }
        for path in Set(old.keys).intersection(Set(new.keys)).sorted() {
            guard let before = old[path], let after = new[path],
                  before.sha256 != after.sha256 else { continue }
            result.append(ReviewFileDelta(
                kind: .modified, path: path, previousPath: nil,
                beforeSHA256: before.sha256, afterSHA256: after.sha256,
                byteDelta: after.byteCount - before.byteCount
            ))
        }
        result += added.sorted().compactMap { path in
            guard let entry = new[path] else { return nil }
            return ReviewFileDelta(
                kind: .added, path: path, previousPath: nil, beforeSHA256: nil,
                afterSHA256: entry.sha256, byteDelta: entry.byteCount
            )
        }
        result += removed.sorted().compactMap { path in
            guard let entry = old[path] else { return nil }
            return ReviewFileDelta(
                kind: .removed, path: path, previousPath: nil,
                beforeSHA256: entry.sha256, afterSHA256: nil, byteDelta: -entry.byteCount
            )
        }
        return result.sorted { ($0.path, $0.kind.rawValue) < ($1.path, $1.kind.rawValue) }
    }

    func classify(
        _ values: [ReviewFileDelta],
        base: WorkspaceSnapshot,
        candidate: WorkspaceSnapshot,
        managedPaths: Set<String>,
        configuredGeneratedRoots: [String]
    ) -> [ReviewFileDelta] {
        let old = Dictionary(uniqueKeysWithValues: base.sources.map { ($0.path, $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.sources.map { ($0.path, $0) })
        return values.map { value in
            let identity = value.kind == .removed ? old[value.path] : new[value.path]
            let configuredGenerated = configuredGeneratedRoots.contains {
                value.path == $0 || value.path.hasPrefix($0 + "/")
            }
            return ReviewFileDelta(
                kind: value.kind,
                path: value.path,
                previousPath: value.previousPath,
                beforeSHA256: value.beforeSHA256,
                afterSHA256: value.afterSHA256,
                byteDelta: value.byteDelta,
                sourceRole: identity?.sourceRole,
                target: identity?.target,
                analysisSelection: identity == nil ? .notAnalyzed : .analyzed,
                ownership: managedPaths.contains(value.path)
                    ? "swiftassist-managed"
                    : configuredGenerated ? "configured-generated" : "unclassified"
            )
        }
    }

    func configuredGeneratedRoots(in root: URL) throws -> [String] {
        let names = [
            ".swiftassist/transform.yml", ".swiftassist/transform.yaml",
            ".strictswift/transform.yml", ".strictswift/transform.yaml",
        ]
        guard names.contains(where: {
            FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
        }) else { return [] }
        return [try TransformationPolicy.discoverAndLoad(in: root).managedRoot]
    }

    func declaration(_ value: IndexedDeclaration) -> ReviewDeclarationIdentity {
        return ReviewDeclarationIdentity(
            qualifiedName: value.qualifiedName, kind: value.kind, module: value.module,
            target: value.target, sourceRole: value.sourceRole,
            path: value.path, line: value.line, signature: value.signature,
            accessibility: value.accessibility,
            attributes: value.attributes,
            isAsync: value.isAsync,
            isThrowing: value.isThrowing,
            returnTypeSpelling: value.returnTypeSpelling,
            isPublic: value.accessibility == .public || value.accessibility == .open
        )
    }

    func conformanceDeltas(
        base: WorkspaceSnapshot, candidate: WorkspaceSnapshot
    ) -> [ReviewConformanceDelta] {
        func identity(_ value: IndexedConformance) -> ReviewConformanceIdentity {
            ReviewConformanceIdentity(
                typeName: value.typeName, protocolName: value.protocolName,
                path: value.path, line: value.line, provenance: value.provenance,
                completeness: .conservative
            )
        }
        func key(_ value: IndexedConformance) -> String {
            "\(value.typeName)|\(value.protocolName)|\(value.path)"
        }
        let oldGroups = Dictionary(grouping: base.index.conformances, by: key)
        let newGroups = Dictionary(grouping: candidate.index.conformances, by: key)
        var result: [ReviewConformanceDelta] = []
        for conformanceKey in Set(oldGroups.keys).union(newGroups.keys).sorted() {
            let old = (oldGroups[conformanceKey] ?? []).sorted { $0.line < $1.line }
            let new = (newGroups[conformanceKey] ?? []).sorted { $0.line < $1.line }
            if old.count > new.count {
                result += old.suffix(old.count - new.count).map {
                    ReviewConformanceDelta(kind: .removed, conformance: identity($0))
                }
            } else if new.count > old.count {
                result += new.suffix(new.count - old.count).map {
                    ReviewConformanceDelta(kind: .added, conformance: identity($0))
                }
            }
        }
        return result.sorted {
            ($0.conformance.path, $0.conformance.line, $0.kind.rawValue) <
                ($1.conformance.path, $1.conformance.line, $1.kind.rawValue)
        }
    }

    func declarationDeltas(
        base: WorkspaceSnapshot, candidate: WorkspaceSnapshot
    ) -> [ReviewDeclarationDelta] {
        let baseDeclarations = base.index.declarations
        let candidateDeclarations = candidate.index.declarations
        func key(_ value: IndexedDeclaration) -> String {
            "\(value.module)|\(value.kind.rawValue)|\(value.qualifiedName)"
        }
        let oldGroups = Dictionary(grouping: baseDeclarations, by: key)
        let newGroups = Dictionary(grouping: candidateDeclarations, by: key)
        var result: [ReviewDeclarationDelta] = []
        for identity in Set(oldGroups.keys).union(newGroups.keys).sorted() {
            var old = (oldGroups[identity] ?? []).sorted { ($0.path, $0.line, $0.signature) < ($1.path, $1.line, $1.signature) }
            var new = (newGroups[identity] ?? []).sorted { ($0.path, $0.line, $0.signature) < ($1.path, $1.line, $1.signature) }

            // Remove byte-equivalent declaration identities first so inserting an
            // overload or extension cannot shift every later declaration pairing.
            var oldIndex = old.count - 1
            while oldIndex >= 0, !old.isEmpty {
                if let newIndex = new.firstIndex(where: {
                    $0.path == old[oldIndex].path && $0.signature == old[oldIndex].signature
                }) {
                    old.remove(at: oldIndex)
                    new.remove(at: newIndex)
                }
                oldIndex -= 1
            }

            // Identical headers in another file are exact declaration moves.
            oldIndex = old.count - 1
            while oldIndex >= 0, !old.isEmpty {
                if let newIndex = new.firstIndex(where: { $0.signature == old[oldIndex].signature }) {
                    result.append(ReviewDeclarationDelta(
                        kind: .moved,
                        before: declaration(old[oldIndex]),
                        after: declaration(new[newIndex])
                    ))
                    old.remove(at: oldIndex)
                    new.remove(at: newIndex)
                }
                oldIndex -= 1
            }

            // Pair remaining declarations in their original file before using the
            // deterministic residual order for simultaneous move-and-edit cases.
            oldIndex = old.count - 1
            while oldIndex >= 0, !old.isEmpty {
                if let newIndex = new.firstIndex(where: { $0.path == old[oldIndex].path }) {
                    result.append(ReviewDeclarationDelta(
                        kind: .modified,
                        before: declaration(old[oldIndex]),
                        after: declaration(new[newIndex])
                    ))
                    old.remove(at: oldIndex)
                    new.remove(at: newIndex)
                }
                oldIndex -= 1
            }

            let paired = min(old.count, new.count)
            for index in 0..<paired {
                result.append(ReviewDeclarationDelta(
                    kind: old[index].path == new[index].path ? .modified : .moved,
                    before: declaration(old[index]),
                    after: declaration(new[index])
                ))
            }
            result += old.dropFirst(paired).map {
                ReviewDeclarationDelta(kind: .removed, before: declaration($0), after: nil)
            }
            result += new.dropFirst(paired).map {
                ReviewDeclarationDelta(kind: .added, before: nil, after: declaration($0))
            }
        }
        return result
    }

    func edges(_ workspace: WorkspaceSnapshot) -> Set<ReviewDependencyEdge> {
        Set(workspace.sourceFiles.flatMap { file in
            let path = WorkspaceLoader.relativePath(file.url, from: workspace.projectRoot)
            return file.imports.map {
                ReviewDependencyEdge(sourceModule: file.moduleName, importedModule: $0.moduleName, path: path)
            }
        })
    }

    func dependencyDeltas(
        base: WorkspaceSnapshot, candidate: WorkspaceSnapshot
    ) -> [ReviewDependencyDelta] {
        let old = edges(base), new = edges(candidate)
        return (new.subtracting(old).map { ReviewDependencyDelta(kind: .added, edge: $0) } +
                old.subtracting(new).map { ReviewDependencyDelta(kind: .removed, edge: $0) })
            .sorted { ($0.edge.sourceModule, $0.edge.importedModule, $0.edge.path, $0.kind.rawValue) <
                ($1.edge.sourceModule, $1.edge.importedModule, $1.edge.path, $1.kind.rawValue) }
    }

    func productionLines(_ workspace: WorkspaceSnapshot) -> Int {
        workspace.sourceFiles.filter { $0.sourceRole == .production }.reduce(0) {
            $0 + $1.source().split(separator: "\n", omittingEmptySubsequences: false).count
        }
    }

}
