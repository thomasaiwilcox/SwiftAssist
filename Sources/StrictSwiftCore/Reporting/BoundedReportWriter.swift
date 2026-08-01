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
        if full.count <= budgetBytes {
            return String(decoding: full, as: UTF8.self) + "\n"
        }

        let reference = BoundedArtifactReport(artifact: try persist(full, projectRoot: projectRoot))
        let bounded = try encoder.encode(reference)
        guard bounded.count <= budgetBytes else {
            throw WorkspaceError.invalidReportBudget(budgetBytes)
        }
        return String(decoding: bounded, as: UTF8.self) + "\n"
    }

    public func persist<T: Encodable>(
        _ value: T,
        projectRoot: URL
    ) throws -> AgentArtifactReference {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try persist(encoder.encode(value), projectRoot: projectRoot)
    }

    private func persist(_ full: Data, projectRoot: URL) throws -> AgentArtifactReference {
        let hash = SHA256Digest.hexDigest(full)
        let relativePath = ".swiftassist/artifacts/reports/\(hash).json"
        let url = projectRoot.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try full.write(to: url, options: .atomic)
        return AgentArtifactReference(path: relativePath, sha256: hash, byteCount: full.count)
    }
}
