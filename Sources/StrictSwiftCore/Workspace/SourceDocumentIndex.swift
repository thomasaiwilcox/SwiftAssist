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
        declarations.filter {
            $0.id == query || $0.qualifiedName == query || $0.name == query
        }
    }

    public func references(to query: String) -> [IndexedReference] {
        let leaf = query.split(separator: ".").last.map(String.init) ?? query
        return references.filter { $0.name == leaf || $0.expression == query }
    }

    public func constructionSites(of typeName: String) -> [IndexedReference] {
        references(to: typeName).filter { $0.kind == .initializer || $0.kind == .functionCall }
    }

    public func conformers(of protocolName: String) -> [IndexedConformance] {
        conformances.filter { $0.protocolName == protocolName }
    }

    public func tests(relatedTo query: String) -> [IndexedDeclaration] {
        let referencedPaths = Set(references(to: query).map(\.path))
        return declarations.filter {
            $0.sourceRole == .test && (referencedPaths.contains($0.path) ||
                $0.name.localizedCaseInsensitiveContains(query))
        }
    }

    private static func declarationOrder(_ lhs: IndexedDeclaration, _ rhs: IndexedDeclaration) -> Bool {
        (lhs.qualifiedName, lhs.path, lhs.line, lhs.column, lhs.id) <
            (rhs.qualifiedName, rhs.path, rhs.line, rhs.column, rhs.id)
    }

    private static func referenceOrder(_ lhs: IndexedReference, _ rhs: IndexedReference) -> Bool {
        (lhs.name, lhs.path, lhs.line, lhs.column, lhs.expression) <
            (rhs.name, rhs.path, rhs.line, rhs.column, rhs.expression)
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
        record(.class, node.name.text, node, end: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
               inherited: inherited(node.inheritanceClause))
        return .visitChildren
    }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.struct, node.name.text, node, end: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
               inherited: inherited(node.inheritanceClause))
        return .visitChildren
    }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.enum, node.name.text, node, end: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
               inherited: inherited(node.inheritanceClause))
        return .visitChildren
    }
    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.protocol, node.name.text, node, end: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
               inherited: inherited(node.inheritanceClause))
        return .visitChildren
    }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.actor, node.name.text, node, end: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
               inherited: inherited(node.inheritanceClause))
        return .visitChildren
    }
    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.extension, sourceText(node.extendedType), node, end: node.memberBlock.leftBrace.positionAfterSkippingLeadingTrivia,
               inherited: inherited(node.inheritanceClause))
        return .visitChildren
    }
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .function, node.name.text, node, end: node.body?.leftBrace.positionAfterSkippingLeadingTrivia,
            argumentLabels: labels(node.signature.parameterClause.parameters),
            isAsync: node.signature.effectSpecifiers?.asyncSpecifier != nil,
            isThrowing: node.signature.effectSpecifiers?.throwsClause != nil,
            returnType: node.signature.returnClause.map { sourceText($0.type) }
        )
        return .skipChildren
    }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .initializer, "init", node, end: node.body?.leftBrace.positionAfterSkippingLeadingTrivia,
            argumentLabels: labels(node.signature.parameterClause.parameters),
            isAsync: node.signature.effectSpecifiers?.asyncSpecifier != nil,
            isThrowing: node.signature.effectSpecifiers?.throwsClause != nil
        )
        return .skipChildren
    }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.deinitializer, "deinit", node, end: node.body?.leftBrace.positionAfterSkippingLeadingTrivia)
        return .skipChildren
    }
    override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            .subscript, "subscript", node, end: node.accessorBlock?.leftBrace.positionAfterSkippingLeadingTrivia,
            argumentLabels: labels(node.parameterClause.parameters),
            returnType: sourceText(node.returnClause.type)
        )
        return .skipChildren
    }
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { continue }
            record(.variable, name, node, linePosition: binding.positionAfterSkippingLeadingTrivia,
                   isMutable: node.bindingSpecifier.text == "var",
                   returnType: binding.typeAnnotation.map { sourceText($0.type) })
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
        record(.precedenceGroup, node.name.text, node, end: node.groupAttributes.last?.endPositionBeforeTrailingTrivia)
        return .skipChildren
    }
    override func visit(_ node: MacroDeclSyntax) -> SyntaxVisitorContinueKind {
        record(.macro, node.name.text, node); return .skipChildren
    }
    override func visit(_ node: EnumCaseDeclSyntax) -> SyntaxVisitorContinueKind {
        for element in node.elements {
            record(.case, element.name.text, node, linePosition: element.positionAfterSkippingLeadingTrivia)
        }
        return .skipChildren
    }

    private func record(
        _ kind: SymbolKind,
        _ name: String,
        _ node: some SyntaxProtocol,
        end: AbsolutePosition? = nil,
        linePosition: AbsolutePosition? = nil,
        argumentLabels: [String] = [],
        inherited: [String] = [],
        isAsync: Bool = false,
        isThrowing: Bool = false,
        isMutable: Bool = false,
        returnType: String? = nil
    ) {
        let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
        let finish = (end ?? node.endPositionBeforeTrailingTrivia).utf8Offset
        guard start >= 0, finish >= start, finish <= bytes.count else { return }
        let line = converter.location(for: linePosition ?? node.positionAfterSkippingLeadingTrivia).line
        let source = String(decoding: bytes[start..<finish], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        values[key(kind, name, line)] = Shape(
            header: source, argumentLabels: argumentLabels,
            inheritedTypeSpellings: inherited, isAsync: isAsync,
            isThrowing: isThrowing, isMutable: isMutable,
            returnTypeSpelling: returnType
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
