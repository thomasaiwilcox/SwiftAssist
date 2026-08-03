import Foundation
import SwiftSyntax

/// Source-accurate facts extracted from the `SourceFile` tree that the normal
/// analysis pipeline already parsed. Recomposition deliberately does not
/// invoke the parser a second time while planning.
struct SourceDocumentInventory: Sendable {
    enum ItemKind: Sendable, Equatable {
        case importDeclaration
        case nominalDeclaration(name: String)
        case extensionDeclaration(ExtensionFacts)
        case conditionalCompilation
        case operatorDeclaration
        case precedenceGroupDeclaration
        case macroDeclaration
        case otherDeclaration
        case other
    }

    struct ExtensionFacts: Sendable, Equatable {
        let owner: String
        let hasConformance: Bool
        let hasGenericWhereClause: Bool
        let hasConditionalCompilation: Bool
    }

    struct Item: Sendable {
        let kind: ItemKind
        let range: RecompositionSourceRange
        let coreRange: RecompositionSourceRange
        /// Exact source bytes represented by this top-level syntax item,
        /// including its trivia.
        let source: String
        /// The declaration without leading/trailing trivia. Used only for
        /// fingerprints; rendering always uses `source`.
        let coreSource: String
    }

    struct ImportFact: Sendable, Hashable {
        let source: String
        let conditionalContext: Bool
        let comments: [String]
    }

    private struct ExtractedDocument {
        var items: [Item] = []
        var imports: [ImportFact] = []
        var nominalNames = Set<String>()
        var protocolNames = Set<String>()
        var declaredNames = Set<String>()
        var containsConditionalCompilation = false
        var containsMacro = false
    }

    private struct LegalHeaderAccumulator {
        var fragments: [String] = []
        var hasLegalMarker = false
        var hasComment = false
        var lineBreaksSinceComment = 0

        mutating func consume(_ piece: TriviaPiece) -> Bool {
            switch piece {
            case .lineComment(let value), .blockComment(let value),
                 .docLineComment(let value), .docBlockComment(let value):
                fragments.append(value)
                hasComment = true
                lineBreaksSinceComment = 0
                let lower = value.lowercased()
                if lower.contains("copyright") || lower.contains("license") ||
                    lower.contains("spdx-") {
                    hasLegalMarker = true
                }
                return true
            case .spaces(let count):
                return appendWhitespace(" ", count: count)
            case .tabs(let count):
                return appendWhitespace("\t", count: count)
            case .formfeeds(let count):
                return appendWhitespace("\u{c}", count: count)
            case .verticalTabs(let count):
                return appendWhitespace("\u{b}", count: count)
            case .newlines(let count):
                return appendLineBreak("\n", count: count)
            case .carriageReturns(let count):
                return appendLineBreak("\r", count: count)
            case .carriageReturnLineFeeds(let count):
                return appendLineBreak("\r\n", count: count)
            case .backslashes, .pounds, .unexpectedText:
                return false
            }
        }

        var header: String? {
            guard hasLegalMarker else { return nil }
            return fragments.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private mutating func appendWhitespace(_ unit: String, count: Int) -> Bool {
            fragments.append(String(repeating: unit, count: count))
            return true
        }

        private mutating func appendLineBreak(_ unit: String, count: Int) -> Bool {
            guard !hasComment || lineBreaksSinceComment + count < 2 else {
                return false
            }
            fragments.append(String(repeating: unit, count: count))
            lineBreaksSinceComment += count
            return true
        }
    }

    let sourceFile: SourceFile
    let relativePath: String
    let source: String
    let lineCount: Int
    let items: [Item]
    /// Exact bytes owned by the EOF token rather than a top-level item.
    let eofContent: String
    let imports: [ImportFact]
    let legalHeader: String?
    let hasGeneratedBoundary: Bool
    let hasPlatformCompilation: Bool
    let hasSourceLocationLiteral: Bool
    let hasMacroBoundary: Bool
    let privateSymbolKeys: Set<String>
    let topLevelNominalNames: Set<String>
    let topLevelProtocolNames: Set<String>
    let topLevelDeclaredNames: Set<String>

    var extensionFacts: [ExtensionFacts] {
        items.compactMap {
            if case .extensionDeclaration(let facts) = $0.kind {
                return facts
            }
            return nil
        }
    }

    var movableItems: [Item] {
        items.filter {
            switch $0.kind {
            case .importDeclaration:
                return false
            default:
                return true
            }
        }
    }

