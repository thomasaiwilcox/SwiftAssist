import Foundation
import SwiftSyntax

public struct IndexedDeclaration: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let qualifiedName: String
    public let kind: SymbolKind
    public let path: String
    public let line: Int
    public let column: Int
    public let module: String
    public let target: String?
    public let sourceRole: SourceRole
    public let sha256: String
    public let signature: String
    public let accessibility: Accessibility
    public let attributes: [String]
    public let argumentLabels: [String]
    public let inheritedTypeSpellings: [String]
    public let isAsync: Bool
    public let isThrowing: Bool
    public let isMutable: Bool
    public let returnTypeSpelling: String?
}

public struct IndexedReference: Codable, Hashable, Sendable {
    public let name: String
    public let expression: String
    public let kind: ReferenceKind
    public let inferredBaseType: String?
    public let path: String
    public let line: Int
    public let column: Int
    public let scope: String
    public let provenance: FindingProvenance
    public let completeness: String
}

public struct IndexedConformance: Codable, Hashable, Sendable {
    public let typeName: String
    public let protocolName: String
    public let path: String
    public let line: Int
    public let provenance: FindingProvenance
}

public struct IndexedSwitch: Codable, Hashable, Sendable {
    public let subject: String
    public let path: String
    public let line: Int
    public let hasDefault: Bool
    public let caseLabels: [String]
    public let provenance: FindingProvenance
}

/// Source-accurate, immutable query index. Name-based relationships are
/// deliberately reported as conservative rather than semantically complete.
public struct SourceDocumentIndex: Sendable {
    public let declarations: [IndexedDeclaration]
    public let references: [IndexedReference]
    public let conformances: [IndexedConformance]
    public let switches: [IndexedSwitch]

    public init(sourceFiles: [SourceFile], projectRoot: URL) {
        var declarations: [IndexedDeclaration] = []
        var references: [IndexedReference] = []
        var conformances: [IndexedConformance] = []
        var switches: [IndexedSwitch] = []

        for file in sourceFiles.sorted(by: { $0.path < $1.path }) {
            let relativePath = WorkspaceLoader.relativePath(file.url, from: projectRoot)
            let headerCollector = SourceAccurateDeclarationHeaderCollector(
                source: file.source(), converter: file.cachedLocationConverter
            )
            headerCollector.walk(file.tree)
            declarations.append(contentsOf: file.symbols.map { symbol in
                let shape = headerCollector.shape(
                    kind: symbol.kind, name: symbol.name, line: symbol.location.line
                )
                let signature = shape?.header ?? symbol.name
                return IndexedDeclaration(
                    id: symbol.id.id,
                    name: symbol.name,
                    qualifiedName: symbol.qualifiedName,
                    kind: symbol.kind,
                    path: relativePath,
                    line: symbol.location.line,
                    column: symbol.location.column,
                    module: file.moduleName,
                    target: file.targetName,
                    sourceRole: file.sourceRole,
                    sha256: file.contentSHA256,
                    signature: signature,
                    accessibility: symbol.accessibility,
                    attributes: symbol.attributes.map(\.name).sorted(),
                    argumentLabels: shape?.argumentLabels ?? [],
                    inheritedTypeSpellings: shape?.inheritedTypeSpellings ?? [],
                    isAsync: shape?.isAsync ?? false,
                    isThrowing: shape?.isThrowing ?? false,
                    isMutable: shape?.isMutable ?? (symbol.kind == .variable && signature.contains("var ")),
                    returnTypeSpelling: shape?.returnTypeSpelling
                )
            })

            let collector = ReferenceCollector(
                fileURL: file.url,
                tree: file.tree,
                moduleName: file.moduleName,
                converter: file.cachedLocationConverter
            )
            collector.walk(file.tree)
            references.append(contentsOf: collector.references.map { reference in
                IndexedReference(
                    name: reference.referencedName,
                    expression: reference.fullExpression,
                    kind: reference.kind,
                    inferredBaseType: reference.inferredBaseType,
                    path: relativePath,
                    line: reference.location.line,
                    column: reference.location.column,
                    scope: reference.scopeContext,
                    provenance: .syntax,
                    completeness: "conservative"
                )
            })

            let relationshipCollector = RelationshipCollector(
                path: relativePath,
                source: file.source(),
                converter: file.cachedLocationConverter
            )
            relationshipCollector.walk(file.tree)
            conformances.append(contentsOf: relationshipCollector.conformances)
            switches.append(contentsOf: relationshipCollector.switches)
        }

        self.declarations = declarations.sorted(by: Self.declarationOrder)
        self.references = references.sorted(by: Self.referenceOrder)
        self.conformances = conformances.sorted {
            ($0.protocolName, $0.typeName, $0.path, $0.line) <
                ($1.protocolName, $1.typeName, $1.path, $1.line)
        }
        self.switches = switches.sorted {
            ($0.subject, $0.path, $0.line) < ($1.subject, $1.path, $1.line)
        }
    }

