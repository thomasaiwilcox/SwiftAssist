import Foundation
import SwiftParser
import SwiftSyntax

struct LocatedNominal {
    let name: String
    let kind: SymbolKind
    let insertionOffset: Int
    let inheritedTypeSpellings: [String]
    let directVariableNames: Set<String>
    let directEnumCases: [LocatedEnumCase]
}

struct LocatedEnumCase: Hashable {
    let name: String
    let canonicalElementSpelling: String
}

struct ValidatedEnumCaseDeclaration {
    let source: String
    let name: String
    let canonicalElementSpelling: String
}

final class NominalLocator: SyntaxVisitor {
    let requestedName: String
    var matches: [LocatedNominal] = []

    init(requestedName: String) {
        self.requestedName = requestedName
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            name: node.name.text,
            kind: .class,
            brace: node.memberBlock.rightBrace,
            inheritanceClause: node.inheritanceClause,
            members: node.memberBlock.members
        )
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            name: node.name.text,
            kind: .struct,
            brace: node.memberBlock.rightBrace,
            inheritanceClause: node.inheritanceClause,
            members: node.memberBlock.members
        )
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            name: node.name.text,
            kind: .enum,
            brace: node.memberBlock.rightBrace,
            inheritanceClause: node.inheritanceClause,
            members: node.memberBlock.members
        )
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        record(
            name: node.name.text,
            kind: .actor,
            brace: node.memberBlock.rightBrace,
            inheritanceClause: node.inheritanceClause,
            members: node.memberBlock.members
        )
        return .visitChildren
    }

    private func record(
        name: String,
        kind: SymbolKind,
        brace: TokenSyntax,
        inheritanceClause: InheritanceClauseSyntax?,
        members: MemberBlockItemListSyntax
    ) {
        guard name == requestedName else { return }
        matches.append(
            LocatedNominal(
                name: name,
                kind: kind,
                insertionOffset: brace.positionAfterSkippingLeadingTrivia.utf8Offset,
                inheritedTypeSpellings: inheritanceClause?.inheritedTypes.map {
                    $0.type.trimmedDescription
                } ?? [],
                directVariableNames: Set(members.flatMap { member in
                    member.decl.as(VariableDeclSyntax.self)?.bindings.compactMap {
                        $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                    } ?? []
                }),
                directEnumCases: members.flatMap { member in
                    member.decl.as(EnumCaseDeclSyntax.self)?.elements.map {
                        LocatedEnumCase(
                            name: $0.name.text,
                            canonicalElementSpelling: SyntaxRecipeSupport.enumCaseElementSpelling($0)
                        )
                    } ?? []
                }
            )
        )
    }
}

enum SyntaxRecipeSupport {
    static func exactSource(
        symbol: String,
        snapshot: WorkspaceSnapshot,
        allowedKinds: Set<SymbolKind>
    ) throws -> (SourceFile, LocatedNominal) {
        var matches: [(SourceFile, LocatedNominal)] = []
        for file in snapshot.sourceFiles {
            let locator = NominalLocator(requestedName: symbol)
            locator.walk(file.tree)
            matches.append(contentsOf: locator.matches.filter {
                allowedKinds.contains($0.kind)
            }.map { (file, $0) })
        }
        guard !matches.isEmpty else { throw WorkspaceError.symbolNotFound(symbol) }
        guard matches.count == 1 else {
            throw WorkspaceError.ambiguousSymbol(
                symbol,
                candidates: matches.map { WorkspaceLoader.relativePath($0.0.url, from: snapshot.projectRoot) }
            )
        }
        return matches[0]
    }

    static func inserting(_ insertion: String, atUTF8Offset offset: Int, in source: String) throws -> String {
        var bytes = Array(source.utf8)
        guard offset >= 0, offset <= bytes.count else {
            throw TransformationError.invalidPlan("syntax insertion offset is outside source bytes")
        }
        bytes.insert(contentsOf: insertion.utf8, at: offset)
        guard let result = String(bytes: bytes, encoding: .utf8) else {
            throw TransformationError.invalidPlan("transformed source is not UTF-8")
        }
        return result
    }

    static func validateIdentifier(_ value: String, field: String) throws {
        guard let first = value.first, first == "_" || first.isLetter,
              value.dropFirst().allSatisfy({ $0 == "_" || $0.isLetter || $0.isNumber }) else {
            throw TransformationError.invalidIntent("\(field) must be a Swift identifier")
        }
    }