    init(sourceFile: SourceFile, projectRoot: URL) {
        self.sourceFile = sourceFile
        self.relativePath = Self.relativePath(of: sourceFile.url, from: projectRoot)
        let source = sourceFile.source()
        self.source = source
        self.lineCount = Self.lineCount(in: source)

        let extracted = Self.extractDocument(from: sourceFile, source: source)
        self.items = extracted.items
        let consumedEnd = extracted.items.last?.range.endUTF8Offset ?? 0
        self.eofContent = Self.substring(
            source,
            start: consumedEnd,
            end: source.utf8.count
        )
        self.imports = extracted.imports
        self.topLevelNominalNames = extracted.nominalNames
        self.topLevelProtocolNames = extracted.protocolNames
        self.topLevelDeclaredNames = extracted.declaredNames
        self.hasGeneratedBoundary = Self.containsGeneratedBoundary(source)
        self.hasPlatformCompilation = extracted.containsConditionalCompilation ||
            Self.containsPlatformCompilation(source)
        self.hasSourceLocationLiteral = Self.containsSourceLocationLiteral(sourceFile.tree)
        self.hasMacroBoundary = extracted.containsMacro || source.contains("#externalMacro")
        self.legalHeader = Self.legalHeader(in: sourceFile.tree)
        self.privateSymbolKeys = Set(
            sourceFile.symbols
                .filter { $0.accessibility == .private || $0.accessibility == .fileprivate }
                .map { "\($0.qualifiedName)|\($0.kind.rawValue)" }
        )
    }

    private static func lineCount(in source: String) -> Int {
        source.utf8.reduce(into: 1) { count, byte in
            if byte == 0x0A {
                count += 1
            }
        }
    }

    private static func extractDocument(
        from sourceFile: SourceFile,
        source: String
    ) -> ExtractedDocument {
        var extracted = ExtractedDocument()
        extracted.items.reserveCapacity(sourceFile.tree.statements.count)
        for statement in sourceFile.tree.statements {
            let item = makeItem(
                from: statement,
                sourceFile: sourceFile,
                source: source,
                extracted: &extracted
            )
            extracted.items.append(item)
        }
        return extracted
    }

    private static func makeItem(
        from statement: CodeBlockItemSyntax,
        sourceFile: SourceFile,
        source: String,
        extracted: inout ExtractedDocument
    ) -> Item {
        let syntax = Syntax(statement)
        let start = syntax.position.utf8Offset
        let end = syntax.endPosition.utf8Offset
        let coreStart = syntax.positionAfterSkippingLeadingTrivia.utf8Offset
        let coreEnd = syntax.endPositionBeforeTrailingTrivia.utf8Offset
        return Item(
            kind: classify(statement, extracted: &extracted),
            range: sourceRange(
                start: start,
                end: end,
                sourceFile: sourceFile
            ),
            coreRange: sourceRange(
                start: coreStart,
                end: coreEnd,
                sourceFile: sourceFile
            ),
            source: substring(source, start: start, end: end),
            coreSource: substring(source, start: coreStart, end: coreEnd)
        )
    }

    private static func sourceRange(
        start: Int,
        end: Int,
        sourceFile: SourceFile
    ) -> RecompositionSourceRange {
        let startLocation = sourceFile.location(
            for: AbsolutePosition(utf8Offset: start)
        )
        let endLocation = sourceFile.location(
            for: AbsolutePosition(utf8Offset: end)
        )
        return RecompositionSourceRange(
            startUTF8Offset: start,
            endUTF8Offset: end,
            startLine: startLocation.line,
            endLine: endLocation.line
        )
    }

    private static func classify(
        _ statement: CodeBlockItemSyntax,
        extracted: inout ExtractedDocument
    ) -> ItemKind {
        if let declaration = statement.item.as(ImportDeclSyntax.self) {
            extracted.imports.append(
                ImportFact(
                    source: declaration.trimmedDescription,
                    conditionalContext: false,
                    comments: comments(
                        in: declaration.leadingTrivia,
                        declaration.trailingTrivia
                    )
                )
            )
            return .importDeclaration
        }
        if let declaration = statement.item.as(ExtensionDeclSyntax.self) {
            return .extensionDeclaration(
                ExtensionFacts(
                    owner: declaration.extendedType.trimmedDescription,
                    hasConformance: declaration.inheritanceClause != nil,
                    hasGenericWhereClause: declaration.genericWhereClause != nil,
                    hasConditionalCompilation: declaration.memberBlock.description
                        .contains("#if")
                )
            )
        }
        if let nominal = nominalDeclaration(in: statement) {
            extracted.nominalNames.insert(nominal.name)
            extracted.declaredNames.insert(nominal.name)
            if nominal.isProtocol {
                extracted.protocolNames.insert(nominal.name)
            }
            return .nominalDeclaration(name: nominal.name)
        }
        return classifyOther(statement, extracted: &extracted)
    }

