import Foundation

protocol ProjectBoundTransactionJournal: Decodable {
    var schema: Int { get }
    var projectRoot: String { get }
    var projectRootSHA256: String { get }
}

enum TransactionJournalLookup {
    case absent
    case discardedPreparation
    case journal(URL)
}

struct TransactionJournalReadPolicy<Failure: Error> {
    let expectedSchema: Int
    let expectedProjectRoot: URL
    let oversizedMessage: String
    let invalidBindingMessage: String
    let failure: (String) -> Failure
}

enum TransactionJournalReader {
    static func locate(in directory: URL) throws -> TransactionJournalLookup {
        let journalURL = directory.appendingPathComponent("journal.json")
        if FileManager.default.fileExists(atPath: journalURL.path) {
            return .journal(journalURL)
        }
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return .absent
        }
        // Publication never starts before the journal is durable, so an
        // unjournaled preparation directory contains no published source state.
        try FileManager.default.removeItem(at: directory)
        return .discardedPreparation
    }

    static func read<Journal: ProjectBoundTransactionJournal, Failure: Error>(
        _ type: Journal.Type,
        from journalURL: URL,
        policy: TransactionJournalReadPolicy<Failure>
    ) throws -> Journal {
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: journalURL,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw policy.failure(policy.oversizedMessage)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let journal = try decoder.decode(type, from: data)
        let rootPath = policy.expectedProjectRoot.standardizedFileURL.path
        guard journal.schema == policy.expectedSchema,
              journal.projectRoot == rootPath,
              journal.projectRootSHA256 == SHA256Digest.hexDigest(rootPath) else {
            throw policy.failure(policy.invalidBindingMessage)
        }
        return journal
    }
}

struct TransactionBackupRestoreEntry: Sendable {
    let path: String
    let existed: Bool
    let originalSHA256: String?
    let backupFile: String?
    let permissions: Int?
}

enum TransactionBackupRestorer {
    static func restore<Failure: Error>(
        entries: [TransactionBackupRestoreEntry],
        backupDirectory: URL,
        destinationURL: (String) throws -> URL,
        failure: (String) -> Failure
    ) throws {
        let prepared = try prepare(
            entries: entries,
            backupDirectory: backupDirectory,
            destinationURL: destinationURL,
            failure: failure
        )
        defer {
            for item in prepared {
                if let stagedURL = item.stagedURL {
                    // best-effort: staged restore bytes are disposable after preparation exits
                    try? FileManager.default.removeItem(at: stagedURL)
                }
            }
        }

        for item in prepared {
            if let stagedURL = item.stagedURL {
                try publish(stagedURL, to: item.destinationURL)
            } else if FileManager.default.fileExists(atPath: item.destinationURL.path) {
                try FileManager.default.removeItem(at: item.destinationURL)
            }
        }
    }

    private static func prepare<Failure: Error>(
        entries: [TransactionBackupRestoreEntry],
        backupDirectory: URL,
        destinationURL: (String) throws -> URL,
        failure: (String) -> Failure
    ) throws -> [PreparedRestore] {
        var prepared: [PreparedRestore] = []
        prepared.reserveCapacity(entries.count)
        do {
            for entry in entries {
                let destination = try destinationURL(entry.path)
                guard entry.existed else {
                    guard entry.backupFile == nil, entry.originalSHA256 == nil else {
                        throw failure("unexpected backup metadata for '\(entry.path)'")
                    }
                    prepared.append(PreparedRestore(destinationURL: destination, stagedURL: nil))
                    continue
                }

                guard let backupFile = entry.backupFile else {
                    throw failure("missing backup metadata for '\(entry.path)'")
                }
                guard let expectedSHA256 = entry.originalSHA256,
                      SHA256Digest.isCanonicalHexDigest(expectedSHA256) else {
                    throw failure("missing or invalid backup hash for '\(entry.path)'")
                }
                let backupURL = try validatedBackupURL(
                    named: backupFile,
                    for: entry.path,
                    in: backupDirectory,
                    failure: failure
                )
                let stagedURL = try stage(backupURL, for: destination)
                let actualSHA256 = try SHA256Digest.hexDigest(contentsOf: stagedURL)
                guard actualSHA256 == expectedSHA256 else {
                    // best-effort: preserve the hash-mismatch failure over staging cleanup
                    try? FileManager.default.removeItem(at: stagedURL)
                    throw failure("backup hash mismatch for '\(entry.path)'")
                }
                if let permissions = entry.permissions {
                    try FileManager.default.setAttributes(
                        [.posixPermissions: permissions],
                        ofItemAtPath: stagedURL.path
                    )
                }
                prepared.append(
                    PreparedRestore(destinationURL: destination, stagedURL: stagedURL)
                )
            }
        } catch {
            for item in prepared {
                if let stagedURL = item.stagedURL {
                    // best-effort: preserve the restore failure over staging cleanup
                    try? FileManager.default.removeItem(at: stagedURL)
                }
            }
            throw error
        }
        return prepared
    }

    private static func validatedBackupURL<Failure: Error>(
        named name: String,
        for path: String,
        in directory: URL,
        failure: (String) -> Failure
    ) throws -> URL {
        guard TransformationIdentifier.isValid(name) else {
            throw failure("unsafe backup file '\(name)' for '\(path)'")
        }
        let canonicalDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
        let candidate = directory.appendingPathComponent(name).standardizedFileURL
        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.deletingLastPathComponent() == canonicalDirectory else {
            throw failure("unsafe backup file '\(name)' for '\(path)'")
        }
        let values = try candidate.resourceValues(forKeys: [
            .isRegularFileKey,
            .isSymbolicLinkKey
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw failure("backup file '\(name)' for '\(path)' is not a regular file")
        }
        return candidate
    }

    private static func stage(_ backupURL: URL, for destinationURL: URL) throws -> URL {
        let directory = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stagedURL = directory.appendingPathComponent(
            ".swiftassist-restore-\(UUID().uuidString)",
            isDirectory: false
        )
        try FileManager.default.copyItem(at: backupURL, to: stagedURL)
        return stagedURL
    }

    private static func publish(_ stagedURL: URL, to destinationURL: URL) throws {
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            _ = try FileManager.default.replaceItemAt(
                destinationURL,
                withItemAt: stagedURL,
                backupItemName: nil,
                options: .usingNewMetadataOnly
            )
        } else {
            try FileManager.default.moveItem(at: stagedURL, to: destinationURL)
        }
    }
}

private struct PreparedRestore {
    let destinationURL: URL
    let stagedURL: URL?
}
