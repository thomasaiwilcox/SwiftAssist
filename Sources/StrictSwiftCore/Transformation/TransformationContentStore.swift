import Foundation

struct TransformationContentStore {
    let planURL: URL
    let bundleRoot: URL
    let blobsDirectory: URL
    let logsDirectory: URL

    init(planURL: URL) {
        self.planURL = planURL.standardizedFileURL
        self.bundleRoot = planURL.deletingLastPathComponent().standardizedFileURL
        self.blobsDirectory = bundleRoot.appendingPathComponent("blobs", isDirectory: true)
        self.logsDirectory = bundleRoot.appendingPathComponent("logs", isDirectory: true)
    }

    func prepare() throws {
        try FileManager.default.createDirectory(at: bundleRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: blobsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
    }

    func writeBlob(_ content: String) throws -> String {
        let data = Data(content.utf8)
        let hash = SHA256Digest.hexDigest(data)
        let url = blobsDirectory.appendingPathComponent(hash)
        if FileManager.default.fileExists(atPath: url.path) {
            let existing = try Data(contentsOf: url)
            guard SHA256Digest.hexDigest(existing) == hash else {
                throw TransformationError.tamperedBlob(hash)
            }
        } else {
            try data.write(to: url, options: .atomic)
        }
        return hash
    }

    func readBlob(_ hash: String) throws -> Data {
        guard SHA256Digest.isCanonicalHexDigest(hash) else {
            throw TransformationError.invalidPlan("blob identity is not a canonical SHA-256 digest")
        }
        let url = blobsDirectory.appendingPathComponent(hash)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TransformationError.missingBlob(hash)
        }
        let data = try Data(contentsOf: url)
        guard SHA256Digest.hexDigest(data) == hash else {
            throw TransformationError.tamperedBlob(hash)
        }
        return data
    }

    func writeIntent(_ intent: TransformationIntent) throws {
        try intent.canonicalData.write(
            to: bundleRoot.appendingPathComponent("intent.json"),
            options: .atomic
        )
    }

    func readIntent() throws -> TransformationIntent {
        let url = bundleRoot.appendingPathComponent("intent.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TransformationError.invalidPlan("plan bundle is missing intent.json")
        }
        return try TransformationIntent.load(from: url)
    }

    func writeLog(name: String, content: String) throws {
        let safe = name.map { character in
            character.isLetter || character.isNumber || character == "-" ? character : "-"
        }
        try Data(content.utf8).write(
            to: logsDirectory.appendingPathComponent(String(safe) + ".log"),
            options: .atomic
        )
    }
}
