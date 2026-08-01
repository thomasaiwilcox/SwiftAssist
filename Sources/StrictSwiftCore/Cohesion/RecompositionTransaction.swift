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
        let resolver = RecompositionTopologyResolver(
            projectRoot: projectRoot,
            configuration: RecompositionConfiguration()
        )
        let journalDirectory = try activeJournalDirectory(for: projectRoot)
        if FileManager.default.fileExists(atPath: journalDirectory.path) {
            throw RecompositionError.transactionFailed(
                "an unfinished rollback journal already exists; run 'strictswift recompose recover'"
            )
        }
        try FileManager.default.createDirectory(
            at: journalDirectory,
            withIntermediateDirectories: true
        )
        let backupDirectory = journalDirectory.appendingPathComponent("backups")
        try FileManager.default.createDirectory(
            at: backupDirectory,
            withIntermediateDirectories: true
        )

        let entries: [RecompositionJournalEntry]
        do {
            var prepared: [RecompositionJournalEntry] = []
            for (index, operation) in operations.enumerated() {
                let url = try resolver.containedURL(
                    for: operation.path,
                    allowMissingLeaf: operation.kind == .create
                )
                let existed = FileManager.default.fileExists(atPath: url.path)
                let originalData = existed ? try Data(contentsOf: url) : nil
                if let expected = operation.expectedSHA256 {
                    guard let originalData,
                          SHA256Digest.hexDigest(originalData) == expected else {
                        throw RecompositionError.staleSource(operation.path)
                    }
                } else if existed {
                    throw RecompositionError.staleSource(operation.path)
                }
                let backupName = existed ? "\(index).source" : nil
                if let originalData, let backupName {
                    try originalData.write(
                        to: backupDirectory.appendingPathComponent(backupName),
                        options: .atomic
                    )
                }
                let attributes = existed
                    ? try? FileManager.default.attributesOfItem(atPath: url.path)
                    : nil
                prepared.append(
                    RecompositionJournalEntry(
                        operationID: operation.id,
                        path: operation.path,
                        existed: existed,
                        originalSHA256: originalData.map(SHA256Digest.hexDigest),
                        backupFile: backupName,
                        posixPermissions: attributes?[.posixPermissions] as? Int
                    )
                )
            }
            entries = prepared
        } catch {
            try? FileManager.default.removeItem(at: journalDirectory)
            throw error
        }

        var journal = RecompositionRollbackJournal(
            schema: RecompositionRollbackJournal.currentSchema,
            projectRoot: projectRoot.standardizedFileURL.path,
            projectRootSHA256: SHA256Digest.hexDigest(projectRoot.standardizedFileURL.path),
            createdAt: Date(),
            status: "prepared",
            entries: entries
        )
        do {
            try write(journal, to: journalDirectory)
        } catch {
            try? FileManager.default.removeItem(at: journalDirectory)
            throw error
        }

        do {
            journal.status = "publishing"
            try write(journal, to: journalDirectory)
            for operation in operations {
                let url = try resolver.containedURL(
                    for: operation.path,
                    allowMissingLeaf: operation.kind == .create
                )
                switch operation.kind {
                case .create, .replace:
                    guard let content = operation.newContent,
                          let expectedOutput = operation.outputSHA256,
                          SHA256Digest.hexDigest(content) == expectedOutput else {
                        throw RecompositionError.invalidPlan(
                            "operation '\(operation.id)' has invalid output content"
                        )
                    }
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try Data(content.utf8).write(to: url, options: .atomic)
                    if let permissions = entries.first(where: {
                        $0.operationID == operation.id
                    })?.posixPermissions {
                        try FileManager.default.setAttributes(
                            [.posixPermissions: permissions],
                            ofItemAtPath: url.path
                        )
                    }
                case .delete:
                    if FileManager.default.fileExists(atPath: url.path) {
                        try FileManager.default.removeItem(at: url)
                    }
                }
            }
            journal.status = "complete"
            try write(journal, to: journalDirectory)
            try FileManager.default.removeItem(at: journalDirectory)
            return operations.map(\.id)
        } catch {
            try? restore(journal: journal, journalDirectory: journalDirectory)
            throw RecompositionError.transactionFailed(error.localizedDescription)
        }
    }

    static func recover(projectRoot: URL) throws -> Bool {
        let directory = try activeJournalDirectory(for: projectRoot)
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
