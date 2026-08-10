import Foundation

/// Owns the exact source set for an analysis run and every projection derived
/// from it. Keeping mutation and cache invalidation together prevents callers
/// from observing projections built from an obsolete source snapshot.
///
/// SAFETY: Each mutable domain is protected by its corresponding lock. Source
/// mutations release `sourceLock` before invalidating projections, while every
/// projection holds its own lock before reading the source set. That ordering
/// avoids lock inversion and ensures an in-flight stale build is discarded.
final class AnalysisSourceState: @unchecked Sendable {
    private let configuration: Configuration
    private let projectRoot: URL

    private var sourceFiles: [URL: SourceFile] = [:]
    private var assertionEvidenceSourceFiles: [URL: SourceFile] = [:]
    private var canonicalSourceFile: SourceFile?
    private let sourceLock = NSLock()

    private var globalGraph: GlobalReferenceGraph?
    private let graphLock = NSLock()

    private var annotationTracker: AnnotationScopeTracker?
    private let annotationLock = NSLock()

    private var collectionConformingTypeNames: Set<String>?
    private let collectionConformanceLock = NSLock()

    private var assertionHelperNamesByTarget: [String: Set<String>]?
    private let assertionHelperLock = NSLock()

    private var temporaryPathEvidence: TemporaryPathProjectEvidence?
    private let temporaryPathLock = NSLock()

    private var ownershipMemorySnapshot: OwnershipMemorySnapshot?
    private let ownershipMemoryLock = NSLock()

    private var recompositionPlan: RecompositionPlan?
    private var recompositionPlanningFailed = false
    private let recompositionLock = NSLock()

    init(configuration: Configuration, projectRoot: URL) {
        self.configuration = configuration
        self.projectRoot = projectRoot
    }

    func sourceFile(at url: URL) -> SourceFile? {
        sourceLock.lock()
        defer { sourceLock.unlock() }
        return sourceFiles[url]
    }

    func addSourceFile(_ sourceFile: SourceFile) {
        sourceLock.lock()
        sourceFiles[sourceFile.url] = sourceFile
        if let currentCanonical = canonicalSourceFile {
            if sourceFile.url == currentCanonical.url ||
                sourceFile.url.path < currentCanonical.url.path {
                canonicalSourceFile = sourceFile
            }
        } else {
            canonicalSourceFile = sourceFile
        }
        sourceLock.unlock()

        invalidateSourceDerivedState()
    }

    func addAssertionEvidenceSourceFile(_ sourceFile: SourceFile) {
        sourceLock.lock()
        assertionEvidenceSourceFiles[sourceFile.url] = sourceFile
        sourceLock.unlock()

        assertionHelperLock.lock()
        assertionHelperNamesByTarget = nil
        assertionHelperLock.unlock()
    }

    var canonicalFile: SourceFile? {
        sourceLock.lock()
        defer { sourceLock.unlock() }
        return canonicalSourceFile
    }

    var allSourceFiles: [SourceFile] {
        sourceLock.lock()
        defer { sourceLock.unlock() }
        return sourceFiles.values.sorted { $0.url.path < $1.url.path }
    }

    private var assertionSourceFiles: [SourceFile] {
        sourceLock.lock()
        defer { sourceLock.unlock() }
        return sourceFiles.merging(assertionEvidenceSourceFiles) { selected, _ in selected }
            .values.sorted { $0.url.path < $1.url.path }
    }

    func ownershipSnapshot() -> OwnershipMemorySnapshot {
        ownershipMemoryLock.lock()
        defer { ownershipMemoryLock.unlock() }
        if let snapshot = ownershipMemorySnapshot { return snapshot }

        let files = allSourceFiles
        let identities = files.map { file in
            WorkspaceSourceIdentity(
                path: WorkspaceLoader.relativePath(file.url, from: projectRoot),
                sha256: file.contentSHA256,
                module: file.moduleName,
                target: file.targetName,
                sourceRole: file.sourceRole,
                classificationSource: file.classification.source
            )
        }.sorted { $0.path < $1.path }
        let sourceLines = identities.map { "\($0.path)|\($0.sha256)" }
        let topologyLines = identities.map {
            "\($0.path)|\($0.target ?? "")|\($0.module)|\($0.sourceRole.rawValue)|\($0.classificationSource.rawValue)"
        }
        let authoritativeTopology = identities.allSatisfy {
            $0.classificationSource == .authoritativeTarget ||
                $0.classificationSource == .swiftPackage
        }
        let capabilities = [
            WorkspaceCapabilityStatus(
                capability: .syntax,
                availability: .available,
                provenance: .syntax,
                authoritative: true,
                detail: "Every selected Swift source was parsed from exact SHA-256-bound bytes."
            ),
            WorkspaceCapabilityStatus(
                capability: .projectGraph,
                availability: authoritativeTopology ? .available : .degraded,
                provenance: .projectGraph,
                authoritative: authoritativeTopology,
                detail: authoritativeTopology
                    ? "Target topology is authoritative."
                    : "Some target topology is inferred."
            ),
            WorkspaceCapabilityStatus(
                capability: .semantic,
                availability: .unavailable,
                provenance: .semantic,
                authoritative: false,
                detail: "The advisory rule snapshot has no semantic identity overlay."
            ),
            WorkspaceCapabilityStatus(
                capability: .index,
                availability: .unavailable,
                provenance: .index,
                authoritative: false,
                detail: "The advisory rule snapshot has no compiler index."
            ),
            WorkspaceCapabilityStatus(
                capability: .compiler,
                availability: .unavailable,
                provenance: .compiler,
                authoritative: false,
                detail: "Compiler diagnostics are separate evidence."
            ),
            WorkspaceCapabilityStatus(
                capability: .compilerOwnership,
                availability: .unavailable,
                provenance: .compilerOwnership,
                authoritative: false,
                detail: "Compiler ownership facts are separate evidence."
            ),
            WorkspaceCapabilityStatus(
                capability: .runtimeMemory,
                availability: .unavailable,
                provenance: .runtimeMemory,
                authoritative: false,
                detail: "Runtime memory observations are separate evidence."
            ),
        ]
        let workspace = WorkspaceSnapshot(
            projectRoot: projectRoot,
            sourceFiles: files,
            sources: identities,
            capabilities: capabilities,
            sourceSnapshotSHA256: SHA256Digest.hexDigest(sourceLines.joined(separator: "\n")),
            topologySHA256: SHA256Digest.hexDigest(topologyLines.joined(separator: "\n")),
            index: SourceDocumentIndex(sourceFiles: files, projectRoot: projectRoot)
        )
        let snapshot = OwnershipMemorySnapshotBuilder().build(from: workspace)
        ownershipMemorySnapshot = snapshot
        return snapshot
    }

