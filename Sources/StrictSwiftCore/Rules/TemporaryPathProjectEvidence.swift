import SwiftSyntax

/// Conservative cross-file evidence for temporary-path factories and stored
/// properties. Every syntactically matching declaration must be proven
/// temporary by its own source file.
struct TemporaryPathProjectEvidence {
    private struct Key: Hashable {
        let module: String
        let owner: String
        let name: String
    }

    private struct Candidate {
        let argumentLabels: [String?]
        let defaultedParameterIndices: Set<Int>
        let provenTemporary: Bool

        func accepts(_ arguments: LabeledExprListSyntax) -> Bool {
            var boundParameters = Set<Int>()
            var nextUnlabeledParameter = 0

            for argument in arguments {
                let parameterIndex: Int?
                if let label = argument.label?.text {
                    let matches = argumentLabels.indices.filter {
                        argumentLabels[$0] == label && !boundParameters.contains($0)
                    }
                    parameterIndex = matches.count == 1 ? matches[0] : nil
                } else {
                    while nextUnlabeledParameter < argumentLabels.count,
                          argumentLabels[nextUnlabeledParameter] != nil {
                        nextUnlabeledParameter += 1
                    }
                    parameterIndex = nextUnlabeledParameter < argumentLabels.count
                        ? nextUnlabeledParameter
                        : nil
                    nextUnlabeledParameter += 1
                }
                guard let parameterIndex else { return false }
                boundParameters.insert(parameterIndex)
            }

            return !argumentLabels.indices.contains {
                !boundParameters.contains($0) && !defaultedParameterIndices.contains($0)
            }
        }
    }

    private let factoryCandidates: [Key: [Candidate]]
    private let propertyCandidates: [Key: [Bool]]

    init(sourceFiles: [SourceFile]) {
        var collectedFactories: [Key: [Candidate]] = [:]
        var collectedProperties: [Key: [Bool]] = [:]
        for sourceFile in sourceFiles.sorted(by: { $0.url.path < $1.url.path }) {
            let localEvidence = TemporaryPathEvidence(tree: sourceFile.tree)
            let collector = TemporaryPathDeclarationCollector(
                module: sourceFile.moduleName,
                localEvidence: localEvidence
            )
            collector.walk(sourceFile.tree)
            for declaration in collector.factories {
                let key = Key(
                    module: declaration.module,
                    owner: declaration.owner,
                    name: declaration.name
                )
                collectedFactories[key, default: []].append(Candidate(
                    argumentLabels: declaration.argumentLabels,
                    defaultedParameterIndices: declaration.defaultedParameterIndices,
                    provenTemporary: declaration.provenTemporary
                ))
            }
            for declaration in collector.properties {
                let key = Key(
                    module: declaration.module,
                    owner: declaration.owner,
                    name: declaration.name
                )
                collectedProperties[key, default: []].append(declaration.provenTemporary)
            }
        }
        factoryCandidates = collectedFactories
        propertyCandidates = collectedProperties
    }

    func provesTemporaryFactory(
        _ call: FunctionCallExprSyntax,
        module: String
    ) -> Bool {
        guard let owner = Self.nominalOwner(containing: Syntax(call)),
              let name = Self.calledName(call.calledExpression),
              let matching = factoryCandidates[
                  Key(module: module, owner: owner, name: name)
              ] else {
            return false
        }
        let viable = matching.filter { $0.accepts(call.arguments) }
        return !viable.isEmpty && viable.allSatisfy(\.provenTemporary)
    }

    func provesTemporaryProperty(owner: String, name: String, module: String) -> Bool {
        guard let matching = propertyCandidates[
            Key(module: module, owner: owner, name: name)
        ] else {
            return false
        }
        return !matching.isEmpty && matching.allSatisfy { $0 }
    }

    fileprivate static func nominalOwner(containing syntax: Syntax) -> String? {
        var current: Syntax? = syntax.parent
        while let node = current {
            if let declaration = node.as(ExtensionDeclSyntax.self) {
                return declaration.extendedType.trimmedDescription
            }
            if let declaration = node.as(ClassDeclSyntax.self) {
                return declaration.name.text
            }
            if let declaration = node.as(StructDeclSyntax.self) {
                return declaration.name.text
            }
            if let declaration = node.as(EnumDeclSyntax.self) {
                return declaration.name.text
            }
            if let declaration = node.as(ActorDeclSyntax.self) {
                return declaration.name.text
            }
            current = node.parent
        }
        return nil
    }

    private static func calledName(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text
        }
        guard let member = expression.as(MemberAccessExprSyntax.self) else { return nil }
        let base = member.base?.trimmedDescription
        guard base == nil || base == "self" || base == "Self" else { return nil }
        return member.declName.baseName.text
    }
}

private final class TemporaryPathDeclarationCollector: SyntaxVisitor {
    struct FactoryDeclaration {
        let module: String
        let owner: String
        let name: String
        let argumentLabels: [String?]
        let defaultedParameterIndices: Set<Int>
        let provenTemporary: Bool
    }

    struct PropertyDeclaration {
        let module: String
        let owner: String
        let name: String
        let provenTemporary: Bool
    }

    private let module: String
    private let localEvidence: TemporaryPathEvidence
    private(set) var factories: [FactoryDeclaration] = []
    private(set) var properties: [PropertyDeclaration] = []

    init(module: String, localEvidence: TemporaryPathEvidence) {
        self.module = module
        self.localEvidence = localEvidence
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let isFileBounded = node.modifiers.contains {
            $0.name.text == "private" || $0.name.text == "fileprivate"
        }
        guard !isFileBounded,
              let owner = TemporaryPathProjectEvidence.nominalOwner(containing: Syntax(node)) else {
            return .visitChildren
        }
        let parameters = Array(node.signature.parameterClause.parameters)
        factories.append(FactoryDeclaration(
            module: module,
            owner: owner,
            name: node.name.text,
            argumentLabels: parameters.map {
                $0.firstName.text == "_" ? nil : $0.firstName.text
            },
            defaultedParameterIndices: Set(parameters.indices.filter {
                parameters[$0].defaultValue != nil
            }),
            provenTemporary: localEvidence.provesTemporaryFactory(node)
        ))
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        let isInaccessible = node.modifiers.contains {
            ["private", "fileprivate"].contains($0.name.text)
        }
        let isTypeProperty = node.modifiers.contains {
            ["class", "static"].contains($0.name.text)
        }
        guard !isInaccessible,
              !isTypeProperty,
              let owner = storedPropertyOwner(containing: Syntax(node)) else {
            return .visitChildren
        }
        for binding in node.bindings {
            guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
            let name = pattern.identifier.text
            properties.append(PropertyDeclaration(
                module: module,
                owner: owner,
                name: name,
                provenTemporary: localEvidence.provesTemporaryProperty(node, named: name)
            ))
        }
        return .visitChildren
    }

    private func storedPropertyOwner(containing syntax: Syntax) -> String? {
        var current = syntax.parent
        while let node = current {
            if node.is(FunctionDeclSyntax.self)
                || node.is(InitializerDeclSyntax.self)
                || node.is(ClosureExprSyntax.self) {
                return nil
            }
            if let declaration = node.as(ClassDeclSyntax.self) {
                return declaration.name.text
            }
            if let declaration = node.as(StructDeclSyntax.self) {
                return declaration.name.text
            }
            if let declaration = node.as(EnumDeclSyntax.self) {
                return declaration.name.text
            }
            if let declaration = node.as(ActorDeclSyntax.self) {
                return declaration.name.text
            }
            current = node.parent
        }
        return nil
    }
}
