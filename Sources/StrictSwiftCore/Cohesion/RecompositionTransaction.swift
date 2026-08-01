import Foundation

private struct RecompositionJournalEntry: Codable {
    let operationID: String
    let path: String
    let existed: Bool
    let originalSHA256: String?
    let backupFile: String?
    let posixPermissions: Int?
}

private struct RecompositionRollbackJournal: Codable {
    static let currentSchema = 1

    let schema: Int
    let projectRoot: String
    let projectRootSHA256: String
    let createdAt: Date
    var status: String
    let entries: [RecompositionJournalEntry]
}

enum RecompositionTransaction {
    static func commit(
        operations: [RecompositionOperation],
        projectRoot: URL
    ) throws -> [String] {
        do {
            return try CampaignTransaction.commit(
                operations: operations.map { operation in
                    CampaignOperation(
                        id: operation.id,
                        kind: operation.kind.transformationKind,
                        path: operation.path,
                        expectedSHA256: operation.expectedSHA256,
                        outputSHA256: operation.outputSHA256,
                        output: operation.newContent.map { Data($0.utf8) }
                    )
                },
                projectRoot: projectRoot
            )
        } catch TransformationError.staleWorkspace {
            let path = operations.first(where: { operation in
                let url = projectRoot.appendingPathComponent(operation.path)
                guard let expected = operation.expectedSHA256,
                      let data = try? Data(contentsOf: url) else {
                    return operation.expectedSHA256 == nil &&
                        FileManager.default.fileExists(atPath: url.path)
                }
                return SHA256Digest.hexDigest(data) != expected
            })?.path ?? "unknown"
            throw RecompositionError.staleSource(path)
        } catch {
            throw RecompositionError.transactionFailed(error.localizedDescription)
        }
    }

    static func recover(projectRoot: URL) throws -> Bool {
        let directory = try activeJournalDirectory(for: projectRoot)
        let canonicalDirectory = projectRoot.resolvingSymlinksInPath()
            .appendingPathComponent(".swiftassist/transactions/active")
        let hasLegacy = FileManager.default.fileExists(atPath: directory.path)
        let hasCanonical = FileManager.default.fileExists(atPath: canonicalDirectory.path)
        guard !(hasLegacy && hasCanonical) else {
            throw RecompositionError.transactionFailed(
                "both legacy and SwiftAssist recovery journals exist; resolve one journal explicitly"
            )
        }
        if hasCanonical {
            do {
                return try CampaignTransaction.recover(projectRoot: projectRoot)
            } catch {
                throw RecompositionError.transactionFailed(error.localizedDescription)
            }
        }
        let journalURL = directory.appendingPathComponent("journal.json")
        guard FileManager.default.fileExists(atPath: journalURL.path) else {
            if FileManager.default.fileExists(atPath: directory.path) {
                // Publication never starts before the journal is durable, so
                // an unjournaled preparation directory can be discarded.
                try FileManager.default.removeItem(at: directory)
                return true
            }
            return false
        }
        let data = try Data(contentsOf: journalURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let journal = try decoder.decode(
            RecompositionRollbackJournal.self,
            from: data
        )
        guard journal.schema == RecompositionRollbackJournal.currentSchema,
              journal.projectRootSHA256 ==
                SHA256Digest.hexDigest(projectRoot.standardizedFileURL.path),
              journal.projectRoot == projectRoot.standardizedFileURL.path else {
            throw RecompositionError.transactionFailed(
                "rollback journal does not belong to this project"
            )
        }
        try restore(journal: journal, journalDirectory: directory)
        return true
    }

    private static func restore(
        journal: RecompositionRollbackJournal,
        journalDirectory: URL
    ) throws {
        let projectRoot = URL(fileURLWithPath: journal.projectRoot)
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        let backupDirectory = journalDirectory.appendingPathComponent("backups")
        for entry in journal.entries.reversed() {
            let url = try resolver.containedURL(for: entry.path, allowMissingLeaf: true)
            if entry.existed {
                guard let backupFile = entry.backupFile else {
                    throw RecompositionError.transactionFailed(
                        "missing backup metadata for '\(entry.path)'"
                    )
                }
                let data = try Data(
                    contentsOf: backupDirectory.appendingPathComponent(backupFile)
                )
                if let expected = entry.originalSHA256,
                   SHA256Digest.hexDigest(data) != expected {
                    throw RecompositionError.transactionFailed(
                        "rollback backup hash mismatch for '\(entry.path)'"
                    )
                }
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: url, options: .atomic)
                if let permissions = entry.posixPermissions {
                    try FileManager.default.setAttributes(
                        [.posixPermissions: permissions],
                        ofItemAtPath: url.path
                    )
                }
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        try FileManager.default.removeItem(at: journalDirectory)
    }

    private static func write(
        _ journal: RecompositionRollbackJournal,
        to directory: URL
    ) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(journal).write(
            to: directory.appendingPathComponent("journal.json"),
            options: .atomic
        )
    }

    private static func activeJournalDirectory(for projectRoot: URL) throws -> URL {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".strictswift", isDirectory: true)
            .appendingPathComponent("recomposition-journals", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let projectID = String(
            SHA256Digest.hexDigest(projectRoot.standardizedFileURL.path).prefix(24)
        )
        return base.appendingPathComponent(projectID, isDirectory: true)
            .appendingPathComponent("active", isDirectory: true)
    }
}

private extension RecompositionOperationKind {
    var transformationKind: TransformationOperationKind {
        switch self {
        case .create: .create
        case .replace: .replace
        case .delete: .delete
        }
    }
}
