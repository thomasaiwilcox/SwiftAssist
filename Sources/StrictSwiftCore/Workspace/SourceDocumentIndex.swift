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
            let sourceLines = file.source().split(
                separator: "\n",
                omittingEmptySubsequences: false
            )
            declarations.append(contentsOf: file.symbols.map { symbol in
                let signature = symbol.location.line > 0 && symbol.location.line <= sourceLines.count
                    ? String(sourceLines[symbol.location.line - 1]).trimmingCharacters(in: .whitespaces)
                    : symbol.name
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
                    signature: signature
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
    var conformances: [IndexedConformance] = []
    var switches: [IndexedSwitch] = []

    init(path: String, converter: SourceLocationConverter) {
        self.path = path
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
        collectConformances(typeName: node.extendedType.trimmedDescription, clause: node.inheritanceClause, position: node.positionAfterSkippingLeadingTrivia)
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
                labels.append(label.caseItems.trimmedDescription)
            @unknown default:
                break
            }
        }
        switches.append(
            IndexedSwitch(
                subject: node.subject.trimmedDescription,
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
                    protocolName: inherited.type.trimmedDescription,
                    path: path,
                    line: location.line,
                    provenance: .syntax
                )
            )
        }
    }
}
