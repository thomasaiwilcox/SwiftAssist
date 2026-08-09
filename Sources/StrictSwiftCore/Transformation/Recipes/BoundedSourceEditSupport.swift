import Foundation

struct BoundedSourceInsertion: Sendable {
    let path: String
    let anchor: String
    let insertion: String
    let affectedSymbol: String
}

enum BoundedSourceEditSupport {
    static func plan(
        insertions: [BoundedSourceInsertion],
        snapshot: WorkspaceSnapshot,
        policy: TransformationPolicy
    ) throws -> [TransformationDraftOperation] {
        guard !insertions.isEmpty else {
            throw TransformationError.invalidIntent("at least one bounded insertion is required")
        }
        for insertion in insertions {
            try TransformationPathValidator.validate(insertion.path)
            guard !insertion.anchor.isEmpty, !insertion.insertion.isEmpty else {
                throw TransformationError.invalidIntent("bounded insertion anchors and rendered content must not be empty")
            }
        }
        let files = Dictionary(uniqueKeysWithValues: snapshot.sourceFiles.map {
            (WorkspaceLoader.relativePath($0.url, from: snapshot.projectRoot), $0)
        })
        var operations: [TransformationDraftOperation] = []
        for (path, edits) in Dictionary(grouping: insertions, by: \.path).sorted(by: { $0.key < $1.key }) {
            guard let file = files[path] else {
                throw TransformationError.invalidIntent("declared source site '\(path)' does not exist")
            }
            guard !policy.isProtected(path) else {
                throw TransformationError.invalidIntent("declared source site '\(path)' is protected")
            }
            var source = file.source()
            var changed = false
            for edit in edits {
                let rendered = edit.anchor + edit.insertion
                if source.contains(rendered) { continue }
                let ranges = source.ranges(of: edit.anchor)
                guard ranges.count == 1, let range = ranges.first else {
                    throw TransformationError.invalidIntent(
                        "anchor for '\(edit.affectedSymbol)' must occur exactly once in '\(path)'"
                    )
                }
                source.replaceSubrange(range, with: rendered)
                changed = true
            }
            if changed {
                operations.append(
                    TransformationDraftOperation(
                        kind: .replace,
                        path: path,
                        expectedSHA256: file.contentSHA256,
                        newContent: source,
                        affectedSymbols: edits.map(\.affectedSymbol)
                    )
                )
            }
        }
        return operations
    }

    static func verify(
        insertions: [BoundedSourceInsertion],
        projectRoot: URL,
        checkName: String
    ) throws -> TransformationRecipeVerification {
        let missing = try insertions.filter { insertion in
            let data = try BoundedFileReader.read(
                from: projectRoot.appendingPathComponent(insertion.path),
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
            guard let source = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            return !source.contains(insertion.anchor + insertion.insertion)
        }
        return TransformationRecipeVerification(
            checks: [TransformationCheck(
                name: checkName,
                status: missing.isEmpty ? .passed : .failed,
                detail: missing.isEmpty
                    ? "Every exact declared propagation site contains its bound insertion."
                    : "Missing exact insertions for: \(missing.map(\.affectedSymbol).sorted().joined(separator: ", "))."
            )],
            failed: !missing.isEmpty
        )
    }
}

private extension String {
    func ranges(of needle: String) -> [Swift.Range<String.Index>] {
        var result: [Swift.Range<String.Index>] = []
        var cursor = startIndex
        while cursor < endIndex, let range = range(of: needle, range: cursor..<endIndex) {
            result.append(range)
            cursor = range.upperBound
        }
        return result
    }
}
