import Foundation
import SwiftParser
import SwiftSyntax

/// Represents a suppression directive parsed from source comments
public struct Suppression: Sendable {
    public enum Kind: Sendable {
        /// Suppress the next line
        case nextLine
        /// Suppress the same line (inline comment)
        case sameLine
        /// Begin a suppression region
        case regionStart
        /// End a suppression region
        case regionEnd
        /// Suppress the entire file
        case file
    }
    
    public let kind: Kind
    public let ruleIds: Set<String>  // Empty or ["all"] means all rules
    public let line: Int
    public let reason: String?  // Optional reason after the rule IDs
    
    /// Check if this suppression applies to a given rule
    public func suppresses(ruleId: String) -> Bool {
        if ruleIds.isEmpty || ruleIds.contains("all") {
            return true
        }
        return ruleIds.contains(ruleId)
    }
}

/// Parses suppression comments from source code
///
/// Supported syntax:
/// - `// strictswift:ignore <rule-id>` - Ignore next line
/// - `// strictswift:ignore <rule-id> -- reason` - With optional reason
/// - `// strictswift:ignore rule1, rule2` - Multiple rules
/// - `// strictswift:ignore all` - All rules
/// - `// strictswift:ignore-start <rule-id>` - Begin region
/// - `// strictswift:ignore-end` - End region
/// - `// strictswift:ignore-file <rule-id>` - Entire file
///
/// Only `ignore` may be inline: `let x = foo // strictswift:ignore force-unwrap`.
/// File and region directives must occupy a standalone line comment.
public struct SuppressionParser: Sendable {
    
    /// Parse all suppressions from source code
    public static func parse(source: String) -> [Suppression] {
        let tree = Parser.parse(source: source)
        let converter = SourceLocationConverter(fileName: "<suppression-source>", tree: tree)
        return parse(tree: tree, source: source, converter: converter)
    }

    /// Reuses the canonical syntax tree when called from `SourceFile` so text in
    /// literals and block comments can never masquerade as a line directive.
    static func parse(
        tree: SourceFileSyntax,
        source: String,
        converter: SourceLocationConverter
    ) -> [Suppression] {
        let sourceBytes = Array(source.utf8)
        var suppressions: [Suppression] = []

        for token in tree.tokens(viewMode: .sourceAccurate) {
            collect(
                token.leadingTrivia,
                startingAt: token.position,
                sourceBytes: sourceBytes,
                converter: converter,
                into: &suppressions
            )
            collect(
                token.trailingTrivia,
                startingAt: token.endPositionBeforeTrailingTrivia,
                sourceBytes: sourceBytes,
                converter: converter,
                into: &suppressions
            )
        }

        return suppressions
    }

    private static func collect(
        _ trivia: Trivia,
        startingAt start: AbsolutePosition,
        sourceBytes: [UInt8],
        converter: SourceLocationConverter,
        into suppressions: inout [Suppression]
    ) {
        var pieceStart = start
        for piece in trivia {
            if case .lineComment(let text) = piece,
               let suppression = parseLineComment(
                   text,
                   at: pieceStart,
                   sourceBytes: sourceBytes,
                   converter: converter
               ) {
                suppressions.append(suppression)
            }
            pieceStart = pieceStart.advanced(by: piece.sourceLength.utf8Length)
        }
    }

    private static func parseLineComment(
        _ text: String,
        at position: AbsolutePosition,
        sourceBytes: [UInt8],
        converter: SourceLocationConverter
    ) -> Suppression? {
        guard text.hasPrefix("//") else { return nil }
        let comment = text.dropFirst(2).trimmingCharacters(in: .whitespaces)
        guard comment.hasPrefix("strictswift:") else { return nil }

        let directive = comment.dropFirst("strictswift:".count)
        let lineNumber = converter.location(for: position).line
        let isInline = hasCodeBeforeComment(
            in: sourceBytes,
            commentOffset: position.utf8Offset
        )

        if let rest = content(after: "ignore-start", in: directive) {
            guard !isInline,
                  let (ruleIds, reason) = parseRuleIdsAndReason(rest) else {
                return nil
            }
            return Suppression(kind: .regionStart, ruleIds: ruleIds, line: lineNumber, reason: reason)
        }

        if let rest = content(after: "ignore-end", in: directive) {
            guard !isInline, rest.isEmpty else { return nil }
            return Suppression(kind: .regionEnd, ruleIds: [], line: lineNumber, reason: nil)
        }

        if let rest = content(after: "ignore-file", in: directive) {
            guard !isInline,
                  let (ruleIds, reason) = parseRuleIdsAndReason(rest) else {
                return nil
            }
            return Suppression(kind: .file, ruleIds: ruleIds, line: lineNumber, reason: reason)
        }

        if let rest = content(after: "ignore", in: directive) {
            guard let (ruleIds, reason) = parseRuleIdsAndReason(rest) else {
                return nil
            }
            let kind: Suppression.Kind = isInline ? .sameLine : .nextLine
            return Suppression(kind: kind, ruleIds: ruleIds, line: lineNumber, reason: reason)
        }

        return nil
    }