    private static func nominalDeclaration(
        in statement: CodeBlockItemSyntax
    ) -> (name: String, isProtocol: Bool)? {
        if let declaration = statement.item.as(ClassDeclSyntax.self) {
            return (declaration.name.text, false)
        }
        if let declaration = statement.item.as(StructDeclSyntax.self) {
            return (declaration.name.text, false)
        }
        if let declaration = statement.item.as(EnumDeclSyntax.self) {
            return (declaration.name.text, false)
        }
        if let declaration = statement.item.as(ActorDeclSyntax.self) {
            return (declaration.name.text, false)
        }
        if let declaration = statement.item.as(ProtocolDeclSyntax.self) {
            return (declaration.name.text, true)
        }
        return nil
    }

    private static func classifyOther(
        _ statement: CodeBlockItemSyntax,
        extracted: inout ExtractedDocument
    ) -> ItemKind {
        if statement.item.as(IfConfigDeclSyntax.self) != nil {
            extracted.containsConditionalCompilation = true
            return .conditionalCompilation
        }
        if statement.item.as(OperatorDeclSyntax.self) != nil {
            return .operatorDeclaration
        }
        if statement.item.as(PrecedenceGroupDeclSyntax.self) != nil {
            return .precedenceGroupDeclaration
        }
        if statement.item.as(MacroDeclSyntax.self) != nil {
            extracted.containsMacro = true
            return .macroDeclaration
        }
        if let declaration = statement.item.as(VariableDeclSyntax.self) {
            recordVariableNames(declaration, in: &extracted)
            return .otherDeclaration
        }
        if let declaration = statement.item.as(FunctionDeclSyntax.self) {
            extracted.declaredNames.insert(declaration.name.text)
            return .otherDeclaration
        }
        if let declaration = statement.item.as(TypeAliasDeclSyntax.self) {
            extracted.declaredNames.insert(declaration.name.text)
            return .otherDeclaration
        }
        if statement.item.is(DeclSyntax.self) {
            return .otherDeclaration
        }
        return .other
    }

    private static func recordVariableNames(
        _ declaration: VariableDeclSyntax,
        in extracted: inout ExtractedDocument
    ) {
        for binding in declaration.bindings {
            if let pattern = binding.pattern.as(IdentifierPatternSyntax.self) {
                extracted.declaredNames.insert(pattern.identifier.text)
            }
        }
    }
    private static func relativePath(of url: URL, from projectRoot: URL) -> String {
        let root = projectRoot.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(root + "/") else { return path }
        return String(path.dropFirst(root.count + 1))
    }

    private static func substring(_ source: String, start: Int, end: Int) -> String {
        guard start >= 0, end >= start, end <= source.utf8.count else { return "" }
        let utf8 = source.utf8
        let startIndex = utf8.index(utf8.startIndex, offsetBy: start)
        let endIndex = utf8.index(startIndex, offsetBy: end - start)
        return String(decoding: utf8[startIndex..<endIndex], as: UTF8.self)
    }

    private static func comments(in trivia: Trivia...) -> [String] {
        trivia.flatMap { pieces in
            pieces.compactMap { piece -> String? in
                switch piece {
                case .lineComment(let value), .blockComment(let value),
                     .docLineComment(let value), .docBlockComment(let value):
                    return value
                default:
                    return nil
                }
            }
        }
    }

    private static func legalHeader(in tree: SourceFileSyntax) -> String? {
        guard let token = tree.firstToken(viewMode: .sourceAccurate) else {
            return nil
        }
        var accumulator = LegalHeaderAccumulator()
        for piece in token.leadingTrivia {
            guard accumulator.consume(piece) else {
                break
            }
        }
        return accumulator.header
    }
    private static func containsGeneratedBoundary(_ source: String) -> Bool {
        let lower = source.lowercased()
        return lower.contains("generated file") ||
            lower.contains("do not edit") ||
            lower.contains("@generated") ||
            lower.contains("sourcery:")
    }

    private static func containsPlatformCompilation(_ source: String) -> Bool {
        let platformTokens = [
            "os(", "arch(", "targetEnvironment(", "canImport(", "swift("
        ]
        guard source.contains("#if") || source.contains("#elseif") else { return false }
        return platformTokens.contains { source.contains($0) }
    }

    private static func containsSourceLocationLiteral(_ tree: SourceFileSyntax) -> Bool {
        let completeSpellings: Set<String> = [
            "#file", "#fileID", "#filePath", "#line", "#sourceLocation",
        ]
        let namesAfterPound: Set<String> = [
            "file", "fileID", "filePath", "line", "sourceLocation",
        ]
        var previousWasPound = false
        for token in tree.tokens(viewMode: .sourceAccurate) {
            if case .stringSegment = token.tokenKind {
                previousWasPound = false
                continue
            }
            if completeSpellings.contains(token.text) ||
                (previousWasPound && namesAfterPound.contains(token.text)) {
                return true
            }
            previousWasPound = token.text == "#"
        }
        return false
    }
}
