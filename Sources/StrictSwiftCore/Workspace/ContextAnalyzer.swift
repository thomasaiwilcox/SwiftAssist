import Foundation

public struct ContextExcerpt: Codable, Hashable, Sendable {
    public let path: String
    public let startLine: Int
    public let endLine: Int
    public let source: String
}

public struct ContextPacket: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let subject: String
    public let snapshotSHA256: String
    public let declaration: IndexedDeclaration?
    public let impact: ImpactPacket
    public let excerpts: [ContextExcerpt]
    public let recipeCandidates: [TransformationDescriptor]
    public let limitations: [String]
    public let truncated: Bool
    public let continuationArtifact: AgentArtifactReference?
}

public struct ContextAnalyzer: Sendable {
    public init() {}

    /// Builds context using the impact analyzer's bounded-item semantics.
    /// Nonpositive limits retain counts but omit items from every impact group.
    public func inspect(
        subject: String,
        in snapshot: WorkspaceSnapshot,
        registry: TransformationRegistry = .builtIn,
        maximumItemsPerGroup: Int = 20
    ) -> ContextPacket {
        let impact = ImpactAnalyzer().inspect(
            subject: subject,
            in: snapshot,
            maximumItemsPerGroup: maximumItemsPerGroup
        )
        let declaration = impact.canonicalDeclaration
        let excerpts = declaration.flatMap { excerpt(for: $0, in: snapshot) }.map { [$0] } ?? []
        let available = Set(snapshot.capabilities.filter {
            $0.availability == .available
        }.map(\.capability))
        let candidates = declaration.map { declaration in
            registry.descriptors.filter { descriptor in
                descriptor.requiredPlanningCapabilities.isSubset(of: available) &&
                    descriptor.contextApplicability?.matches(declaration) == true
            }
        } ?? []
        return ContextPacket(
            schemaVersion: 2,
            format: "agent-context",
            subject: subject,
            snapshotSHA256: snapshot.sourceSnapshotSHA256,
            declaration: declaration,
            impact: impact,
            excerpts: excerpts,
            recipeCandidates: candidates,
            limitations: impact.skipped.map { "\($0.dimension): \($0.reason)" } + [
                "Recipe candidates include only recipes whose applicability can be established from syntax-indexed declaration evidence."
            ],
            truncated: impact.truncated,
            continuationArtifact: nil
        )
    }

    private func excerpt(
        for declaration: IndexedDeclaration,
        in snapshot: WorkspaceSnapshot
    ) -> ContextExcerpt? {
        guard let file = snapshot.sourceFiles.first(where: {
            WorkspaceLoader.relativePath($0.url, from: snapshot.projectRoot) == declaration.path
        }) else { return nil }
        let lines = file.source().split(separator: "\n", omittingEmptySubsequences: false)
        guard !lines.isEmpty else { return nil }
        let start = max(1, declaration.line - 2)
        let end = min(lines.count, declaration.line + 2)
        return ContextExcerpt(
            path: declaration.path,
            startLine: start,
            endLine: end,
            source: lines[(start - 1)..<end].joined(separator: "\n")
        )
    }
}

private extension TransformationContextApplicability {
    func matches(_ declaration: IndexedDeclaration) -> Bool {
        guard subjectKinds.contains(declaration.kind),
              subjectSourceRoles.contains(declaration.sourceRole) else {
            return false
        }
        return requiredInheritedTypesAnyOf.isEmpty ||
            !requiredInheritedTypesAnyOf.isDisjoint(with: declaration.inheritedTypeSpellings)
    }
}
