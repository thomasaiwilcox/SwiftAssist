import SwiftSyntax

/// Structural identity for findings that summarize an entire callable.
///
/// Source offsets and body text are deliberately excluded: unrelated edits may
/// move the declaration, and fixing the body should not make an existing
/// baseline lose track of the same callable. The declaration header, lexical
/// owners, module, and portable file identity still distinguish overloads and
/// same-named declarations in separate scopes.
enum CallableFindingIdentity {
    static func key(
        for declaration: some SyntaxProtocol,
        body: CodeBlockSyntax,
        sourceFile: SourceFile
    ) -> String {
        var components = [
            "file:\(Violation.portableFileIdentity(sourceFile.url))",
            "module:\(sourceFile.moduleName)"
        ]
        components.append(contentsOf: lexicalOwners(of: declaration).reversed())
        components.append("callable:\(header(of: declaration, before: body.leftBrace.position))")
        return lengthPrefixed(components)
    }

    private static func lexicalOwners(of declaration: some SyntaxProtocol) -> [String] {
        var owners: [String] = []
        var ancestor = Syntax(declaration).parent
        while let syntax = ancestor {
            if let component = ownerComponent(syntax) {
                owners.append(component)
            }
            ancestor = syntax.parent
        }
        return owners
    }

    private static func ownerComponent(_ syntax: Syntax) -> String? {
        if let declaration = syntax.as(ClassDeclSyntax.self) {
            return "class:\(declaration.name.text)"
        }
        if let declaration = syntax.as(StructDeclSyntax.self) {
            return "struct:\(declaration.name.text)"
        }
        if let declaration = syntax.as(EnumDeclSyntax.self) {
            return "enum:\(declaration.name.text)"
        }
        if let declaration = syntax.as(ProtocolDeclSyntax.self) {
            return "protocol:\(declaration.name.text)"
        }
        if let declaration = syntax.as(ActorDeclSyntax.self) {
            return "actor:\(declaration.name.text)"
        }
        if let declaration = syntax.as(ExtensionDeclSyntax.self) {
            return "extension:\(normalizedTokens(declaration.extendedType))"
        }
        if let declaration = syntax.as(FunctionDeclSyntax.self), let body = declaration.body {
            return "func:\(header(of: declaration, before: body.leftBrace.position))"
        }
        if let declaration = syntax.as(InitializerDeclSyntax.self), let body = declaration.body {
            return "init:\(header(of: declaration, before: body.leftBrace.position))"
        }
        if let declaration = syntax.as(DeinitializerDeclSyntax.self), let body = declaration.body {
            return "deinit:\(header(of: declaration, before: body.leftBrace.position))"
        }
        if let declaration = syntax.as(VariableDeclSyntax.self) {
            let bindings = declaration.bindings.map { binding in
                let type = binding.typeAnnotation.map { normalizedTokens($0.type) } ?? ""
                return "\(normalizedTokens(binding.pattern)):\(type)"
            }
            return "variable:\(declaration.bindingSpecifier.text):\(bindings.joined(separator: ","))"
        }
        if let declaration = syntax.as(SubscriptDeclSyntax.self) {
            return "subscript:\(normalizedTokens(declaration.parameterClause)):\(normalizedTokens(declaration.returnClause))"
        }
        return nil
    }

    private static func header(
        of declaration: some SyntaxProtocol,
        before boundary: AbsolutePosition
    ) -> String {
        declaration.tokens(viewMode: .sourceAccurate)
            .prefix { $0.positionAfterSkippingLeadingTrivia < boundary }
            .map(\.text)
            .joined(separator: "\u{1f}")
    }

    private static func normalizedTokens(_ syntax: some SyntaxProtocol) -> String {
        syntax.tokens(viewMode: .sourceAccurate)
            .map(\.text)
            .joined(separator: "\u{1f}")
    }

    private static func lengthPrefixed(_ components: [String]) -> String {
        components.map { "\($0.utf8.count):\($0)" }.joined()
    }
}
