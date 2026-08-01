import Foundation

enum RecompositionRenderResult {
    case success(String)
    case failure(String)
}

enum RecompositionRenderer {
    static func hasUnsupportedImportComments(
        in inventory: SourceDocumentInventory,
        owner: String,
        layoutPolicy: LayoutCommentPolicy
    ) -> Bool {
        inventory.imports.flatMap(\.comments).contains { comment in
            if inventory.legalHeader?.contains(comment) == true {
                return false
            }
            return layoutPolicy != .recognizedOnly ||
                !isRecognizedLayoutLine(comment, owner: owner)
        }
    }

    static func render(
        candidate: RecompositionCandidate,
        destination: SourceDocumentInventory?,
        layoutPolicy: LayoutCommentPolicy
    ) -> RecompositionRenderResult {
        let members = candidate.inventories.sorted { $0.relativePath < $1.relativePath }
        let imports = stableImports(from: members)
        var output: String

        if let destination {
            output = insertingMissingImports(imports, into: destination)
            if destination.legalHeader == nil,
               let legalHeader = members.compactMap(\.legalHeader).first {
                output = insertingLegalHeader(legalHeader, into: output)
            }
        } else {
            let headers = members.compactMap(\.legalHeader)
            var components: [String] = []
            if let header = headers.first {
                components.append(header)
            }
            if !imports.isEmpty {
                components.append(imports.joined(separator: "\n"))
            }
            output = components.joined(separator: "\n\n")
        }

        let moveSources = members.filter {
            $0.relativePath != destination?.relativePath
        }
        for inventory in moveSources {
            let movableItems = inventory.movableItems
            for (index, item) in movableItems.enumerated() {
                let source = index == movableItems.count - 1
                    ? item.source + inventory.eofContent
                    : item.source
                var block = normalizeOuterBlankLines(source)
                if let legalHeader = inventory.legalHeader {
                    block = removingLegalHeader(legalHeader, from: block)
                }
                switch layoutPolicy {
                case .recognizedOnly:
                    block = removingRecognizedLayoutProse(block, owner: candidate.owner)
                case .preserve:
                    break
                case .review:
                    if containsRecognizedLayoutProse(block, owner: candidate.owner) {
                        return .failure(
                            "Recognized layout comments require review under the configured comment policy."
                        )
                    }
                }
                guard !block.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }
                output = appendTopLevelBlock(block, to: output)
            }
        }