    public func declarations(matching query: String) -> [IndexedDeclaration] {
        let exact = declarations.filter {
            $0.id == query || $0.qualifiedName == query || $0.name == query
        }
        if !exact.isEmpty { return exact }
        guard let selector = Self.callableSelector(in: query) else { return [] }
        return declarations.filter {
            $0.qualifiedName == selector.base && $0.argumentLabels == selector.argumentLabels
        }
    }

    public func references(to query: String) -> [IndexedReference] {
        let baseQuery = Self.callableSelector(in: query)?.base ?? query
        let leaf = baseQuery.split(separator: ".").last.map(String.init) ?? baseQuery
        guard baseQuery.contains("."), let separator = baseQuery.lastIndex(of: ".") else {
            return references.filter { $0.name == leaf || $0.expression == baseQuery }
        }
        let owner = String(baseQuery[..<separator])
        let declarationKinds = Set(declarations(matching: query).map(\.kind))
        if leaf == "init", declarationKinds.contains(.initializer) {
            let ownerLeaf = owner.split(separator: ".").last.map(String.init) ?? owner
            return references.filter {
                $0.kind == .initializer &&
                    ($0.name == ownerLeaf || $0.expression == owner || $0.expression == ownerLeaf)
            }
        }
        return references.filter { reference in
            reference.name == leaf &&
                (declarationKinds.isEmpty || declarationKinds.contains {
                    Self.reference(reference.kind, matches: $0)
                }) &&
                self.reference(reference, matchesOwner: owner, member: leaf)
        }
    }

    public func constructionSites(of typeName: String) -> [IndexedReference] {
        let declarations = declarations(matching: typeName)
        if declarations.contains(where: { $0.kind == .initializer }) {
            return references(to: typeName).filter { $0.kind == .initializer }
        }
        if !declarations.isEmpty,
           !declarations.contains(where: { Self.constructibleKinds.contains($0.kind) }) {
            return []
        }
        return references(to: typeName).filter { $0.kind == .initializer }
    }

    public func conformers(of protocolName: String) -> [IndexedConformance] {
        conformances.filter { $0.protocolName == protocolName }
    }

    public func tests(relatedTo query: String) -> [IndexedDeclaration] {
        let references = references(to: query)
        let testDeclarations = declarations.filter { $0.sourceRole == .test }
        var relatedIDs: Set<String> = []
        for reference in references {
            let candidates = testDeclarations.filter {
                $0.path == reference.path &&
                    (reference.scope == $0.qualifiedName ||
                        reference.scope.hasPrefix("\($0.qualifiedName)."))
            }
            if let nearest = candidates.max(by: {
                $0.qualifiedName.split(separator: ".").count <
                    $1.qualifiedName.split(separator: ".").count
            }) {
                relatedIDs.insert(nearest.id)
            }
        }
        let directlyRelated = testDeclarations.filter { relatedIDs.contains($0.id) }
        if !directlyRelated.isEmpty { return directlyRelated }
        let baseQuery = Self.callableSelector(in: query)?.base ?? query
        return testDeclarations.filter {
            if baseQuery.contains(".") {
                return Self.isExplicitlyNamedTest($0, for: baseQuery)
            }
            return $0.name.localizedCaseInsensitiveContains(baseQuery)
        }
    }

    private static func callableSelector(
        in query: String
    ) -> (base: String, argumentLabels: [String])? {
        guard query.hasSuffix(")"),
              let open = query.lastIndex(of: "(") else {
            return nil
        }
        let base = String(query[..<open])
        guard !base.isEmpty else { return nil }
        let labelsText = query[query.index(after: open)..<query.index(before: query.endIndex)]
        if labelsText.isEmpty { return (base, []) }
        guard labelsText.last == ":" else { return nil }
        let labels = labelsText.split(separator: ":", omittingEmptySubsequences: true).map(String.init)
        return labels.isEmpty ? nil : (base, labels)
    }

