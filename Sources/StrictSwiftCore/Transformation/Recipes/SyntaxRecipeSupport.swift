import Foundation
import SwiftSyntax

struct LocatedNominal {
    let name: String
    let kind: SymbolKind
    let insertionOffset: Int
}

final class NominalLocator: SyntaxVisitor {
    let requestedName: String
    var matches: [LocatedNominal] = []

    init(requestedName: String) {
        self.requestedName = requestedName
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        record(name: node.name.text, kind: .class, brace: node.memberBlock.rightBrace)
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        record(name: node.name.text, kind: .struct, brace: node.memberBlock.rightBrace)
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        record(name: node.name.text, kind: .enum, brace: node.memberBlock.rightBrace)
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        record(name: node.name.text, kind: .actor, brace: node.memberBlock.rightBrace)
        return .visitChildren
    }

    private func record(name: String, kind: SymbolKind, brace: TokenSyntax) {
        guard name == requestedName else { return }
        matches.append(
            LocatedNominal(
                name: name,
                kind: kind,
                insertionOffset: brace.positionAfterSkippingLeadingTrivia.utf8Offset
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

    static func operationID(recipe: String, kind: TransformationOperationKind, path: String) -> String {
        String(SHA256Digest.hexDigest("\(recipe)|\(kind.rawValue)|\(path)").prefix(24))
    }
}
