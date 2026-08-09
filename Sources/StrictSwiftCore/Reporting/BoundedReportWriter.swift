import Foundation

public struct AgentArtifactReference: Codable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let byteCount: Int

    public init(path: String, sha256: String, byteCount: Int) {
        self.path = path
        self.sha256 = sha256
        self.byteCount = byteCount
    }
}

public struct BoundedArtifactReport: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let truncated: Bool
    public let artifact: AgentArtifactReference

    public init(artifact: AgentArtifactReference) {
        schemaVersion = 1
        format = "swiftassist-artifact-reference"
        truncated = true
        self.artifact = artifact
    }
}

public struct BoundedReportWriter: Sendable {
    public init() {}

    public func render<T: Encodable>(
        _ value: T,
        budgetBytes: Int,
        projectRoot: URL
    ) throws -> String {
        guard budgetBytes >= 256 else {
            throw WorkspaceError.invalidReportBudget(budgetBytes)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let full = try encoder.encode(value)
        if full.count < budgetBytes {
            return String(decoding: full, as: UTF8.self) + "\n"
        }

        let artifact = artifactReference(for: full)
        let reference = BoundedArtifactReport(artifact: artifact)
        let bounded = try encoder.encode(reference)
        let requiredBudget = bounded.count + 1
        guard requiredBudget <= budgetBytes else {
            throw WorkspaceError.insufficientArtifactReferenceBudget(
                actual: budgetBytes,
                minimum: requiredBudget
            )
        }
        try persist(full, artifact: artifact, projectRoot: projectRoot)
        return String(decoding: bounded, as: UTF8.self) + "\n"
    }

    public func persist<T: Encodable>(
        _ value: T,
        projectRoot: URL
    ) throws -> AgentArtifactReference {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let full = try encoder.encode(value)
        let artifact = artifactReference(for: full)
        try persist(full, artifact: artifact, projectRoot: projectRoot)
        return artifact
    }

    private func artifactReference(for full: Data) -> AgentArtifactReference {
        let hash = SHA256Digest.hexDigest(full)
        let relativePath = ".swiftassist/artifacts/reports/\(hash).json"
        return AgentArtifactReference(path: relativePath, sha256: hash, byteCount: full.count)
    }

    private func persist(
        _ full: Data,
        artifact: AgentArtifactReference,
        projectRoot: URL
    ) throws {
        let url = projectRoot.appendingPathComponent(artifact.path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try full.write(to: url, options: .atomic)
    }
}
