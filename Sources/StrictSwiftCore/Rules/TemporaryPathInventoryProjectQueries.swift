import SwiftSyntax

extension TemporaryPathInventory {
    func propertyKey(for node: VariableDeclSyntax, named name: String) -> ScopedName {
        ScopedName(scope: innermostScope(containing: Syntax(node)), name: name)
    }

    func directlyConstructedTypeName(
        ofInstanceNamed name: String,
        from scope: Int
    ) -> String? {
        guard let binding = nearestDeclaration(named: name, from: scope),
              let expressions = definitions[binding],
              !expressions.isEmpty else {
            return nil
        }
        let names = expressions.compactMap { scopedExpression in
            unwrappedCall(scopedExpression.expression).map {
                calledName($0.calledExpression)
            }
        }
        guard names.count == expressions.count, Set(names).count == 1 else { return nil }
        return names.first
    }
}