    func sharedRecompositionPlan(
        projectEvidence: ProjectEvidenceStore?
    ) -> RecompositionPlan? {
        recompositionLock.lock()
        defer { recompositionLock.unlock() }
        if let plan = recompositionPlan { return plan }
        if recompositionPlanningFailed { return nil }

        do {
            let sources = allSourceFiles
            let evidenceTargets = Dictionary(uniqueKeysWithValues: sources.compactMap {
                sourceFile -> (String, String)? in
                guard let target = projectEvidence?.recompositionTargetName(for: sourceFile) else {
                    return nil
                }
                let root = projectRoot.standardizedFileURL.path
                let path = sourceFile.url.standardizedFileURL.path
                let relative = path.hasPrefix(root + "/")
                    ? String(path.dropFirst(root.count + 1))
                    : path
                return (relative, target)
            })
            let plan = try RecompositionPlanner(
                projectRoot: projectRoot,
                configuration: configuration,
                projectEvidenceTargets: evidenceTargets
            ).makePlan(sourceFiles: sources)
            recompositionPlan = plan
            return plan
        } catch {
            recompositionPlanningFailed = true
            return nil
        }
    }

    func referenceGraph() -> GlobalReferenceGraph {
        graphLock.lock()
        defer { graphLock.unlock() }
        if let graph = globalGraph { return graph }

        let graph = GlobalReferenceGraph()
        graph.build(from: allSourceFiles)
        globalGraph = graph
        return graph
    }

    func annotations() -> AnnotationScopeTracker {
        annotationLock.lock()
        defer { annotationLock.unlock() }
        if let tracker = annotationTracker { return tracker }

        let tracker = AnnotationScopeTracker.analyze(allSourceFiles)
        annotationTracker = tracker
        return tracker
    }

    func collectionConformers() -> Set<String> {
        collectionConformanceLock.lock()
        defer { collectionConformanceLock.unlock() }
        if let collectionConformingTypeNames { return collectionConformingTypeNames }
        let names = CollectionConformanceIndex.typeNames(in: allSourceFiles)
        collectionConformingTypeNames = names
        return names
    }

    func assertionHelpers(for sourceFile: SourceFile) -> Set<String> {
        assertionHelperLock.lock()
        defer { assertionHelperLock.unlock() }
        if assertionHelperNamesByTarget == nil {
            assertionHelperNamesByTarget = AssertionFunctionIndex.helperNamesByTarget(
                in: assertionSourceFiles
            )
        }
        return assertionHelperNamesByTarget?[AssertionFunctionIndex.targetKey(for: sourceFile)] ?? []
    }

    func sharedTemporaryPathEvidence() -> TemporaryPathProjectEvidence {
        temporaryPathLock.lock()
        defer { temporaryPathLock.unlock() }
        if let evidence = temporaryPathEvidence { return evidence }

        let evidence = TemporaryPathProjectEvidence(sourceFiles: allSourceFiles)
        temporaryPathEvidence = evidence
        return evidence
    }

    func invalidateRecompositionPlan() {
        recompositionLock.lock()
        recompositionPlan = nil
        recompositionPlanningFailed = false
        recompositionLock.unlock()
    }

    private func invalidateSourceDerivedState() {
        graphLock.lock()
        globalGraph = nil
        graphLock.unlock()

        annotationLock.lock()
        annotationTracker = nil
        annotationLock.unlock()

        collectionConformanceLock.lock()
        collectionConformingTypeNames = nil
        collectionConformanceLock.unlock()

        assertionHelperLock.lock()
        assertionHelperNamesByTarget = nil
        assertionHelperLock.unlock()

        temporaryPathLock.lock()
        temporaryPathEvidence = nil
        temporaryPathLock.unlock()

        ownershipMemoryLock.lock()
        ownershipMemorySnapshot = nil
        ownershipMemoryLock.unlock()

        invalidateRecompositionPlan()
    }
}