    private static func isExplicitlyNamedTest(
        _ declaration: IndexedDeclaration,
        for query: String
    ) -> Bool {
        guard declaration.kind == .function else { return false }
        let isTestDeclaration = declaration.name.lowercased().hasPrefix("test") ||
            declaration.attributes.contains { attribute in
                attribute.split(separator: ".").last == "Test"
            }
        guard isTestDeclaration else { return false }
        let queryParts = query.split(separator: ".").map(String.init)
        let declarationParts = declaration.qualifiedName.split(separator: ".").map(String.init)
        guard queryParts.count >= 2,
              declarationParts.count >= 2 else { return false }
        let owner = queryParts[queryParts.count - 2]
        let testContainer = declarationParts[declarationParts.count - 2]
        let testWords = Set(identifierWords(declaration.name).filter { $0 != "test" })
        let containerNamesOwner =
            testContainer.caseInsensitiveCompare(owner + "Tests") == .orderedSame ||
            testContainer.caseInsensitiveCompare(owner + "Test") == .orderedSame
        let testNameNamesOwner = Set(identifierWords(owner)).isSubset(of: testWords)
        guard containerNamesOwner || testNameNamesOwner else {
            return false
        }
        let memberWords = identifierWords(queryParts[queryParts.count - 1]).filter {
            !indirectTestVerbWords.contains($0)
        }
        guard !memberWords.isEmpty else { return false }
        if memberWords.count == 1 {
            return declaration.name.lowercased().hasPrefix("test" + memberWords[0])
        }
        return Set(memberWords).isSubset(of: testWords)
    }

