import Foundation

private struct TransformationJournalEntry: Codable {
    let operationID: String
    let path: String
    let existed: Bool
    let originalSHA256: String?
    let backupFile: String?
    let permissions: Int?
}

private struct TransformationJournal: Codable, ProjectBoundTransactionJournal {
    let schema: Int
    let projectRoot: String
    let projectRootSHA256: String
    let createdAt: Date
    var status: TransformationJournalStatus
    let entries: [TransformationJournalEntry]
}

private enum TransformationJournalStatus: String, Codable {
    case prepared
    case publishing
    case complete
}

struct CampaignOperation: Sendable {
    let id: String
    let kind: TransformationOperationKind
    let path: String
    let expectedSHA256: String?
    let outputSHA256: String?
    let output: Data?
}

enum CampaignTransaction {
    static func commit(
        operations: [CampaignOperation],
        projectRoot: URL
    ) throws -> [String] {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let journalDirectory = root.appendingPathComponent(
            ".swiftassist/transactions/active",
            isDirectory: true
        )
        guard !FileManager.default.fileExists(atPath: journalDirectory.path) else {
            throw TransformationError.transactionFailed(
                "an unfinished journal exists; run 'swiftassist transform recover'"
            )
        }
        let backupDirectory = journalDirectory.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let entries: [TransformationJournalEntry]
        do {
            entries = try prepareEntries(
                operations: operations,
                root: root,
                backupDirectory: backupDirectory
            )
        } catch {
            // best-effort: preparation failed before publication, so only its private journal remains
            try? FileManager.default.removeItem(at: journalDirectory)
            throw error
        }
        var journal = TransformationJournal(
            schema: 1,
            projectRoot: root.path,
            projectRootSHA256: SHA256Digest.hexDigest(root.path),
            createdAt: Date(),
            status: .prepared,
            entries: entries
        )
        do {
            try write(journal, directory: journalDirectory)
            journal.status = .publishing
            try write(journal, directory: journalDirectory)
            try publish(operations: operations, entries: entries, root: root)
            journal.status = .complete
            try write(journal, directory: journalDirectory)
            try FileManager.default.removeItem(at: journalDirectory)
            return operations.map(\.id)
        } catch {
            let publicationError = error
            do {
                try restore(journal: journal, directory: journalDirectory)
            } catch {
                throw TransformationError.transactionFailed(
                    "publication failed: \(publicationError.localizedDescription); " +
                        "rollback also failed: \(error.localizedDescription)"
                )
            }
            throw TransformationError.transactionFailed(publicationError.localizedDescription)
        }
    }

    static func recover(projectRoot: URL) throws -> Bool {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let directory = root.appendingPathComponent(".swiftassist/transactions/active")
        let journalURL: URL
        switch try TransactionJournalReader.locate(in: directory) {
        case .absent:
            return false
        case .discardedPreparation:
            return true
        case .journal(let locatedURL):
            journalURL = locatedURL
        }
        let journal = try TransactionJournalReader.read(
            TransformationJournal.self,
            from: journalURL,
            policy: TransactionJournalReadPolicy(
                expectedSchema: 1,
                expectedProjectRoot: root,
                oversizedMessage: "journal exceeds 64 MiB",
                invalidBindingMessage: "journal does not belong to this project",
                failure: TransformationError.transactionFailed
            )
        )
        switch journal.status {
        case .prepared, .complete:
            try FileManager.default.removeItem(at: directory)
        case .publishing:
            try restore(journal: journal, directory: directory)
        }
        return true
    }

    private static func prepareEntries(
        operations: [CampaignOperation],
        root: URL,
        backupDirectory: URL
    ) throws -> [TransformationJournalEntry] {
        var entries: [TransformationJournalEntry] = []
        entries.reserveCapacity(operations.count)
        for (index, operation) in operations.enumerated() {
            let url = try containedURL(
                operation.path,
                root: root,
                allowMissing: operation.kind == .create
            )
            let existed = FileManager.default.fileExists(atPath: url.path)
            let original = existed ? try Data(contentsOf: url) : nil
            try validateOriginal(original, expectedSHA256: operation.expectedSHA256)
            let backup = existed ? "\(index).source" : nil
            if let original, let backup {
                try original.write(
                    to: backupDirectory.appendingPathComponent(backup),
                    options: .atomic
                )
            }
            let attributes = existed
                ? try? FileManager.default.attributesOfItem(atPath: url.path)
                : nil
            entries.append(
                TransformationJournalEntry(
                    operationID: operation.id,
                    path: operation.path,
                    existed: existed,
                    originalSHA256: original.map(SHA256Digest.hexDigest),
                    backupFile: backup,
                    permissions: attributes?[.posixPermissions] as? Int
                )
            )
        }
        return entries
    }