        if !output.hasSuffix("\n") {
            output.append("\n")
        }
        return .success(output)
    }

    private static func stableImports(
        from inventories: [SourceDocumentInventory]
    ) -> [String] {
        var observed = Set<String>()
        var result: [String] = []
        for inventory in inventories.sorted(by: { $0.relativePath < $1.relativePath }) {
            for importFact in inventory.imports where !importFact.conditionalContext {
                if observed.insert(importFact.source).inserted {
                    result.append(importFact.source)
                }
            }
        }
        return result
    }

    private static func insertingLegalHeader(_ header: String, into source: String) -> String {
        guard source.hasPrefix("#!"),
              let lineEnd = source.firstIndex(of: "\n") else {
            return header + "\n\n" + source
        }
        let insertion = source.index(after: lineEnd)
        return String(source[..<insertion]) + header + "\n\n" + source[insertion...]
    }

    private static func insertingMissingImports(
        _ allImports: [String],
        into destination: SourceDocumentInventory
    ) -> String {
        let importItems = destination.items.filter {
            if case .importDeclaration = $0.kind { return true }
            return false
        }
        var observed = Set<String>()
        var duplicateRanges: [RecompositionSourceRange] = []
        for item in importItems {
            if !observed.insert(item.coreSource).inserted {
                duplicateRanges.append(item.coreRange)
            }
        }
        let existing = observed
        let missing = allImports.filter { !existing.contains($0) }
        guard !missing.isEmpty || !duplicateRanges.isEmpty else {
            return destination.source
        }

        let originalInsertionOffset = importItems.last?.range.endUTF8Offset ??
            insertionOffsetAfterLegalHeader(in: destination)
        var bytes = Array(destination.source.utf8)
        for range in duplicateRanges.sorted(by: {
            $0.startUTF8Offset > $1.startUTF8Offset
        }) {
            bytes.removeSubrange(range.startUTF8Offset..<range.endUTF8Offset)
        }
        let removedBeforeInsertion = duplicateRanges.reduce(0) { total, range in
            guard range.startUTF8Offset < originalInsertionOffset else { return total }
            return total + min(
                range.endUTF8Offset,
                originalInsertionOffset
            ) - range.startUTF8Offset
        }
        let insertionOffset = originalInsertionOffset - removedBeforeInsertion
        guard !missing.isEmpty else {
            return String(decoding: bytes, as: UTF8.self)
        }

        var insertion = missing.joined(separator: "\n")
        if insertionOffset > 0 {
            if insertionOffset <= bytes.count, bytes[insertionOffset - 1] != 0x0A {
                insertion = "\n" + insertion
            }
            insertion += insertionOffset < bytes.count && bytes[insertionOffset] == 0x0A
                ? "\n"
                : "\n\n"
        } else {
            insertion += "\n\n"
        }
        bytes.insert(contentsOf: insertion.utf8, at: insertionOffset)
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func insertionOffsetAfterLegalHeader(
        in destination: SourceDocumentInventory
    ) -> Int {
        guard let legalHeader = destination.legalHeader else { return 0 }
        var searchStart = destination.source.startIndex
        var end = searchStart
        for line in legalHeader.split(separator: "\n").map(String.init) {
            guard let range = destination.source.range(
                of: line,
                range: searchStart..<destination.source.endIndex
            ) else {
                return 0
            }
            end = range.upperBound
            searchStart = range.upperBound
        }
        guard let utf8End = end.samePosition(in: destination.source.utf8) else {
            return 0
        }
        var offset = destination.source.utf8.distance(
            from: destination.source.utf8.startIndex,
            to: utf8End
        )
        let bytes = Array(destination.source.utf8)
        while offset < bytes.count,
              bytes[offset] == 0x20 || bytes[offset] == 0x09 ||
                bytes[offset] == 0x0A || bytes[offset] == 0x0D {
            offset += 1
        }
        return offset
    }

    private static func appendTopLevelBlock(_ block: String, to output: String) -> String {
        let base = output.replacingOccurrences(
            of: #"\s+$"#,
            with: "",
            options: .regularExpression
        )
        return base.isEmpty ? block : base + "\n\n" + block
    }

    private static func normalizeOuterBlankLines(_ source: String) -> String {
        var lines = source.split(
            separator: "\n",
            omittingEmptySubsequences: false
        ).map(String.init)
        while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            lines.removeFirst()
        }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }

    private static func containsRecognizedLayoutProse(
        _ source: String,
        owner: String
    ) -> Bool {
        source.split(separator: "\n", omittingEmptySubsequences: false).contains {
            isRecognizedLayoutLine(String($0), owner: owner)
        }
    }

    private static func removingLegalHeader(
        _ legalHeader: String,
        from source: String
    ) -> String {
        guard let range = source.range(of: legalHeader) else {
            return source
        }
        let prefix = source[..<range.lowerBound]
        guard prefix.allSatisfy(\.isWhitespace) else { return source }
        var result = source
        result.removeSubrange(range)
        return normalizeOuterBlankLines(result)
    }

    private static func removingRecognizedLayoutProse(
        _ source: String,
        owner: String
    ) -> String {
        let lines = source.split(
            separator: "\n",
            omittingEmptySubsequences: false
        ).map(String.init)
        var index = 0
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || isRecognizedLayoutLine(lines[index], owner: owner) {
                index += 1
                continue
            }
            break
        }
        return normalizeOuterBlankLines(lines.dropFirst(index).joined(separator: "\n"))
    }

    static func isRecognizedLayoutLine(_ line: String, owner: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("//"), !trimmed.hasPrefix("///") else { return false }
        let prose = trimmed.dropFirst(2)
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
        let ownerName = owner.lowercased()
        let recognizedPhrases = [
            "split from \(ownerName)",
            "\(ownerName) file split",
            "physical file split for \(ownerName)",
            "extensions for \(ownerName) are split",
            "this file contains \(ownerName) extensions",
            "this file contains the \(ownerName) extension"
        ]
        return recognizedPhrases.contains { prose.contains($0) }
    }
}