    private static func content(
        after keyword: String,
        in directive: Substring
    ) -> String? {
        guard directive.hasPrefix(keyword) else { return nil }
        let boundary = directive.index(directive.startIndex, offsetBy: keyword.count)
        guard boundary == directive.endIndex || directive[boundary].isWhitespace else {
            return nil
        }
        return directive[boundary...].trimmingCharacters(in: .whitespaces)
    }

    private static func hasCodeBeforeComment(
        in sourceBytes: [UInt8],
        commentOffset: Int
    ) -> Bool {
        let end = min(max(commentOffset, 0), sourceBytes.count)
        var start = end
        while start > 0 {
            let byte = sourceBytes[start - 1]
            if byte == 0x0A || byte == 0x0D { break }
            start -= 1
        }
        let prefix = String(decoding: sourceBytes[start..<end], as: UTF8.self)
        return !prefix.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Parse rule IDs and optional reason from directive content
    /// Format: "rule1, rule2 -- optional reason"
    private static func parseRuleIdsAndReason(_ content: String) -> (Set<String>, String?)? {
        let separator = content.range(of: "--")
        let rulesPart = String(content[..<(separator?.lowerBound ?? content.endIndex)])
            .trimmingCharacters(in: .whitespaces)
        let reason = separator.map {
            content[$0.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        
        if rulesPart.isEmpty {
            return (["all"], reason)
        }
        
        let ruleIds = rulesPart
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard !ruleIds.isEmpty else { return nil }
        return (Set(ruleIds), reason)
    }
}

/// Tracks active suppressions and determines if a violation should be suppressed
public final class SuppressionTracker: Sendable {
    private let suppressions: [Suppression]
    private let fileLevelSuppressions: Set<String>  // Rule IDs suppressed for entire file
    private let regionSuppressions: [(startLine: Int, endLine: Int, ruleIds: Set<String>)]
    private let lineSuppressions: [Int: Set<String>]  // Line -> suppressed rule IDs

    /// Number of directives parsed with the source file's canonical syntax pass.
    public var directiveCount: Int { suppressions.count }
    
    public convenience init(source: String) {
        self.init(suppressions: SuppressionParser.parse(source: source))
    }

    convenience init(
        source: String,
        tree: SourceFileSyntax,
        converter: SourceLocationConverter
    ) {
        self.init(
            suppressions: SuppressionParser.parse(
                tree: tree,
                source: source,
                converter: converter
            )
        )
    }

    private init(suppressions parsed: [Suppression]) {
        self.suppressions = parsed
        self.fileLevelSuppressions = Self.fileLevelSuppressions(from: parsed)
        self.regionSuppressions = Self.regionSuppressions(from: parsed)
        self.lineSuppressions = Self.lineSuppressions(from: parsed)
    }

    private static func fileLevelSuppressions(
        from suppressions: [Suppression]
    ) -> Set<String> {
        var fileLevel = Set<String>()
        for suppression in suppressions where suppression.kind == .file {
            fileLevel.formUnion(normalized(suppression.ruleIds))
        }
        return fileLevel
    }

    private static func regionSuppressions(
        from suppressions: [Suppression]
    ) -> [(startLine: Int, endLine: Int, ruleIds: Set<String>)] {
        var regions: [(startLine: Int, endLine: Int, ruleIds: Set<String>)] = []
        var activeRegions: [(startLine: Int, ruleIds: Set<String>)] = []

        for suppression in suppressions {
            switch suppression.kind {
            case .regionStart:
                activeRegions.append((suppression.line, normalized(suppression.ruleIds)))
            case .regionEnd:
                if let lastRegion = activeRegions.popLast() {
                    regions.append((lastRegion.startLine, suppression.line, lastRegion.ruleIds))
                }
            default:
                break
            }
        }

        for region in activeRegions {
            regions.append((region.startLine, Int.max, region.ruleIds))
        }

        return regions
    }

    private static func lineSuppressions(
        from suppressions: [Suppression]
    ) -> [Int: Set<String>] {
        var lines: [Int: Set<String>] = [:]
        for suppression in suppressions {
            let targetLine: Int
            switch suppression.kind {
            case .nextLine:
                targetLine = suppression.line + 1
            case .sameLine:
                targetLine = suppression.line
            default:
                continue
            }
            lines[targetLine, default: []].formUnion(normalized(suppression.ruleIds))
        }
        return lines
    }

    private static func normalized(_ ruleIds: Set<String>) -> Set<String> {
        ruleIds.isEmpty || ruleIds.contains("all") ? ["all"] : ruleIds
    }
    
    /// Check if a violation at the given line should be suppressed
    public func isSuppressed(ruleId: String, line: Int) -> Bool {
        // Check file-level suppressions
        if fileLevelSuppressions.contains("all") || fileLevelSuppressions.contains(ruleId) {
            return true
        }
        
        // Check line-level suppressions
        if let lineSuppression = lineSuppressions[line] {
            if lineSuppression.contains("all") || lineSuppression.contains(ruleId) {
                return true
            }
        }
        
        // Check region suppressions
        for region in regionSuppressions {
            if line >= region.startLine && line <= region.endLine {
                if region.ruleIds.isEmpty || region.ruleIds.contains("all") || region.ruleIds.contains(ruleId) {
                    return true
                }
            }
        }
        
        return false
    }
}
