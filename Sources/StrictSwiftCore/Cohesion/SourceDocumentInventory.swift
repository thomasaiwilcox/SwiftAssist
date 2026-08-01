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
        self.lineCount = source.utf8.reduce(into: 1) { count, byte in
            if byte == 0x0A { count += 1 }
        }

        var extractedItems: [Item] = []
        var extractedImports: [ImportFact] = []
        var nominalNames = Set<String>()
        var protocolNames = Set<String>()
        var declaredNames = Set<String>()
        var containsConditionalCompilation = false
        var containsMacro = false

        for statement in sourceFile.tree.statements {
            let syntax = Syntax(statement)
            let start = syntax.position.utf8Offset
            let end = syntax.endPosition.utf8Offset
            let startLocation = sourceFile.location(for: syntax.position)
            let endLocation = sourceFile.location(for: syntax.endPosition)
            let range = RecompositionSourceRange(
                startUTF8Offset: start,
                endUTF8Offset: end,
                startLine: startLocation.line,
                endLine: endLocation.line
            )
            let itemSource = Self.substring(source, start: start, end: end)
            let coreStart = syntax.positionAfterSkippingLeadingTrivia.utf8Offset
            let coreEnd = syntax.endPositionBeforeTrailingTrivia.utf8Offset
            let coreStartLocation = sourceFile.location(
                for: syntax.positionAfterSkippingLeadingTrivia
            )
            let coreEndLocation = sourceFile.location(
                for: syntax.endPositionBeforeTrailingTrivia
            )
            let coreRange = RecompositionSourceRange(
                startUTF8Offset: coreStart,
                endUTF8Offset: coreEnd,
                startLine: coreStartLocation.line,
                endLine: coreEndLocation.line
            )
            let coreSource = Self.substring(
                source,
                start: coreStart,
                end: coreEnd
            )

            let kind: ItemKind
            if let declaration = statement.item.as(ImportDeclSyntax.self) {
                let importSource = declaration.trimmedDescription
                extractedImports.append(
                    ImportFact(
                        source: importSource,
                        conditionalContext: false,
                        comments: Self.comments(
                            in: declaration.leadingTrivia,
                            declaration.trailingTrivia
                        )
                    )
                )
                kind = .importDeclaration
            } else if let declaration = statement.item.as(ExtensionDeclSyntax.self) {
                let bodySource = declaration.memberBlock.description
                let facts = ExtensionFacts(
                    owner: declaration.extendedType.trimmedDescription,
                    hasConformance: declaration.inheritanceClause != nil,
                    hasGenericWhereClause: declaration.genericWhereClause != nil,
                    hasConditionalCompilation: bodySource.contains("#if")
                )
                kind = .extensionDeclaration(facts)
            } else if let declaration = statement.item.as(ClassDeclSyntax.self) {
                nominalNames.insert(declaration.name.text)
                declaredNames.insert(declaration.name.text)
                kind = .nominalDeclaration(name: declaration.name.text)
            } else if let declaration = statement.item.as(StructDeclSyntax.self) {
                nominalNames.insert(declaration.name.text)
                declaredNames.insert(declaration.name.text)
                kind = .nominalDeclaration(name: declaration.name.text)
            } else if let declaration = statement.item.as(EnumDeclSyntax.self) {
                nominalNames.insert(declaration.name.text)
                declaredNames.insert(declaration.name.text)
                kind = .nominalDeclaration(name: declaration.name.text)
            } else if let declaration = statement.item.as(ActorDeclSyntax.self) {
                nominalNames.insert(declaration.name.text)
                declaredNames.insert(declaration.name.text)
                kind = .nominalDeclaration(name: declaration.name.text)
            } else if let declaration = statement.item.as(ProtocolDeclSyntax.self) {
                nominalNames.insert(declaration.name.text)
                protocolNames.insert(declaration.name.text)
                declaredNames.insert(declaration.name.text)
                kind = .nominalDeclaration(name: declaration.name.text)
            } else if statement.item.as(IfConfigDeclSyntax.self) != nil {
                containsConditionalCompilation = true
                kind = .conditionalCompilation
            } else if statement.item.as(OperatorDeclSyntax.self) != nil {
                kind = .operatorDeclaration
            } else if statement.item.as(PrecedenceGroupDeclSyntax.self) != nil {
                kind = .precedenceGroupDeclaration
            } else if statement.item.as(MacroDeclSyntax.self) != nil {
                containsMacro = true
                kind = .macroDeclaration
            } else if let declaration = statement.item.as(VariableDeclSyntax.self) {
                for binding in declaration.bindings {
                    if let pattern = binding.pattern.as(IdentifierPatternSyntax.self) {
                        declaredNames.insert(pattern.identifier.text)
                    }
                }
                kind = .otherDeclaration
            } else if let declaration = statement.item.as(FunctionDeclSyntax.self) {
                declaredNames.insert(declaration.name.text)
                kind = .otherDeclaration
            } else if let declaration = statement.item.as(TypeAliasDeclSyntax.self) {
                declaredNames.insert(declaration.name.text)
                kind = .otherDeclaration
            } else {
                kind = statement.item.is(DeclSyntax.self) ? .otherDeclaration : .other
            }

            extractedItems.append(
                Item(
                    kind: kind,
                    range: range,
                    coreRange: coreRange,
                    source: itemSource,
                    coreSource: coreSource
                )
            )
        }

        self.items = extractedItems
        let consumedEnd = extractedItems.last?.range.endUTF8Offset ?? 0
        self.eofContent = Self.substring(
            source,
            start: consumedEnd,
            end: source.utf8.count
        )
        self.imports = extractedImports
        self.topLevelNominalNames = nominalNames
        self.topLevelProtocolNames = protocolNames
        self.topLevelDeclaredNames = declaredNames
        self.hasGeneratedBoundary = Self.containsGeneratedBoundary(source)
        self.hasPlatformCompilation = containsConditionalCompilation ||
            Self.containsPlatformCompilation(source)
        self.hasSourceLocationLiteral = Self.containsSourceLocationLiteral(sourceFile.tree)
        self.hasMacroBoundary = containsMacro || source.contains("#externalMacro")
        self.legalHeader = Self.legalHeader(in: sourceFile.tree)
        self.privateSymbolKeys = Set(
            sourceFile.symbols
                .filter { $0.accessibility == .private || $0.accessibility == .fileprivate }
                .map { "\($0.qualifiedName)|\($0.kind.rawValue)" }
        )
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
        guard let token = tree.firstToken(viewMode: .sourceAccurate) else { return nil }
        var headerFragments: [String] = []
        var hasLegalMarker = false
        var hasComment = false
        var lineBreaksSinceComment = 0
        headerPieces: for piece in token.leadingTrivia {
            switch piece {
            case .lineComment(let value), .blockComment(let value),
                 .docLineComment(let value), .docBlockComment(let value):
                headerFragments.append(value)
                hasComment = true
                lineBreaksSinceComment = 0
                let lower = value.lowercased()
                if lower.contains("copyright") || lower.contains("license") ||
                    lower.contains("spdx-") {
                    hasLegalMarker = true
                }
            case .spaces(let count):
                headerFragments.append(String(repeating: " ", count: count))
            case .tabs(let count):
                headerFragments.append(String(repeating: "\t", count: count))
            case .formfeeds(let count):
                headerFragments.append(String(repeating: "\u{c}", count: count))
            case .verticalTabs(let count):
                headerFragments.append(String(repeating: "\u{b}", count: count))
            case .newlines(let count):
                if hasComment, lineBreaksSinceComment + count >= 2 {
                    break headerPieces
                }
                headerFragments.append(String(repeating: "\n", count: count))
                lineBreaksSinceComment += count
            case .carriageReturns(let count):
                if hasComment, lineBreaksSinceComment + count >= 2 {
                    break headerPieces
                }
                headerFragments.append(String(repeating: "\r", count: count))
                lineBreaksSinceComment += count
            case .carriageReturnLineFeeds(let count):
                if hasComment, lineBreaksSinceComment + count >= 2 {
                    break headerPieces
                }
                headerFragments.append(String(repeating: "\r\n", count: count))
                lineBreaksSinceComment += count
            case .backslashes, .pounds, .unexpectedText:
                break headerPieces
            }
        }
        guard hasLegalMarker else { return nil }
        return headerFragments.joined().trimmingCharacters(in: .whitespacesAndNewlines)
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