    private static func identifierWords(_ value: String) -> [String] {
        var words: [String] = []
        var current = ""
        for character in value {
            if character == "_" || character == "-" {
                if !current.isEmpty { words.append(current.lowercased()) }
                current = ""
            } else if character.isUppercase, !current.isEmpty {
                words.append(current.lowercased())
                current = String(character)
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { words.append(current.lowercased()) }
        return words
    }

    private static let indirectTestVerbWords: Set<String> = [
        "execute", "handle", "invoke", "perform", "run",
    ]

    private static func declarationOrder(_ lhs: IndexedDeclaration, _ rhs: IndexedDeclaration) -> Bool {
        (lhs.qualifiedName, lhs.path, lhs.line, lhs.column, lhs.id) <
            (rhs.qualifiedName, rhs.path, rhs.line, rhs.column, rhs.id)
    }

    private static func referenceOrder(_ lhs: IndexedReference, _ rhs: IndexedReference) -> Bool {
        (lhs.name, lhs.path, lhs.line, lhs.column, lhs.expression) <
            (rhs.name, rhs.path, rhs.line, rhs.column, rhs.expression)
    }

    private func reference(
        _ reference: IndexedReference,
        matchesOwner owner: String,
        member: String
    ) -> Bool {
        let ownerLeaf = owner.split(separator: ".").last.map(String.init) ?? owner
        if let base = reference.inferredBaseType,
           base == owner || base == ownerLeaf || owner.hasSuffix(".\(base)") {
            return true
        }
        let expression = reference.expression.filter { !$0.isWhitespace }
        let ownerMatches = expression == "\(owner).\(member)" ||
            (expression.hasPrefix("\(owner)(") && expression.hasSuffix(").\(member)"))
        let ownerLeafMatches = expression == "\(ownerLeaf).\(member)" ||
            (expression.hasPrefix("\(ownerLeaf)(") && expression.hasSuffix(").\(member)"))
        if ownerMatches || ownerLeafMatches { return true }
        return reference.expression == member &&
            (reference.scope == owner || reference.scope.hasPrefix("\(owner).") ||
                reference.scope == ownerLeaf || reference.scope.hasPrefix("\(ownerLeaf)."))
    }

    private static let constructibleKinds: Set<SymbolKind> = [
        .class, .struct, .enum, .actor, .typeAlias,
    ]

    private static func reference(_ referenceKind: ReferenceKind, matches symbolKind: SymbolKind) -> Bool {
        switch symbolKind {
        case .class, .struct, .enum, .protocol, .actor, .extension,
                .typeAlias, .associatedType:
            switch referenceKind {
            case .typeReference, .initializer, .inheritance,
                    .conformance, .extensionTarget, .genericArgument:
                return true
            default:
                return false
            }
        case .function, .operator, .macro:
            return referenceKind == .functionCall
        case .variable:
            return referenceKind == .propertyAccess || referenceKind == .identifier ||
                referenceKind == .enumCase
        case .case:
            return referenceKind == .enumCase || referenceKind == .propertyAccess
        case .initializer:
            return referenceKind == .initializer
        case .subscript:
            return referenceKind == .propertyAccess || referenceKind == .functionCall
        case .deinitializer, .precedenceGroup:
            return false
        }
    }
}

private final class RelationshipCollector: SyntaxVisitor {
    let path: String
    let converter: SourceLocationConverter
    let bytes: [UInt8]
    var conformances: [IndexedConformance] = []
    var switches: [IndexedSwitch] = []

    init(path: String, source: String, converter: SourceLocationConverter) {
        self.path = path
        bytes = Array(source.utf8)
        self.converter = converter
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        collectConformances(typeName: node.name.text, clause: node.inheritanceClause, position: node.positionAfterSkippingLeadingTrivia)
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        collectConformances(typeName: node.name.text, clause: node.inheritanceClause, position: node.positionAfterSkippingLeadingTrivia)
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        collectConformances(typeName: node.name.text, clause: node.inheritanceClause, position: node.positionAfterSkippingLeadingTrivia)
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        collectConformances(typeName: node.name.text, clause: node.inheritanceClause, position: node.positionAfterSkippingLeadingTrivia)
        return .visitChildren
    }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        collectConformances(
            typeName: sourceText(node.extendedType),
            clause: node.inheritanceClause,
            position: node.positionAfterSkippingLeadingTrivia
        )
        return .visitChildren
    }

    override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind {
        let location = converter.location(for: node.positionAfterSkippingLeadingTrivia)
        var labels: [String] = []
        var hasDefault = false
        for switchCase in node.cases {
            guard let caseSyntax = switchCase.as(SwitchCaseSyntax.self) else { continue }
            switch caseSyntax.label {
            case .default:
                hasDefault = true
            case .case(let label):
                labels.append(sourceText(label.caseItems))
            @unknown default:
                break
            }
        }
        switches.append(
            IndexedSwitch(
                subject: sourceText(node.subject),
                path: path,
                line: location.line,
                hasDefault: hasDefault,
                caseLabels: labels.sorted(),
                provenance: .syntax
            )
        )
        return .visitChildren
    }

    private func collectConformances(
        typeName: String,
        clause: InheritanceClauseSyntax?,
        position: AbsolutePosition
    ) {
        guard let clause else { return }
        let location = converter.location(for: position)
        for inherited in clause.inheritedTypes {
            conformances.append(
                IndexedConformance(
                    typeName: typeName,
                    protocolName: sourceText(inherited.type),
                    path: path,
                    line: location.line,
                    provenance: .syntax
                )
            )
        }
    }

    private func sourceText(_ node: some SyntaxProtocol) -> String {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = node.endPositionBeforeTrailingTrivia.utf8Offset
        guard start >= 0, end >= start, end <= bytes.count else { return "" }
        return String(decoding: bytes[start..<end], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Captures declaration text through the opening body brace (or the complete
/// declaration when it has no body). This keeps multiline effects, labels,
/// inheritance, attributes, and return spellings without indexing body text.
private final class SourceAccurateDeclarationHeaderCollector: SyntaxVisitor {
    struct Shape {
        let header: String
        let argumentLabels: [String]
        let inheritedTypeSpellings: [String]
        let isAsync: Bool
        let isThrowing: Bool
        let isMutable: Bool
        let returnTypeSpelling: String?
    }

    private struct HeaderMetadata {
        var sourceEnd: AbsolutePosition? = nil
        var linePosition: AbsolutePosition? = nil
        var argumentLabels: [String] = []
        var inheritedTypeSpellings: [String] = []
        var isAsync = false
        var isThrowing = false
        var isMutable = false
        var returnTypeSpelling: String? = nil
    }

    private let bytes: [UInt8]
    private let converter: SourceLocationConverter
    private var values: [String: Shape] = [:]

    init(source: String, converter: SourceLocationConverter) {
        bytes = Array(source.utf8)
        self.converter = converter
        super.init(viewMode: .sourceAccurate)
    }

    func shape(kind: SymbolKind, name: String, line: Int) -> Shape? {
        values[key(kind, name, line)]
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .class,
            node.name.text,
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
                inheritedTypeSpellings: inherited(node.inheritanceClause)
            )
        )
        return .visitChildren
    }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .struct,
            node.name.text,
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
                inheritedTypeSpellings: inherited(node.inheritanceClause)
            )
        )
        return .visitChildren
    }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .enum,
            node.name.text,
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
                inheritedTypeSpellings: inherited(node.inheritanceClause)
            )
        )
        return .visitChildren
    }
    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .protocol,
            node.name.text,
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
                inheritedTypeSpellings: inherited(node.inheritanceClause)
            )
        )
        return .visitChildren
    }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .actor,
            node.name.text,
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
                inheritedTypeSpellings: inherited(node.inheritanceClause)
            )
        )
        return .visitChildren
    }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .extension,
            sourceText(node.extendedType),
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
                inheritedTypeSpellings: inherited(node.inheritanceClause)
            )
        )
        return .visitChildren
    }
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .function,
            node.name.text,
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.body?.leftBrace.positionAfterSkippingLeadingTrivia,
                argumentLabels: labels(node.signature.parameterClause.parameters),
                isAsync: node.signature.effectSpecifiers?.asyncSpecifier != nil,
                isThrowing: node.signature.effectSpecifiers?.throwsClause != nil,
                returnTypeSpelling: node.signature.returnClause.map { sourceText($0.type) }
            )
        )
        return .skipChildren
    }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .initializer,
            "init",
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.body?.leftBrace.positionAfterSkippingLeadingTrivia,
                argumentLabels: labels(node.signature.parameterClause.parameters),
                isAsync: node.signature.effectSpecifiers?.asyncSpecifier != nil,
                isThrowing: node.signature.effectSpecifiers?.throwsClause != nil
            )
        )
        return .skipChildren
    }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .deinitializer,
            "deinit",
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.body?.leftBrace.positionAfterSkippingLeadingTrivia
            )
        )
        return .skipChildren
    }
    override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .subscript,
            "subscript",
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.accessorBlock?.leftBrace.positionAfterSkippingLeadingTrivia,
                argumentLabels: labels(node.parameterClause.parameters),
                returnTypeSpelling: sourceText(node.returnClause.type)
            )
        )
        return .skipChildren
    }
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { continue }
            record(
                .variable,
                name,
                node,
                metadata: HeaderMetadata(
                    linePosition: binding.positionAfterSkippingLeadingTrivia,
                    isMutable: node.bindingSpecifier.text == "var",
                    returnTypeSpelling: binding.typeAnnotation.map { sourceText($0.type) }
                )
            )
        }
        return .skipChildren
    }
    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.typeAlias, node.name.text, node); return .skipChildren
    }
    override func visit(_ node: AssociatedTypeDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.associatedType, node.name.text, node); return .skipChildren
    }
    override func visit(_ node: OperatorDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.operator, node.name.text, node); return .skipChildren
    }
    override func visit(_ node: PrecedenceGroupDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .precedenceGroup,
            node.name.text,
            node,
            metadata: HeaderMetadata(
                sourceEnd: node.groupAttributes.last?.endPositionBeforeTrailingTrivia
            )
        )
        return .skipChildren
    }
    override func visit(_ node: MacroDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.macro, node.name.text, node); return .skipChildren
    }
    override func visit(_ node: EnumCaseDeclSyntax) -> SyntaxVisitorContinueKind {
        for element in node.elements {
            record(
                .case,
                element.name.text,
                node,
                metadata: HeaderMetadata(
                    linePosition: element.positionAfterSkippingLeadingTrivia
                )
            )
        }
        return .skipChildren
    }

    private func record(
        _ kind: SymbolKind,
        _ name: String,
        _ node: some SyntaxProtocol,
        metadata: HeaderMetadata = HeaderMetadata()
    ) {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        let finish = (metadata.sourceEnd ?? node.endPositionBeforeTrailingTrivia).utf8Offset
        guard start >= 0, finish >= start, finish <= bytes.count else { return }
        let line = converter.location(
            for: metadata.linePosition ?? node.positionAfterSkippingLeadingTrivia
        ).line
        let source = String(decoding: bytes[start..<finish], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        values[key(kind, name, line)] = Shape(
            header: source,
            argumentLabels: metadata.argumentLabels,
            inheritedTypeSpellings: metadata.inheritedTypeSpellings,
            isAsync: metadata.isAsync,
            isThrowing: metadata.isThrowing,
            isMutable: metadata.isMutable,
            returnTypeSpelling: metadata.returnTypeSpelling
        )
    }

    private func inherited(_ clause: InheritanceClauseSyntax?) -> [String] {
        clause?.inheritedTypes.map { sourceText($0.type) } ?? []
    }

    private func labels(_ parameters: FunctionParameterListSyntax) -> [String] {
        parameters.map { parameter in
            if parameter.firstName.text == "_" { return "_" }
            return parameter.firstName.text
        }
    }

    private func key(_ kind: SymbolKind, _ name: String, _ line: Int) -> String {
        "\(kind.rawValue)|\(name)|\(line)"
    }

    private func sourceText(_ node: some SyntaxProtocol) -> String {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = node.endPositionBeforeTrailingTrivia.utf8Offset
        guard start >= 0, end >= start, end <= bytes.count else { return "" }
        return String(decoding: bytes[start..<end], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
