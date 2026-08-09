import Foundation

/// Validated, immutable view of compiler evidence for one analysis run.
public struct CompilerEvidenceStore: Sendable {
    private struct InvocationContext: Sendable {
        let compilerVersion: String
        let moduleName: String
        let evidenceKind: String?
        let buildMetadataSHA256: String?
    }

    private struct Component: Sendable {
        let invocationContextsById: [String: InvocationContext]
        let coveredPathsByRule: [String: Set<String>]
        let findingsByRuleAndPath: [String: [String: [CompilerDiagnosticEvidence]]]
        let evidenceSHA256: String
    }

    private static let resolvedCallRuleIds: Set<String> = [
        "main-actor-blocking", "critical-section-await",
    ]

    private let projectRoot: URL
    private let components: [Component]
    public let manifestSHA256: String

    public static func load(
        from url: URL,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        compilerRuleIds: Set<String>,
        semanticBuildPath: URL? = nil
    ) throws -> CompilerEvidenceStore {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw CompilerEvidenceError.invalidManifest("manifest exceeds 64 MiB")
        } catch {
            throw CompilerEvidenceError.unreadable(url.path)
        }
        let format = try CompilerEvidenceDocumentCodec.format(in: data)
        if format == CompilerResolvedCallArtifact.formatIdentifier {
            let capabilities = SemanticCapabilityDetector(
                projectRoot: projectRoot,
                buildPath: semanticBuildPath
            ).detect()
            return try loadResolvedCallArtifact(
                data,
                path: url.path,
                projectRoot: projectRoot,
                sourceFiles: sourceFiles,
                compilerRuleIds: compilerRuleIds,
                currentSwiftVersion: capabilities.swiftVersion,
                currentBuildMetadataSHA256: capabilities.buildMetadataFingerprint
            )
        }
        if format == CompilerEvidenceBundle.formatIdentifier {
            let capabilities = SemanticCapabilityDetector(
                projectRoot: projectRoot,
                buildPath: semanticBuildPath
            ).detect()
            return try loadBundle(
                data,
                path: url.path,
                projectRoot: projectRoot,
                sourceFiles: sourceFiles,
                compilerRuleIds: compilerRuleIds,
                currentSwiftVersion: capabilities.swiftVersion,
                currentBuildMetadataSHA256: capabilities.buildMetadataFingerprint
            )
        }
        let manifest = try CompilerEvidenceDocumentCodec.decodeManifest(data)
        return try CompilerEvidenceStore(
            manifest: manifest,
            manifestSHA256: SHA256Digest.hexDigest(data),
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            compilerRuleIds: compilerRuleIds
        )
    }

    static func loadResolvedCallArtifact(
        _ data: Data,
        path: String,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        compilerRuleIds: Set<String>,
        currentSwiftVersion: String?,
        currentBuildMetadataSHA256: String?
    ) throws -> CompilerEvidenceStore {
        let artifact: CompilerResolvedCallArtifact
        do {
            artifact = try CompilerEvidenceProducer.decodeResolvedCallArtifact(data, path: path)
        } catch {
            throw CompilerEvidenceError.invalidManifest(error.localizedDescription)
        }
        guard [2, CompilerResolvedCallArtifact.currentSchemaVersion].contains(artifact.schema),
              let provenance = artifact.provenance,
              let sources = artifact.sources else {
            throw CompilerEvidenceError.invalidManifest(
                "direct analysis requires a schema-2 or schema-3 resolved-call export"
            )
        }
        guard currentSwiftVersion == provenance.swiftVersion else {
            throw CompilerEvidenceError.invalidManifest(
                "resolved-call Swift version does not match the selected toolchain"
            )
        }
        guard currentBuildMetadataSHA256 == provenance.buildMetadataSHA256 else {
            throw CompilerEvidenceError.invalidManifest(
                "resolved-call build metadata does not match --semantic-build-path"
            )
        }
        return try CompilerEvidenceStore(
            resolvedCallArtifact: artifact,
            artifactSHA256: SHA256Digest.hexDigest(data),
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            compilerRuleIds: compilerRuleIds,
            sources: sources,
            provenance: provenance
        )
    }

    static func loadBundle(
        _ data: Data,
        path: String,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        compilerRuleIds: Set<String>,
        currentSwiftVersion: String?,
        currentBuildMetadataSHA256: String?
    ) throws -> CompilerEvidenceStore {
        let bundle = try CompilerEvidenceDocumentCodec.decodeBundle(data, path: path)
        var stores: [CompilerEvidenceStore] = []
        stores.reserveCapacity(bundle.manifests.count + bundle.resolvedCallArtifacts.count)

        for manifest in bundle.manifests {
            let componentData = try CompilerEvidenceDocumentCodec.encodedComponent(manifest)
            stores.append(try CompilerEvidenceStore(
                manifest: manifest,
                manifestSHA256: SHA256Digest.hexDigest(componentData),
                projectRoot: projectRoot,
                sourceFiles: sourceFiles,
                compilerRuleIds: compilerRuleIds
            ))
        }
        for (index, artifact) in bundle.resolvedCallArtifacts.enumerated() {
            let componentData = try CompilerEvidenceDocumentCodec.encodedComponent(artifact)
            stores.append(try loadResolvedCallArtifact(
                componentData,
                path: "\(path).resolvedCallArtifacts[\(index)]",
                projectRoot: projectRoot,
                sourceFiles: sourceFiles,
                compilerRuleIds: compilerRuleIds,
                currentSwiftVersion: currentSwiftVersion,
                currentBuildMetadataSHA256: currentBuildMetadataSHA256
            ))
        }

        return try CompilerEvidenceStore(
            bundleComponents: stores.flatMap(\.components),
            bundleSHA256: SHA256Digest.hexDigest(data),
            projectRoot: projectRoot
        )
    }


    public func covers(ruleId: String, sourceFile: SourceFile) -> Bool {
        let path = CompilerEvidencePathValidator.relativePath(
            for: sourceFile.url,
            projectRoot: projectRoot
        )
        return components.contains {
            $0.coveredPathsByRule[ruleId]?.contains(path) == true
        }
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
        let relativePath = CompilerEvidencePathValidator.relativePath(
            for: sourceFile.url,
            projectRoot: projectRoot
        )
        return components.flatMap { component in
            component.findingsByRuleAndPath[ruleId]?[relativePath, default: []].map { finding in
                violation(
                    from: finding,
                    component: component,
                    sourceFile: sourceFile,
                    ruleId: ruleId,
                    category: category,
                    severity: severity
                )
            } ?? []
        }
    }

    private func violation(
        from finding: CompilerDiagnosticEvidence,
        component: Component,
        sourceFile: SourceFile,
        ruleId: String,
        category: RuleCategory,
        severity: DiagnosticSeverity
    ) -> Violation {
        let invocation = component.invocationContextsById[finding.invocationId]
        var context = finding.supportingContext
        context["compilerInvocationId"] = finding.invocationId
        context["compilerEvidenceSHA256"] = component.evidenceSHA256
        if component.evidenceSHA256 != manifestSHA256 {
            context["compilerEvidenceBundleSHA256"] = manifestSHA256
        }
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
            if let evidenceKind = invocation.evidenceKind {
                context["compilerEvidenceKind"] = evidenceKind
            }
            if let buildMetadataSHA256 = invocation.buildMetadataSHA256 {
                context["buildMetadataSHA256"] = buildMetadataSHA256
            }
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
            (CompilerEvidencePathValidator.relativePath(for: $0.url, projectRoot: projectRoot), $0)
        })
        let invocationState = try Self.validateInvocations(
            manifest.invocations,
            schema: manifest.schema,
            projectRoot: projectRoot,
            analyzedByRelativePath: analyzedByRelativePath
        )
        let coverageState = try Self.validateCoverage(
            manifest.coverage,
            schema: manifest.schema,
            compilerRuleIds: compilerRuleIds,
            invocationsById: invocationState.invocationsById,
            sourceHashesByInvocation: invocationState.sourceHashesByInvocation
        )
        let findings = try Self.validateFindings(
            manifest.findings,
            schema: manifest.schema,
            invocationsById: invocationState.invocationsById,
            compilerRuleIds: compilerRuleIds,
            invocationIdsByRule: coverageState.invocationIdsByRule,
            sourceHashesByInvocation: invocationState.sourceHashesByInvocation,
            analyzedByRelativePath: analyzedByRelativePath
        )

        let contexts = invocationState.invocationsById.mapValues {
            InvocationContext(
                compilerVersion: $0.compilerVersion,
                moduleName: $0.moduleName,
                evidenceKind: nil,
                buildMetadataSHA256: nil
            )
        }
        self.projectRoot = projectRoot.standardizedFileURL
        self.components = [
            Component(
                invocationContextsById: contexts,
                coveredPathsByRule: coverageState.coveredPathsByRule,
                findingsByRuleAndPath: findings,
                evidenceSHA256: manifestSHA256
            ),
        ]
        self.manifestSHA256 = manifestSHA256
    }

    private init(
        resolvedCallArtifact artifact: CompilerResolvedCallArtifact,
        artifactSHA256: String,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        compilerRuleIds: Set<String>,
        sources: [CompilerEvidenceSource],
        provenance: CompilerResolvedCallExportProvenance
    ) throws {
        let component = try Self.resolvedCallComponent(
            artifact: artifact,
            artifactSHA256: artifactSHA256,
            projectRoot: projectRoot,
            sourceFiles: sourceFiles,
            compilerRuleIds: compilerRuleIds,
            sources: sources,
            provenance: provenance
        )
        self.projectRoot = projectRoot.standardizedFileURL
        self.components = [component]
        self.manifestSHA256 = artifactSHA256
    }

    private static func resolvedCallComponent(
        artifact: CompilerResolvedCallArtifact,
        artifactSHA256: String,
        projectRoot: URL,
        sourceFiles: [SourceFile],
        compilerRuleIds: Set<String>,
        sources: [CompilerEvidenceSource],
        provenance: CompilerResolvedCallExportProvenance
    ) throws -> Component {
        let coveredRuleIds = try resolvedCallCoverage(
            artifact: artifact,
            compilerRuleIds: compilerRuleIds
        )
        let sourceState = try resolvedCallSourceState(
            sources: sources,
            projectRoot: projectRoot,
            sourceFiles: sourceFiles
        )
        let invocationId = "sourcekit-resolved-calls"
        let findings = try resolvedCallFindings(
            artifact: artifact,
            invocationId: invocationId,
            coveredRuleIds: coveredRuleIds,
            pathSet: sourceState.paths,
            analyzedByRelativePath: sourceState.analyzedByRelativePath
        )
        return Component(
            invocationContextsById: [
                invocationId: InvocationContext(
                    compilerVersion: provenance.swiftVersion,
                    moduleName: "SourceKit",
                    evidenceKind: CompilerResolvedCallArtifact.formatIdentifier,
                    buildMetadataSHA256: provenance.buildMetadataSHA256
                ),
            ],
            coveredPathsByRule: Dictionary(uniqueKeysWithValues: coveredRuleIds.map {
                ($0, sourceState.paths)
            }),
            findingsByRuleAndPath: findings,
            evidenceSHA256: artifactSHA256
        )
    }

    private static func resolvedCallCoverage(
        artifact: CompilerResolvedCallArtifact,
        compilerRuleIds: Set<String>
    ) throws -> Set<String> {
        let coveredRuleIds = artifact.schema == 2
            ? Set(["main-actor-blocking"])
            : Set(artifact.coveredRuleIds ?? [])
        guard !coveredRuleIds.isEmpty else {
            throw CompilerEvidenceError.invalidManifest(
                "schema-3 resolved-call coverage must not be empty"
            )
        }
        if let unknown = coveredRuleIds.sorted().first(where: { !compilerRuleIds.contains($0) }) {
            throw CompilerEvidenceError.invalidManifest(
                "'\(unknown)' is not a registered compiler-provenance rule"
            )
        }
        return coveredRuleIds
    }

    private static func resolvedCallSourceState(
        sources: [CompilerEvidenceSource],
        projectRoot: URL,
        sourceFiles: [SourceFile]
    ) throws -> (paths: Set<String>, analyzedByRelativePath: [String: SourceFile]) {
        let paths = sources.map(\.path)
        guard paths == paths.sorted(), Set(paths).count == paths.count else {
            throw CompilerEvidenceError.invalidManifest(
                "schema-2 resolved-call sources must be unique and sorted"
            )
        }
        let analyzedByRelativePath = Dictionary(uniqueKeysWithValues: sourceFiles.map {
            (CompilerEvidencePathValidator.relativePath(for: $0.url, projectRoot: projectRoot), $0)
        })
        for source in sources {
            try validateSource(
                source,
                projectRoot: projectRoot,
                analyzedByRelativePath: analyzedByRelativePath
            )
        }
        return (Set(paths), analyzedByRelativePath)
    }

    private static func resolvedCallFindings(
        artifact: CompilerResolvedCallArtifact,
        invocationId: String,
        coveredRuleIds: Set<String>,
        pathSet: Set<String>,
        analyzedByRelativePath: [String: SourceFile]
    ) throws -> [String: [String: [CompilerDiagnosticEvidence]]] {
        var findingsByRuleAndPath: [String: [String: [CompilerDiagnosticEvidence]]] = [:]
        for call in artifact.calls {
            guard coveredRuleIds.contains(call.ruleId) else {
                throw CompilerEvidenceError.invalidManifest(
                    "resolved call for '\(call.ruleId)' is outside declared artifact coverage"
                )
            }
            guard pathSet.contains(call.file) else {
                throw CompilerEvidenceError.invalidManifest(
                    "resolved-call source '\(call.file)' is not declared by the artifact"
                )
            }
            let finding = CompilerDiagnosticEvidence(
                ruleId: call.ruleId,
                invocationId: invocationId,
                factKind: .resolvedCall,
                declarationUSR: call.declarationUSR,
                message: call.message,
                file: call.file,
                line: call.line,
                column: call.column,
                matchedConstruct: call.matchedConstruct,
                supportingContext: call.supportingContext
            )
            try validate(finding: finding)
            if artifact.schema == 3, call.ruleId == "critical-section-await" {
                guard call.supportingContext["knownCriticalSectionAPI"] == "true",
                      call.supportingContext["lockInstanceUSR"]?.isEmpty == false else {
                    throw CompilerEvidenceError.invalidManifest(
                        "schema-3 critical-section-await requires knownCriticalSectionAPI=true and lockInstanceUSR"
                    )
                }
            }
            try validateLocation(finding, analyzedByRelativePath: analyzedByRelativePath)
            findingsByRuleAndPath[call.ruleId, default: [:]][call.file, default: []]
                .append(finding)
        }
        return findingsByRuleAndPath.mapValues { findingsByPath in
            findingsByPath.mapValues { $0.sorted(by: CompilerDiagnosticEvidence.canonicalOrder) }
        }
    }

    private init(
        bundleComponents: [Component],
        bundleSHA256: String,
        projectRoot: URL
    ) throws {
        var ownerByRuleAndPath: [String: [String: String]] = [:]
        for component in bundleComponents {
            for (ruleId, paths) in component.coveredPathsByRule {
                for path in paths.sorted() {
                    if let existing = ownerByRuleAndPath[ruleId]?[path] {
                        throw CompilerEvidenceError.invalidManifest(
                            "compiler evidence bundle overlaps coverage for rule '\(ruleId)' " +
                                "and source '\(path)' between components \(existing) " +
                                "and \(component.evidenceSHA256)"
                        )
                    }
                    ownerByRuleAndPath[ruleId, default: [:]][path] = component.evidenceSHA256
                }
            }
        }
        self.projectRoot = projectRoot.standardizedFileURL
        self.components = bundleComponents
        self.manifestSHA256 = bundleSHA256
    }

    private static func validateManifestHeader(_ manifest: CompilerEvidenceManifest) throws {
        guard CompilerEvidenceManifest.supportedSchemaVersions.contains(manifest.schema) else {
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
        schema: Int,
        projectRoot: URL,
        analyzedByRelativePath: [String: SourceFile]
    ) throws -> InvocationValidationState {
        let invocationsById = Dictionary(uniqueKeysWithValues: invocations.map { ($0.id, $0) })
        var sourceHashesByInvocation: [String: [String: String]] = [:]
        for invocation in invocations {
            guard !invocation.id.isEmpty, !invocation.moduleName.isEmpty, !invocation.compilerVersion.isEmpty else {
                throw CompilerEvidenceError.invalidManifest("invocation ID, module name, and compiler version must not be empty")
            }
            guard CompilerEvidencePathValidator.isSHA256(invocation.argumentsSHA256) else {
                throw CompilerEvidenceError.invalidManifest("invocation '\(invocation.id)' has an invalid argumentsSHA256")
            }
            guard CompilerEvidencePathValidator.isSHA256(invocation.diagnosticsSHA256) else {
                throw CompilerEvidenceError.invalidManifest("invocation '\(invocation.id)' has an invalid diagnosticsSHA256")
            }
            guard invocation.exitStatus == 0 else {
                throw CompilerEvidenceError.invalidManifest(
                    "invocation '\(invocation.id)' did not complete successfully"
                )
            }
            guard invocation.diagnosticsComplete else {
                throw CompilerEvidenceError.invalidManifest("invocation '\(invocation.id)' does not attest a complete diagnostic stream")
            }
            if schema == 2 {
                guard invocation.resolvedCallsSHA256 == nil,
                      invocation.resolvedCallsComplete == nil else {
                    throw CompilerEvidenceError.invalidManifest(
                        "schema-2 invocation '\(invocation.id)' must not contain resolved-call export fields"
                    )
                }
            } else {
                let hasHash = invocation.resolvedCallsSHA256 != nil
                let hasCompleteness = invocation.resolvedCallsComplete != nil
                guard hasHash == hasCompleteness else {
                    throw CompilerEvidenceError.invalidManifest(
                        "invocation '\(invocation.id)' must contain both resolvedCallsSHA256 and resolvedCallsComplete"
                    )
                }
                if let hash = invocation.resolvedCallsSHA256 {
                    guard CompilerEvidencePathValidator.isSHA256(hash),
                          invocation.resolvedCallsComplete == true else {
                        throw CompilerEvidenceError.invalidManifest(
                            "invocation '\(invocation.id)' must attest a complete resolved-call export with a valid SHA-256"
                        )
                    }
                }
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
        try CompilerEvidencePathValidator.validateRelativePath(source.path)
        guard CompilerEvidencePathValidator.isSHA256(source.sha256) else {
            throw CompilerEvidenceError.invalidManifest("source '\(source.path)' has an invalid SHA-256")
        }
        let sourceURL = try CompilerEvidencePathValidator.containedURL(
            for: source.path,
            projectRoot: projectRoot
        )
        let actual: String
        if let analyzed = analyzedByRelativePath[source.path] {
            actual = analyzed.contentSHA256
        } else {
            guard let digest = try? SHA256Digest.hexDigest(contentsOf: sourceURL) else {
                throw CompilerEvidenceError.invalidManifest("source '\(source.path)' is unreadable")
            }
            actual = digest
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
        schema: Int,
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
            if schema == 3, resolvedCallRuleIds.contains(coverage.ruleId) {
                for invocationId in ids {
                    guard let invocation = invocationsById[invocationId],
                          invocation.resolvedCallsSHA256 != nil,
                          invocation.resolvedCallsComplete == true else {
                        throw CompilerEvidenceError.invalidManifest(
                            "schema-3 coverage for '\(coverage.ruleId)' requires a complete hash-bound resolved-call export from invocation '\(invocationId)'"
                        )
                    }
                }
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
        schema: Int,
        invocationsById: [String: CompilerInvocationEvidence],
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
            try CompilerEvidencePathValidator.validateRelativePath(finding.file)
            guard sourceHashesByInvocation[finding.invocationId]?[finding.file] != nil else {
                throw CompilerEvidenceError.invalidManifest("finding source '\(finding.file)' is not part of invocation '\(finding.invocationId)'")
            }
            try Self.validate(finding: finding)
            if schema == 3, finding.factKind == .resolvedCall {
                guard let invocation = invocationsById[finding.invocationId],
                      invocation.resolvedCallsSHA256 != nil,
                      invocation.resolvedCallsComplete == true else {
                    throw CompilerEvidenceError.invalidManifest(
                        "resolved-call finding for '\(finding.ruleId)' is not backed by a complete hash-bound export"
                    )
                }
            }
            try validateLocation(finding, analyzedByRelativePath: analyzedByRelativePath)
            findingsByRuleAndPath[finding.ruleId, default: [:]][finding.file, default: []].append(finding)
        }
        return findingsByRuleAndPath
    }

    private static func validateLocation(
        _ finding: CompilerDiagnosticEvidence,
        analyzedByRelativePath: [String: SourceFile]
    ) throws {
        guard let analyzed = analyzedByRelativePath[finding.file] else { return }
        let lines = analyzed.source().split(separator: "\n", omittingEmptySubsequences: false)
        guard finding.line <= lines.count,
              finding.column <= lines[finding.line - 1].utf8.count + 1 else {
            throw CompilerEvidenceError.invalidManifest(
                "finding location for '\(finding.file)' is outside the source file"
            )
        }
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

}
