import SwiftSyntax

struct ParsedConditionalConformance {
    let extendedTypeName: String
    let simpleExtendedTypeName: String
    let moduleName: String
    let protocolName: String
    let requirements: [WhereRequirement]
    let location: Location
}

final class ConditionalConformanceCollector: SyntaxVisitor {
    private let sourceFile: SourceFile
    private(set) var conformances: [ParsedConditionalConformance] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let inheritanceClause = node.inheritanceClause,
              let whereClause = node.genericWhereClause,
              let requirements = parseRequirements(whereClause) else {
            return .visitChildren
        }

        let extendedTypeName = node.extendedType.trimmedDescription
        let simpleExtendedTypeName = simpleTypeName(node.extendedType)
        let location = sourceFile.location(of: node)
        for inheritedType in inheritanceClause.inheritedTypes {
            conformances.append(
                ParsedConditionalConformance(
                    extendedTypeName: extendedTypeName,
                    simpleExtendedTypeName: simpleExtendedTypeName,
                    moduleName: sourceFile.moduleName,
                    protocolName: simpleTypeName(inheritedType.type),
                    requirements: requirements,
                    location: location
                )
            )
        }
        return .visitChildren
    }

    private func parseRequirements(_ clause: GenericWhereClauseSyntax) -> [WhereRequirement]? {
        var requirements: [WhereRequirement] = []
        for requirement in clause.requirements {
            switch requirement.requirement {
            case .conformanceRequirement(let conformance):
                requirements.append(
                    .conformance(
                        typeParam: conformance.leftType.trimmedDescription,
                        protocolName: conformance.rightType.trimmedDescription
                    )
                )
            case .sameTypeRequirement(let sameType):
                requirements.append(
                    .sameType(
                        typeParam: sameType.leftType.trimmedDescription,
                        concreteType: sameType.rightType.trimmedDescription
                    )
                )
            case .layoutRequirement:
                return nil
            }
        }
        return requirements.isEmpty ? nil : requirements
    }

    private func simpleTypeName(_ type: TypeSyntax) -> String {
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            return identifier.name.text
        }
        if let member = type.as(MemberTypeSyntax.self) {
            return member.name.text
        }
        return type.trimmedDescription
    }
}