    static func enumCaseDeclaration(
        name: String,
        associatedValues: [String]
    ) throws -> ValidatedEnumCaseDeclaration {
        try validateIdentifier(name, field: "enumCase.name")
        let payload = associatedValues.isEmpty
            ? ""
            : "(" + associatedValues.joined(separator: ", ") + ")"
        let declaration = "case \(name)\(payload)"
        let tree = Parser.parse(source: "enum __SwiftAssistValidation {\n    \(declaration)\n}\n")
        guard !tree.hasError,
              tree.statements.count == 1,
              let nominal = tree.statements.first?.item.as(EnumDeclSyntax.self),
              nominal.memberBlock.members.count == 1,
              let caseDeclaration = nominal.memberBlock.members.first?.decl.as(EnumCaseDeclSyntax.self),
              caseDeclaration.elements.count == 1,
              let element = caseDeclaration.elements.first,
              element.name.text == name,
              element.rawValue == nil,
              (element.parameterClause?.parameters.count ?? 0) == associatedValues.count else {
            throw TransformationError.invalidIntent(
                "enumCase.name and enumCase.associatedValues must form exactly one Swift enum-case declaration"
            )
        }
        return ValidatedEnumCaseDeclaration(
            source: declaration,
            name: name,
            canonicalElementSpelling: enumCaseElementSpelling(element)
        )
    }

    static func enumCaseElementSpelling(_ element: EnumCaseElementSyntax) -> String {
        element.name.text +
            canonicalTokenSpelling(element.parameterClause) +
            canonicalTokenSpelling(element.rawValue)
    }

    static func validateGeneratedSwiftSource(_ source: String, context: String) throws {
        guard !Parser.parse(source: source).hasError else {
            throw TransformationError.invalidPlan("Generated \(context) is not valid Swift syntax")
        }
    }

    static func validateExpression(_ expression: String, field: String) throws {
        guard !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TransformationError.invalidIntent("\(field) must not be empty")
        }
        let tree = Parser.parse(source: "func __swiftAssistExpression() {\n    _ = \(expression)\n}\n")
        guard !tree.hasError,
              tree.statements.count == 1,
              let function = tree.statements.first?.item.as(FunctionDeclSyntax.self),
              function.body?.statements.count == 1 else {
            throw TransformationError.invalidIntent("\(field) must be exactly one Swift expression")
        }
    }

    static func validateIndentation(_ indentation: String, field: String) throws {
        guard indentation.allSatisfy({ $0 == " " || $0 == "\t" }),
              indentation.utf8.count <= 64 else {
            throw TransformationError.invalidIntent("\(field) may contain at most 64 spaces or tabs")
        }
    }

    private static func canonicalTokenSpelling(_ syntax: (some SyntaxProtocol)?) -> String {
        guard let syntax else { return "" }
        return syntax.tokens(viewMode: .sourceAccurate).map(\.text).joined()
    }

    static func storedPropertyDeclaration(
        name: String,
        type: String,
        defaultValue: String?,
        access: String
    ) throws -> String {
        try validateIdentifier(name, field: "property.name")
        guard ["private", "fileprivate", "internal", "package", "public"].contains(access) else {
            throw TransformationError.invalidIntent("property.access is invalid")
        }
        let accessPrefix = access == "internal" ? "" : "\(access) "
        let initializer = defaultValue.map { " = \($0)" } ?? ""
        let declaration = "\(accessPrefix)var \(name): \(type)\(initializer)"
        let tree = Parser.parse(source: "struct __SwiftAssistValidation {\n    \(declaration)\n}\n")
        guard !tree.hasError,
              tree.statements.count == 1,
              let nominal = tree.statements.first?.item.as(StructDeclSyntax.self),
              nominal.memberBlock.members.count == 1,
              let variable = nominal.memberBlock.members.first?.decl.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.var),
              variable.bindings.count == 1,
              let binding = variable.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name,
              binding.typeAnnotation != nil,
              (binding.initializer != nil) == (defaultValue != nil),
              binding.accessorBlock == nil else {
            throw TransformationError.invalidIntent(
                "property.type and property.default must form exactly one stored Swift property declaration"
            )
        }
        return declaration
    }

    static func operationID(recipe: String, kind: TransformationOperationKind, path: String) -> String {
        String(SHA256Digest.hexDigest("\(recipe)|\(kind.rawValue)|\(path)").prefix(24))
    }
}
