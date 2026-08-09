import Foundation

/// Whether a workspace capability can be used as transformation authority.
public enum WorkspaceCapabilityAvailability: String, Codable, Sendable {
    case available
    case degraded
    case unavailable
}

/// Evidence-labelled status for one repository intelligence capability.
public struct WorkspaceCapabilityStatus: Codable, Hashable, Sendable {
    public let capability: AnalysisCapability
    public let availability: WorkspaceCapabilityAvailability
    public let provenance: FindingProvenance
    public let authoritative: Bool
    public let detail: String

    public init(
        capability: AnalysisCapability,
        availability: WorkspaceCapabilityAvailability,
        provenance: FindingProvenance,
        authoritative: Bool,
        detail: String
    ) {
        self.capability = capability
        self.availability = availability
        self.provenance = provenance
        self.authoritative = authoritative
        self.detail = detail
    }
}

/// Stable, serialisable identity for one source in an immutable workspace.
public struct WorkspaceSourceIdentity: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let module: String
    public let target: String?
    public let sourceRole: SourceRole
    public let classificationSource: SourceClassificationSource

    public init(
        path: String,
        sha256: String,
        module: String,
        target: String?,
        sourceRole: SourceRole,
        classificationSource: SourceClassificationSource
    ) {
        self.path = path
        self.sha256 = sha256
        self.module = module
        self.target = target
        self.sourceRole = sourceRole
        self.classificationSource = classificationSource
    }
}

/// One immutable parse of a repository. Analysis and transformation planning
/// consume this value without acquiring mutation authority over source files.
public struct WorkspaceSnapshot: Sendable {
    public let projectRoot: URL
    public let sourceFiles: [SourceFile]
    public let sources: [WorkspaceSourceIdentity]
    public let capabilities: [WorkspaceCapabilityStatus]
    public let sourceSnapshotSHA256: String
    public let topologySHA256: String
    public let index: SourceDocumentIndex

    public init(
        projectRoot: URL,
        sourceFiles: [SourceFile],
        sources: [WorkspaceSourceIdentity],
        capabilities: [WorkspaceCapabilityStatus],
        sourceSnapshotSHA256: String,
        topologySHA256: String,
        index: SourceDocumentIndex
    ) {
        self.projectRoot = projectRoot
        self.sourceFiles = sourceFiles
        self.sources = sources
        self.capabilities = capabilities
        self.sourceSnapshotSHA256 = sourceSnapshotSHA256
        self.topologySHA256 = topologySHA256
        self.index = index
    }

    public func capability(_ capability: AnalysisCapability) -> WorkspaceCapabilityStatus? {
        capabilities.first { $0.capability == capability }
    }
}

public enum WorkspaceError: Error, LocalizedError, Equatable {
    case missingPath(String)
    case unsafePath(String)
    case ambiguousSymbol(String, candidates: [String])
    case symbolNotFound(String)
    case invalidMaximumItems(Int)
    case invalidMaximumDepth(Int)
    case invalidReportBudget(Int)
    case insufficientArtifactReferenceBudget(actual: Int, minimum: Int)

    public var errorDescription: String? {
        switch self {
        case .missingPath(let path):
            return "Workspace input does not exist: \(path)"
        case .unsafePath(let path):
            return "Workspace input escapes the project root: \(path)"
        case .ambiguousSymbol(let name, let candidates):
            return "Symbol '\(name)' is ambiguous: \(candidates.sorted().joined(separator: ", "))"
        case .symbolNotFound(let name):
            return "No declaration named '\(name)' was found in the workspace."
        case .invalidMaximumItems(let value):
            return "Maximum item count \(value) must be greater than zero."
        case .invalidMaximumDepth(let value):
            return "Maximum traversal depth \(value) must be greater than zero."
        case .invalidReportBudget(let bytes):
            return "Report budget \(bytes) bytes is too small; use at least 256 bytes."
        case .insufficientArtifactReferenceBudget(let actual, let minimum):
            return "Report budget \(actual) bytes cannot contain the continuation reference; use at least \(minimum) bytes."
        }
    }
}