    private static func validateOriginal(
        _ original: Data?,
        expectedSHA256: String?
    ) throws {
        if let expectedSHA256 {
            guard let original,
                  SHA256Digest.hexDigest(original) == expectedSHA256 else {
                throw TransformationError.staleWorkspace
            }
        } else if original != nil {
            throw TransformationError.staleWorkspace
        }
    }

    private static func publish(
        operations: [CampaignOperation],
        entries: [TransformationJournalEntry],
        root: URL
    ) throws {
        for (operation, entry) in zip(operations, entries) {
            let url = try containedURL(
                operation.path,
                root: root,
                allowMissing: operation.kind == .create
            )
            switch operation.kind {
            case .create, .replace:
                let data = try validatedOutput(for: operation)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: url, options: .atomic)
                if let permissions = entry.permissions {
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
    }

    private static func validatedOutput(for operation: CampaignOperation) throws -> Data {
        guard let data = operation.output,
              let expected = operation.outputSHA256,
              SHA256Digest.hexDigest(data) == expected else {
            throw TransformationError.invalidPlan(
                "operation '\(operation.id)' has invalid output content"
            )
        }
        return data
    }

    private static func restore(journal: TransformationJournal, directory: URL) throws {
        let root = URL(fileURLWithPath: journal.projectRoot)
        let backups = directory.appendingPathComponent("backups")
        try TransactionBackupRestorer.restore(
            entries: journal.entries.reversed().map {
                TransactionBackupRestoreEntry(
                    path: $0.path,
                    existed: $0.existed,
                    originalSHA256: $0.originalSHA256,
                    backupFile: $0.backupFile,
                    permissions: $0.permissions
                )
            },
            backupDirectory: backups,
            destinationURL: {
                try containedURL($0, root: root, allowMissing: true)
            },
            failure: TransformationError.transactionFailed
        )
        try FileManager.default.removeItem(at: directory)
    }

    private static func write(_ journal: TransformationJournal, directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(journal).write(
            to: directory.appendingPathComponent("journal.json"),
            options: .atomic
        )
    }

    static func containedURL(_ path: String, root: URL, allowMissing: Bool) throws -> URL {
        try TransformationPathValidator.validate(path)
        let candidate = root.appendingPathComponent(path).standardizedFileURL
        let resolved: URL
        if allowMissing, !FileManager.default.fileExists(atPath: candidate.path) {
            resolved = candidate.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(candidate.lastPathComponent)
        } else {
            resolved = candidate.resolvingSymlinksInPath()
        }
        guard resolved.path.hasPrefix(root.path + "/") else {
            throw TransformationError.unsafePath(path)
        }
        return candidate
    }
}

enum AtomicWorkspaceTransaction {
    static func commit(
        plan: TransformationPlan,
        contentStore: TransformationContentStore,
        projectRoot: URL
    ) throws -> [String] {
        let operations = try plan.operations.map { operation in
            CampaignOperation(
                id: operation.id,
                kind: operation.kind,
                path: operation.path,
                expectedSHA256: operation.expectedSHA256,
                outputSHA256: operation.outputSHA256,
                output: try operation.blobSHA256.map(contentStore.readBlob)
            )
        }
        return try CampaignTransaction.commit(operations: operations, projectRoot: projectRoot)
    }

    static func recover(projectRoot: URL) throws -> Bool {
        try CampaignTransaction.recover(projectRoot: projectRoot)
    }

    static func containedURL(_ path: String, root: URL, allowMissing: Bool) throws -> URL {
        try CampaignTransaction.containedURL(path, root: root, allowMissing: allowMissing)
    }
}
