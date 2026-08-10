import Foundation
import SwiftSyntax

/// Conservative, scope-aware evidence that a URL or path is rooted in temporary storage.
///
/// The index reaches a fixed point over local declarations, property assignments, and
/// helper-function returns. Identifier lookup follows lexical scopes and stops at the
/// nearest declaration, so a temporary `root` in one test cannot bless an unrelated
/// `root` elsewhere in the file.
struct TemporaryPathEvidence {
    private struct ProvenPaths: Equatable {
        var names: Set<ScopedName> = []
        var factories: Set<ScopedName> = []
        var tupleMembers: Set<TupleFactoryMember> = []
    }

    private let inventory: TemporaryPathInventory
    private let temporaryNames: Set<ScopedName>
    private let temporaryFactories: Set<ScopedName>
    private let temporaryTupleMembers: Set<TupleFactoryMember>
    private let projectEvidence: TemporaryPathProjectEvidence?
    private let module: String

    init(
        tree: SourceFileSyntax,
        projectEvidence: TemporaryPathProjectEvidence? = nil,
        module: String = ""
    ) {
        let inventory = TemporaryPathInventory()
        inventory.walk(tree)
        inventory.finalizeRelationships()

        let localPaths = Self.localFixedPoint(inventory: inventory)
        let names = projectEvidence.map {
            Self.projectNamesFixedPoint(
                inventory: inventory,
                localPaths: localPaths,
                projectEvidence: $0,
                module: module
            )
        } ?? localPaths.names

        self.inventory = inventory
        temporaryNames = names
        temporaryFactories = localPaths.factories
        temporaryTupleMembers = localPaths.tupleMembers
        self.projectEvidence = projectEvidence
        self.module = module
    }

    func provesTemporary(_ expression: ExprSyntax) -> Bool {
        Self.isTemporaryDerived(
            expression,
            from: inventory.innermostScope(containing: Syntax(expression)),
            inventory: inventory,
            names: temporaryNames,
            factories: temporaryFactories,
            tupleMembers: temporaryTupleMembers,
            projectEvidence: projectEvidence,
            module: module
        )
    }

    func provesTemporaryFactory(_ node: FunctionDeclSyntax) -> Bool {
        temporaryFactories.contains(inventory.factoryKey(for: node))
    }

    func provesTemporaryProperty(_ node: VariableDeclSyntax, named name: String) -> Bool {
        temporaryNames.contains(inventory.propertyKey(for: node, named: name))
    }

    private static func localFixedPoint(inventory: TemporaryPathInventory) -> ProvenPaths {
        var paths = ProvenPaths()
        while true {
            let previous = paths
            paths.names.formUnion(provenKeys(inventory.definitions, inventory: inventory, paths: paths))
            paths.factories.formUnion(provenKeys(inventory.functionReturns, inventory: inventory, paths: paths))
            paths.tupleMembers.formUnion(provenKeys(inventory.tupleMemberReturns, inventory: inventory, paths: paths))
            if paths == previous { return paths }
        }
    }

    private static func projectNamesFixedPoint(
        inventory: TemporaryPathInventory,
        localPaths: ProvenPaths,
        projectEvidence: TemporaryPathProjectEvidence,
        module: String
    ) -> Set<ScopedName> {
        var paths = localPaths
        while true {
            let previous = paths.names
            paths.names.formUnion(provenKeys(
                inventory.definitions,
                inventory: inventory,
                paths: paths,
                projectEvidence: projectEvidence,
                module: module
            ))
            if paths.names == previous { return paths.names }
        }
    }

    private static func provenKeys<Key: Hashable>(
        _ expressions: [Key: [ScopedExpression]],
        inventory: TemporaryPathInventory,
        paths: ProvenPaths,
        projectEvidence: TemporaryPathProjectEvidence? = nil,
        module: String = ""
    ) -> Set<Key> {
        Set(expressions.compactMap { key, values in
            guard !values.isEmpty,
                  values.allSatisfy({ value in
                      isTemporaryDerived(
                          value.expression,
                          from: value.scope,
                          inventory: inventory,
                          names: paths.names,
                          factories: paths.factories,
                          tupleMembers: paths.tupleMembers,
                          projectEvidence: projectEvidence,
                          module: module
                      )
                  }) else {
                return nil
            }
            return key
        })
    }

