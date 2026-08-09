import Foundation
import SwiftSyntax

struct SafetyRationale: Equatable, Sendable {
    let text: String
    let kind: String
}

enum SafetyRationaleDetector {
    private static let rationalePhrases = [
        "safe because", "invariant", "guaranteed non-nil",
        "guaranteed to be non-nil", "cannot be nil", "can't be nil",
        "cannot fail", "can't fail", "non-nil", "nonnull", "non-empty",
        "nonempty", "never nil", "never empty", "nil iff",
        "if and only if", "checked above", "checked for", "check above", "nil check",
        "guard above", "established by guard", "established via guard",
        "previous line established", "precondition", "impossible",
        "unreachable",
    ]

    static func rationale<T: SyntaxProtocol>(
        before node: T,
        in sourceFile: SourceFile
    ) -> SafetyRationale? {
        let lines = sourceFile.source().split(
            separator: "\n",
            omittingEmptySubsequences: false
        )
        var candidateLines = [sourceFile.location(of: node).line]
        var ancestor = Syntax(node).parent
        while let current = ancestor {
            if current.is(CodeBlockItemSyntax.self) {
                candidateLines.append(sourceFile.location(of: current).line)
                break
            }
            ancestor = current.parent
        }

        for line in candidateLines where line > 0 {
            if let rationale = rationale(beforeLine: line, lines: lines) {
                return rationale
            }
        }
        return nil
    }

    private static func rationale(
        beforeLine line: Int,
        lines: [Substring]
    ) -> SafetyRationale? {
        var index = line - 2
        guard index >= 0, index < lines.count else { return nil }

        var comments: [String] = []
        while index >= 0 {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("//") else { break }
            var comment = String(line.dropFirst(2))
            if comment.hasPrefix("/") || comment.hasPrefix("!") {
                comment.removeFirst()
            }
            comments.append(comment.trimmingCharacters(in: .whitespaces))
            index -= 1
        }

        let meaningful = comments.reversed().filter { comment in
            guard !comment.isEmpty else { return false }
            let lowercased = comment.lowercased()
            return !lowercased.hasPrefix("swift-format-ignore") &&
                !lowercased.hasPrefix("swiftlint:") &&
                !lowercased.hasPrefix("strictswift:") &&
                !lowercased.hasPrefix("mark:")
        }
        guard !meaningful.isEmpty else { return nil }

        let rationale = meaningful.joined(separator: " ")
        if let marker = rationale.range(of: "SAFETY:", options: .caseInsensitive) {
            let explanation = rationale[marker.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !explanation.isEmpty else { return nil }
            return SafetyRationale(text: rationale, kind: "safety-marker")
        }

        let normalized = rationale.lowercased()
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "_", with: "")
        let hasKnownRationale = rationalePhrases.contains(where: normalized.contains)
        let hasGuaranteedSuccess = normalized.contains("guaranteed to ") &&
            (normalized.contains(" successfully") ||
                normalized.contains(" without failing") ||
                normalized.contains(" without failure"))
        let hasCausalExplanation = normalized.contains(" due to ") ||
            ((normalized.contains(" because ") ||
                normalized.contains(", so ") ||
                normalized.contains(" therefore ")) &&
                ["safe", "not nil", "non-nil", "never", "!=", "cannot", "can't"]
                .contains(where: normalized.contains))
        guard hasKnownRationale || hasGuaranteedSuccess || hasCausalExplanation else {
            return nil
        }
        return SafetyRationale(text: rationale, kind: "invariant-rationale")
    }
}
