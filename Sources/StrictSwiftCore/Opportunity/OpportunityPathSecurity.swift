import Foundation

enum OpportunityPathSecurity {
    static func requireConfinement(of url: URL, projectRoot: URL) throws {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let lexical = url.standardizedFileURL
        guard isContained(lexical, in: root) else {
            throw OpportunityDocumentError.unsafePath(lexical.path)
        }
        let resolved = lexical.resolvingSymlinksInPath().standardizedFileURL
        guard isContained(resolved, in: root) else {
            throw OpportunityDocumentError.unsafePath(lexical.path)
        }
    }

    static func ensureDirectory(_ directory: URL, projectRoot: URL) throws {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let target = directory.standardizedFileURL
        guard target.path == root.path || target.path.hasPrefix(root.path + "/") else {
            throw OpportunityDocumentError.unsafePath(target.path)
        }
        let relative = WorkspaceLoader.relativePath(target, from: root)
        var current = root
        for component in relative.split(separator: "/").map(String.init) {
            current.appendPathComponent(component, isDirectory: true)
            if FileManager.default.fileExists(atPath: current.path) {
                let values: URLResourceValues
                do {
                    values = try current.resourceValues(
                        forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
                    )
                } catch {
                    throw OpportunityDocumentError.unsafePath(current.path)
                }
                guard values.isDirectory == true, values.isSymbolicLink != true else {
                    throw OpportunityDocumentError.unsafePath(current.path)
                }
            } else {
                do {
                    try FileManager.default.createDirectory(
                        at: current,
                        withIntermediateDirectories: false
                    )
                } catch {
                    throw OpportunityDocumentError.unsafePath(current.path)
                }
            }
        }
    }

    static func requireRegularNonSymlink(_ url: URL) throws {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            )
        } catch {
            throw OpportunityDocumentError.unsafePath(url.path)
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw OpportunityDocumentError.unsafePath(url.path)
        }
    }

    static func writeImmutableData(_ data: Data, to url: URL, projectRoot: URL) throws {
        try ensureDirectory(url.deletingLastPathComponent(), projectRoot: projectRoot)
        if FileManager.default.fileExists(atPath: url.path) {
            try requireRegularNonSymlink(url)
            guard try FileContentVerifier.contentsOfFile(at: url, equalTo: data) else {
                throw OpportunityDocumentError.ledgerConflict(
                    "immutable artifact already exists with different bytes"
                )
            }
            return
        }
        let staging = url.deletingLastPathComponent().appendingPathComponent(
            ".\(url.lastPathComponent).\(UUID().uuidString).staging"
        )
        defer {
            // best-effort: the unique staging inode is never an admitted artifact
            try? FileManager.default.removeItem(at: staging)
        }
        try data.write(to: staging, options: .atomic)
        do {
            try FileManager.default.linkItem(at: staging, to: url)
        } catch CocoaError.fileWriteFileExists {
            try requireRegularNonSymlink(url)
            guard try FileContentVerifier.contentsOfFile(at: url, equalTo: data) else {
                throw OpportunityDocumentError.ledgerConflict(
                    "immutable artifact already exists with different bytes"
                )
            }
        }
    }

    private static func isContained(_ url: URL, in root: URL) -> Bool {
        url.path == root.path || url.path.hasPrefix(root.path + "/")
    }
}