    private static func isTemporaryDerived(
        _ expression: ExprSyntax,
        from scope: Int,
        inventory: TemporaryPathInventory,
        names: Set<ScopedName>,
        factories: Set<ScopedName>,
        tupleMembers: Set<TupleFactoryMember>,
        projectEvidence: TemporaryPathProjectEvidence?,
        module: String
    ) -> Bool {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return inventory.nearestDeclaration(named: reference.baseName.text, from: scope)
                .map(names.contains) ?? false
        }
        if let literal = expression.as(StringLiteralExprSyntax.self) {
            return isTemporaryLiteral(
                literal,
                scope: scope,
                inventory: inventory,
                names: names,
                factories: factories,
                tupleMembers: tupleMembers,
                projectEvidence: projectEvidence,
                module: module
            )
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return isTemporaryMember(
                member,
                scope: scope,
                inventory: inventory,
                names: names,
                factories: factories,
                tupleMembers: tupleMembers,
                projectEvidence: projectEvidence,
                module: module
            )
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return isTemporaryCall(
                call,
                scope: scope,
                inventory: inventory,
                names: names,
                factories: factories,
                tupleMembers: tupleMembers,
                projectEvidence: projectEvidence,
                module: module
            )
        }
        if let ternary = expression.as(TernaryExprSyntax.self) {
            return isTemporaryDerived(
                ternary.thenExpression,
                from: scope,
                inventory: inventory,
                names: names,
                factories: factories,
                tupleMembers: tupleMembers,
                projectEvidence: projectEvidence,
                module: module
            ) && isTemporaryDerived(
                ternary.elseExpression,
                from: scope,
                inventory: inventory,
                names: names,
                factories: factories,
                tupleMembers: tupleMembers,
                projectEvidence: projectEvidence,
                module: module
            )
        }
        if let wrapped = wrappedExpression(expression) {
            return isTemporaryDerived(
                wrapped,
                from: scope,
                inventory: inventory,
                names: names,
                factories: factories,
                tupleMembers: tupleMembers,
                projectEvidence: projectEvidence,
                module: module
            )
        }
        return false
    }

    private static func isTemporaryLiteral(
        _ literal: StringLiteralExprSyntax,
        scope: Int,
        inventory: TemporaryPathInventory,
        names: Set<ScopedName>,
        factories: Set<ScopedName>,
        tupleMembers: Set<TupleFactoryMember>,
        projectEvidence: TemporaryPathProjectEvidence?,
        module: String
    ) -> Bool {
        let value = literal.trimmedDescription.lowercased()
        if value == "\"/tmp\""
            || value.hasPrefix("\"/tmp/")
            || value == "\"/private/tmp\""
            || value.hasPrefix("\"/private/tmp/") {
            return true
        }

        let interpolations = literal.segments.compactMap {
            $0.as(ExpressionSegmentSyntax.self)
        }
        guard interpolations.count == 1,
              let interpolation = interpolations.first,
              interpolation.expressions.count == 1,
              let expression = interpolation.expressions.first?.expression else {
            return false
        }
        var reachedInterpolation = false
        var staticSuffix = ""
        for segment in literal.segments {
            if segment.is(ExpressionSegmentSyntax.self) {
                reachedInterpolation = true
            } else if let text = segment.as(StringSegmentSyntax.self)?.content.text {
                guard reachedInterpolation || text.isEmpty else { return false }
                if reachedInterpolation { staticSuffix += text }
            }
        }
        guard !staticSuffix.components(separatedBy: "/").contains("..") else {
            return false
        }
        return isTemporaryDerived(
            expression,
            from: scope,
            inventory: inventory,
            names: names,
            factories: factories,
            tupleMembers: tupleMembers,
            projectEvidence: projectEvidence,
            module: module
        )
    }

    private static func isTemporaryMember(
        _ member: MemberAccessExprSyntax,
        scope: Int,
        inventory: TemporaryPathInventory,
        names: Set<ScopedName>,
        factories: Set<ScopedName>,
        tupleMembers: Set<TupleFactoryMember>,
        projectEvidence: TemporaryPathProjectEvidence?,
        module: String
    ) -> Bool {
        let memberName = member.declName.baseName.text
        let baseDescription = member.base?.trimmedDescription ?? ""
        let knownTemporaryRoots = [
            "FileManager.default", "Foundation.FileManager.default",
            "URL", "Foundation.URL"
        ]
        if memberName.lowercased() == "temporarydirectory",
           knownTemporaryRoots.contains(baseDescription) {
            return true
        }
        if memberName == "temporaryDirectoryPath",
           ["String", "Swift.String"].contains(baseDescription) {
            return true
        }
        if let base = member.base?.as(DeclReferenceExprSyntax.self),
           inventory.provenTemporaryProperty(
               memberName,
               onInstanceNamed: base.baseName.text,
               from: scope,
               temporaryNames: names
           ) {
            return true
        }
        if let base = member.base?.as(DeclReferenceExprSyntax.self),
           inventory.provenTemporaryTupleMember(
               memberName,
               onInstanceNamed: base.baseName.text,
               from: scope,
               temporaryMembers: tupleMembers
           ) {
            return true
        }
        if let base = member.base?.as(DeclReferenceExprSyntax.self),
           let owner = inventory.directlyConstructedTypeName(
               ofInstanceNamed: base.baseName.text,
               from: scope
           ),
           projectEvidence?.provesTemporaryProperty(
               owner: owner,
               name: memberName,
               module: module
           ) == true {
            return true
        }
        guard ["path", "relativePath", "standardizedFileURL"].contains(memberName),
              let base = member.base else {
            return false
        }
        return isTemporaryDerived(
            base,
            from: scope,
            inventory: inventory,
            names: names,
            factories: factories,
            tupleMembers: tupleMembers,
            projectEvidence: projectEvidence,
            module: module
        )
    }

    private static func isTemporaryCall(
        _ call: FunctionCallExprSyntax,
        scope: Int,
        inventory: TemporaryPathInventory,
        names: Set<ScopedName>,
        factories: Set<ScopedName>,
        tupleMembers: Set<TupleFactoryMember>,
        projectEvidence: TemporaryPathProjectEvidence?,
        module: String
    ) -> Bool {
        let calledName = inventory.calledName(call.calledExpression)
        if calledName == "NSTemporaryDirectory" && call.arguments.isEmpty {
            return true
        }
        if let factory = inventory.nearestFactory(named: calledName, from: scope),
           factories.contains(factory) {
            return true
        }
        if projectEvidence?.provesTemporaryFactory(call, module: module) == true {
            return true
        }
        if ["URL", "NSURL"].contains(calledName),
           let path = call.arguments.first(where: {
               ["fileURLWithPath", "filePath"].contains($0.label?.text ?? "")
           })?.expression,
           isTemporaryDerived(
               path,
               from: scope,
               inventory: inventory,
               names: names,
               factories: factories,
               tupleMembers: tupleMembers,
               projectEvidence: projectEvidence,
               module: module
           ) {
            return true
        }
        let pathMethods = [
            "appendingPathComponent", "appendingPathExtension", "appending",
            "deletingLastPathComponent", "deletingPathExtension",
            "resolvingSymlinksInPath", "standardizedFileURL"
        ]
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let base = member.base,
              pathMethods.contains(member.declName.baseName.text) else {
            return false
        }
        return isTemporaryDerived(
            base,
            from: scope,
            inventory: inventory,
            names: names,
            factories: factories,
            tupleMembers: tupleMembers,
            projectEvidence: projectEvidence,
            module: module
        )
    }

    private static func wrappedExpression(_ expression: ExprSyntax) -> ExprSyntax? {
        if let value = expression.as(TryExprSyntax.self)?.expression { return value }
        if let value = expression.as(AwaitExprSyntax.self)?.expression { return value }
        if let value = expression.as(ForceUnwrapExprSyntax.self)?.expression { return value }
        return expression.as(AsExprSyntax.self)?.expression
    }
}
