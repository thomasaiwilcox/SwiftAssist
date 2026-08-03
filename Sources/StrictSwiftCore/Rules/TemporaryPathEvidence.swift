import Foundation
import SwiftSyntax

/// Conservative, scope-aware evidence that a URL or path is rooted in temporary storage.
///
/// The index reaches a fixed point over local declarations, property assignments, and
/// helper-function returns. Identifier lookup follows lexical scopes and stops at the
/// nearest declaration, so a temporary `root` in one test cannot bless an unrelated
/// `root` elsewhere in the file.
struct TemporaryPathEvidence {
    private let inventory: TemporaryPathInventory
    private let temporaryNames: Set<ScopedName>
    private let temporaryFactories: Set<ScopedName>

    init(tree: SourceFileSyntax) {
        let inventory = TemporaryPathInventory()
        inventory.walk(tree)
        inventory.finalizeRelationships()

        var names: Set<ScopedName> = []
        var factories: Set<ScopedName> = []
        var changed = true
        while changed {
            changed = false

            for (key, definitions) in inventory.definitions
            where !definitions.isEmpty && definitions.allSatisfy({ definition in
                Self.isTemporaryDerived(
                    definition.expression,
                    from: definition.scope,
                    inventory: inventory,
                    names: names,
                    factories: factories
                )
            }) {
                changed = names.insert(key).inserted || changed
            }

            for (key, returns) in inventory.functionReturns
            where !returns.isEmpty && returns.allSatisfy({ returned in
                Self.isTemporaryDerived(
                    returned.expression,
                    from: returned.scope,
                    inventory: inventory,
                    names: names,
                    factories: factories
                )
            }) {
                changed = factories.insert(key).inserted || changed
            }
        }

        self.inventory = inventory
        temporaryNames = names
        temporaryFactories = factories
    }

    func provesTemporary(_ expression: ExprSyntax) -> Bool {
        Self.isTemporaryDerived(
            expression,
            from: inventory.innermostScope(containing: Syntax(expression)),
            inventory: inventory,
            names: temporaryNames,
            factories: temporaryFactories
        )
    }

    private static func isTemporaryDerived(
        _ expression: ExprSyntax,
        from scope: Int,
        inventory: TemporaryPathInventory,
        names: Set<ScopedName>,
        factories: Set<ScopedName>
    ) -> Bool {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return inventory.nearestDeclaration(named: reference.baseName.text, from: scope)
                .map(names.contains) ?? false
        }
        if let literal = expression.as(StringLiteralExprSyntax.self) {
            return isTemporaryLiteral(literal)
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return isTemporaryMember(
                member,
                scope: scope,
                inventory: inventory,
                names: names,
                factories: factories
            )
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return isTemporaryCall(
                call,
                scope: scope,
                inventory: inventory,
                names: names,
                factories: factories
            )
        }
        if let ternary = expression.as(TernaryExprSyntax.self) {
            return isTemporaryDerived(
                ternary.thenExpression,
                from: scope,
                inventory: inventory,
                names: names,
                factories: factories
            ) && isTemporaryDerived(
                ternary.elseExpression,
                from: scope,
                inventory: inventory,
                names: names,
                factories: factories
            )
        }
        if let wrapped = wrappedExpression(expression) {
            return isTemporaryDerived(
                wrapped,
                from: scope,
                inventory: inventory,
                names: names,
                factories: factories
            )
        }
        return false
    }

    private static func isTemporaryLiteral(_ literal: StringLiteralExprSyntax) -> Bool {
        let value = literal.trimmedDescription.lowercased()
        return value == "\"/tmp\""
            || value.hasPrefix("\"/tmp/")
            || value == "\"/private/tmp\""
            || value.hasPrefix("\"/private/tmp/")
    }

    private static func isTemporaryMember(
        _ member: MemberAccessExprSyntax,
        scope: Int,
        inventory: TemporaryPathInventory,
        names: Set<ScopedName>,
        factories: Set<ScopedName>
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
        if let base = member.base?.as(DeclReferenceExprSyntax.self),
           inventory.provenTemporaryProperty(
               memberName,
               onInstanceNamed: base.baseName.text,
               from: scope,
               temporaryNames: names
           ) {
            return true
        }
        guard ["path", "relativePath"].contains(memberName),
              let base = member.base else {
            return false
        }
        return isTemporaryDerived(
            base,
            from: scope,
            inventory: inventory,
            names: names,
            factories: factories
        )
    }

    private static func isTemporaryCall(
        _ call: FunctionCallExprSyntax,
        scope: Int,
        inventory: TemporaryPathInventory,
        names: Set<ScopedName>,
        factories: Set<ScopedName>
    ) -> Bool {
        let calledName = inventory.calledName(call.calledExpression)
        if calledName == "NSTemporaryDirectory" && call.arguments.isEmpty {
            return true
        }
        if let factory = inventory.nearestFactory(named: calledName, from: scope),
           factories.contains(factory) {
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
               factories: factories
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
            factories: factories
        )
    }

    private static func wrappedExpression(_ expression: ExprSyntax) -> ExprSyntax? {
        if let value = expression.as(TryExprSyntax.self)?.expression { return value }
        if let value = expression.as(AwaitExprSyntax.self)?.expression { return value }
        if let value = expression.as(ForceUnwrapExprSyntax.self)?.expression { return value }
        return expression.as(AsExprSyntax.self)?.expression
    }
}

private struct ScopedName: Hashable {
    let scope: Int
    let name: String
}

private struct ScopedExpression {
    let scope: Int
    let expression: ExprSyntax
}

private struct ScopedCall {
    let scope: Int
    let name: String
    let arguments: [LabeledExprSyntax]
    let canResolvePrivateCallable: Bool
}

private struct PathParameter {
    let localName: String
    let index: Int
}

private struct PrivateCallable {
    let functionScope: Int
    let argumentLabels: [String?]
    let parameterTypes: [String]
    let defaultedParameterIndices: Set<Int>
    let parameters: [PathParameter]
}

private struct InitializerCallable {
    let functionScope: Int
    let labels: [String?]
    let pathParameters: [PathParameter]
}

private enum TemporaryPathScopeKind {
    case lexical
    case nominal
}

private final class TemporaryPathInventory: SyntaxVisitor {
    static let fileScope = -1

    var definitions: [ScopedName: [ScopedExpression]] = [:]
    var functionReturns: [ScopedName: [ScopedExpression]] = [:]
    private var declarations: Set<ScopedName> = []
    private var factories: Set<ScopedName> = []
    private var nominalDeclarations: [ScopedName: [Int]] = [:]
    private var fileBoundedNominals: Set<Int> = []
    private var functionReturnTypes: [ScopedName: String] = [:]
    private var privateCallables: [ScopedName: [PrivateCallable]] = [:]
    private var initializers: [Int: [InitializerCallable]] = [:]
    private var calls: [ScopedCall] = []
    private var parents: [Int: Int] = [:]
    private var scopeKinds: [Int: TemporaryPathScopeKind] = [:]

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        registerNominal(
            named: node.name.text,
            syntax: Syntax(node),
            isFileBounded: hasFileBoundedAccess(node.modifiers)
        )
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        registerNominal(
            named: node.name.text,
            syntax: Syntax(node),
            isFileBounded: hasFileBoundedAccess(node.modifiers)
        )
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        registerNominal(
            named: node.name.text,
            syntax: Syntax(node),
            isFileBounded: hasFileBoundedAccess(node.modifiers)
        )
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        registerNominal(
            named: node.name.text,
            syntax: Syntax(node),
            isFileBounded: hasFileBoundedAccess(node.modifiers)
        )
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        let scope = innermostScope(containing: Syntax(node))
        for binding in node.bindings {
            guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
            let key = ScopedName(scope: scope, name: pattern.identifier.text)
            declarations.insert(key)
            if let value = binding.initializer?.value {
                definitions[key, default: []].append(
                    ScopedExpression(
                        scope: innermostScope(containing: Syntax(value)),
                        expression: value
                    )
                )
            }
        }
        return .visitChildren
    }

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        guard let pattern = node.pattern.as(IdentifierPatternSyntax.self),
              let sequence = node.sequence.as(ArrayExprSyntax.self),
              !sequence.elements.isEmpty else {
            return .visitChildren
        }
        let scope = innermostScope(containing: Syntax(node.body))
        let key = ScopedName(scope: scope, name: pattern.identifier.text)
        declarations.insert(key)
        for element in sequence.elements {
            definitions[key, default: []].append(
                ScopedExpression(
                    scope: innermostScope(containing: Syntax(element.expression)),
                    expression: element.expression
                )
            )
        }
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.operator.is(AssignmentExprSyntax.self),
              let name = assignedName(node.leftOperand) else {
            return .visitChildren
        }
        recordAssignment(name: name, left: node.leftOperand, right: node.rightOperand)
        return .visitChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        guard elements.count == 3,
              elements[1].is(AssignmentExprSyntax.self),
              let name = assignedName(elements[0]) else {
            return .visitChildren
        }
        recordAssignment(name: name, left: elements[0], right: elements[2])
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let functionScope = scopeIdentifier(for: Syntax(node), kind: .lexical)
        registerScopeChain(containing: Syntax(node))
        let callableScope = parents[functionScope] ?? Self.fileScope
        let key = ScopedName(scope: callableScope, name: node.name.text)
        if let returnType = node.signature.returnClause?.type.trimmedDescription {
            functionReturnTypes[key] = returnType
            if isPathType(returnType) {
                factories.insert(key)
            }
        }

        let isFileBounded = node.modifiers.contains {
            $0.name.text == "private" || $0.name.text == "fileprivate"
        }
        if isFileBounded {
            let signatureParameters = Array(node.signature.parameterClause.parameters)
            let parameters = signatureParameters.enumerated().compactMap {
                index, parameter -> PathParameter? in
                guard isPathType(parameter.type.trimmedDescription) else { return nil }
                let localName = parameter.secondName?.text ?? parameter.firstName.text
                guard localName != "_" else { return nil }
                declarations.insert(ScopedName(scope: functionScope, name: localName))
                return PathParameter(localName: localName, index: index)
            }
            if !parameters.isEmpty {
                privateCallables[key, default: []].append(
                    PrivateCallable(
                        functionScope: functionScope,
                        argumentLabels: signatureParameters.map {
                            $0.firstName.text == "_" ? nil : $0.firstName.text
                        },
                        parameterTypes: signatureParameters.map { $0.type.trimmedDescription },
                        defaultedParameterIndices: Set(signatureParameters.indices.filter {
                            signatureParameters[$0].defaultValue != nil
                        }),
                        parameters: parameters
                    )
                )
            }
        }

        if factories.contains(key),
           let statements = node.body?.statements,
           statements.count == 1,
           let item = statements.first,
           let expression = item.item.as(ExprSyntax.self) {
            functionReturns[key, default: []].append(
                ScopedExpression(
                    scope: innermostScope(containing: Syntax(expression)),
                    expression: expression
                )
            )
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        let initializerScope = scopeIdentifier(for: Syntax(node), kind: .lexical)
        registerScopeChain(containing: Syntax(node))
        guard let nominalScope = nearestNominalScope(from: initializerScope),
              fileBoundedNominals.contains(nominalScope) else {
            return .visitChildren
        }
        let parameters = Array(node.signature.parameterClause.parameters)
        let pathParameters = parameters.enumerated().compactMap {
            index, parameter -> PathParameter? in
            guard isPathType(parameter.type.trimmedDescription) else { return nil }
            let localName = parameter.secondName?.text ?? parameter.firstName.text
            guard localName != "_" else { return nil }
            declarations.insert(ScopedName(scope: initializerScope, name: localName))
            return PathParameter(localName: localName, index: index)
        }
        if !pathParameters.isEmpty {
            initializers[nominalScope, default: []].append(
                InitializerCallable(
                    functionScope: initializerScope,
                    labels: parameters.map {
                        $0.firstName.text == "_" ? nil : $0.firstName.text
                    },
                    pathParameters: pathParameters
                )
            )
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let name = calledName(node.calledExpression)
        if !name.isEmpty {
            calls.append(
                ScopedCall(
                    scope: innermostScope(containing: Syntax(node)),
                    name: name,
                    arguments: Array(node.arguments),
                    canResolvePrivateCallable: canResolvePrivateCallable(node.calledExpression)
                )
            )
        }
        return .visitChildren
    }

    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
        guard let expression = node.expression,
              let function = nearestFunction(containing: Syntax(node)) else {
            return .visitChildren
        }
        let functionScope = scopeIdentifier(for: Syntax(function), kind: .lexical)
        registerScopeChain(containing: Syntax(function))
        let key = ScopedName(
            scope: parents[functionScope] ?? Self.fileScope,
            name: function.name.text
        )
        guard factories.contains(key) else { return .visitChildren }
        functionReturns[key, default: []].append(
            ScopedExpression(
                scope: innermostScope(containing: Syntax(expression)),
                expression: expression
            )
        )
        return .visitChildren
    }

    func innermostScope(containing syntax: Syntax) -> Int {
        registerScopeChain(containing: syntax).first ?? Self.fileScope
    }

    func nearestDeclaration(named name: String, from scope: Int) -> ScopedName? {
        firstVisible(named: name, from: scope, in: declarations)
    }

    func nearestFactory(named name: String, from scope: Int) -> ScopedName? {
        firstVisible(named: name, from: scope, in: factories)
    }

    func calledName(_ expression: ExprSyntax) -> String {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return member.declName.baseName.text
        }
        return ""
    }

    private func canResolvePrivateCallable(_ expression: ExprSyntax) -> Bool {
        if expression.is(DeclReferenceExprSyntax.self) {
            return true
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            let base = member.base?.trimmedDescription
            return base == "self" || base == "Self"
        }
        return false
    }

    func provenTemporaryProperty(
        _ property: String,
        onInstanceNamed instance: String,
        from scope: Int,
        temporaryNames: Set<ScopedName>
    ) -> Bool {
        let nominalScope: Int?
        if instance == "self" || instance == "Self" {
            nominalScope = nearestNominalScope(from: scope)
        } else {
            nominalScope = nominalType(ofInstanceNamed: instance, from: scope)
        }
        guard let nominalScope else { return false }
        return temporaryNames.contains(ScopedName(scope: nominalScope, name: property))
    }

    func finalizeRelationships() {
        resolveInitializerParameterDefinitions()
        resolveConstructorDefinitions()
        resolvePrivateParameterDefinitions()
    }

    private func resolveInitializerParameterDefinitions() {
        for call in calls {
            guard let nominalScope = nearestNominal(named: call.name, from: call.scope),
                  let candidates = initializers[nominalScope] else {
                continue
            }
            let argumentLabels = call.arguments.map { $0.label?.text }
            let matches = candidates.filter {
                $0.labels == argumentLabels && $0.labels.count == call.arguments.count
            }
            guard matches.count == 1, let initializer = matches.first else { continue }
            for parameter in initializer.pathParameters {
                let expression = call.arguments[parameter.index].expression
                let key = ScopedName(
                    scope: initializer.functionScope,
                    name: parameter.localName
                )
                definitions[key, default: []].append(
                    ScopedExpression(
                        scope: innermostScope(containing: Syntax(expression)),
                        expression: expression
                    )
                )
            }
        }
    }

    private func resolveConstructorDefinitions() {
        for call in calls {
            guard let nominalScope = nearestNominal(named: call.name, from: call.scope) else {
                continue
            }
            for argument in call.arguments {
                guard let label = argument.label?.text else { continue }
                let property = ScopedName(scope: nominalScope, name: label)
                guard declarations.contains(property) else { continue }
                definitions[property, default: []].append(
                    ScopedExpression(
                        scope: innermostScope(containing: Syntax(argument.expression)),
                        expression: argument.expression
                    )
                )
            }
        }
    }

    private func resolvePrivateParameterDefinitions() {
        let callableKeys = Set(privateCallables.keys)
        var callsByCallable: [ScopedName: [ScopedCall]] = [:]
        for call in calls where call.canResolvePrivateCallable {
            guard let key = firstVisible(named: call.name, from: call.scope, in: callableKeys) else {
                continue
            }
            callsByCallable[key, default: []].append(call)
        }

        for (key, callables) in privateCallables {
            guard let candidateCalls = callsByCallable[key], !candidateCalls.isEmpty else { continue }
            for callable in callables {
                let resolvedCalls = candidateCalls.compactMap { call -> (ScopedCall, [Int: Int])? in
                    guard let bindings = argumentBindings(for: call, callable: callable) else {
                        return nil
                    }
                    return (call, bindings)
                }
                guard !resolvedCalls.isEmpty else { continue }

                for parameter in callable.parameters {
                    let expressions = resolvedCalls.compactMap { call, bindings -> ExprSyntax? in
                        guard let argumentIndex = bindings[parameter.index] else { return nil }
                        return call.arguments[argumentIndex].expression
                    }
                    guard expressions.count == resolvedCalls.count else { continue }
                    let parameterKey = ScopedName(
                        scope: callable.functionScope,
                        name: parameter.localName
                    )
                    for expression in expressions {
                        definitions[parameterKey, default: []].append(
                            ScopedExpression(
                                scope: innermostScope(containing: Syntax(expression)),
                                expression: expression
                            )
                        )
                    }
                }
            }
        }
    }

    /// Maps declaration parameter indices to call argument indices using Swift's
    /// external labels. This preserves the binding when a defaulted parameter is
    /// omitted before a required labeled path parameter. When overload identity
    /// remains ambiguous, the call is retained for every plausible candidate so
    /// path evidence can only become more conservative.
    private func argumentBindings(
        for call: ScopedCall,
        callable: PrivateCallable
    ) -> [Int: Int]? {
        guard callable.argumentLabels.count == callable.parameterTypes.count else { return nil }
        var bindings: [Int: Int] = [:]
        var nextUnlabeledParameter = 0

        for (argumentIndex, argument) in call.arguments.enumerated() {
            let parameterIndex: Int?
            if let label = argument.label?.text {
                let matches = callable.argumentLabels.indices.filter {
                    callable.argumentLabels[$0] == label && bindings[$0] == nil
                }
                parameterIndex = matches.count == 1 ? matches[0] : nil
            } else {
                while nextUnlabeledParameter < callable.argumentLabels.count,
                      callable.argumentLabels[nextUnlabeledParameter] != nil {
                    nextUnlabeledParameter += 1
                }
                parameterIndex = nextUnlabeledParameter < callable.argumentLabels.count
                    ? nextUnlabeledParameter
                    : nil
                nextUnlabeledParameter += 1
            }
            guard let parameterIndex else { return nil }
            if let argumentType = inferredSyntacticType(
                of: argument.expression,
                from: call.scope,
                visited: []
            ), !typesCanMatch(argumentType, callable.parameterTypes[parameterIndex]) {
                return nil
            }
            bindings[parameterIndex] = argumentIndex
        }

        let missingRequired = callable.argumentLabels.indices.contains {
            bindings[$0] == nil && !callable.defaultedParameterIndices.contains($0)
        }
        return missingRequired ? nil : bindings
    }

    private func typesCanMatch(_ argumentType: String, _ parameterType: String) -> Bool {
        let parameter = nominalName(from: parameterType)
        let discriminatedTypes: Set<String> = ["String", "Data"]
        return !discriminatedTypes.contains(parameter) || argumentType == parameter
    }

    private func inferredSyntacticType(
        of expression: ExprSyntax,
        from scope: Int,
        visited: Set<ScopedName>
    ) -> String? {
        if expression.is(StringLiteralExprSyntax.self) { return "String" }
        if let wrapped = expression.as(TryExprSyntax.self)?.expression
            ?? expression.as(AwaitExprSyntax.self)?.expression
            ?? expression.as(ForceUnwrapExprSyntax.self)?.expression {
            return inferredSyntacticType(of: wrapped, from: scope, visited: visited)
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.calledExpression.is(DeclReferenceExprSyntax.self) {
            let name = calledName(call.calledExpression)
            if ["String", "Data"].contains(name) { return name }
        }
        guard let reference = expression.as(DeclReferenceExprSyntax.self),
              let declaration = nearestDeclaration(named: reference.baseName.text, from: scope),
              !visited.contains(declaration),
              let values = definitions[declaration],
              !values.isEmpty else {
            return nil
        }
        var nextVisited = visited
        nextVisited.insert(declaration)
        let inferred = values.compactMap {
            inferredSyntacticType(of: $0.expression, from: $0.scope, visited: nextVisited)
        }
        guard inferred.count == values.count, Set(inferred).count == 1 else { return nil }
        return inferred.first
    }

    private func nominalType(ofInstanceNamed name: String, from scope: Int) -> Int? {
        guard let binding = nearestDeclaration(named: name, from: scope),
              let expressions = definitions[binding],
              !expressions.isEmpty else {
            return nil
        }
        let inferred = expressions.compactMap {
            inferNominalType(from: $0.expression, scope: $0.scope)
        }
        guard inferred.count == expressions.count,
              Set(inferred).count == 1 else {
            return nil
        }
        return inferred.first
    }

    private func inferNominalType(from expression: ExprSyntax, scope: Int) -> Int? {
        if let tryExpression = expression.as(TryExprSyntax.self) {
            return inferNominalType(from: tryExpression.expression, scope: scope)
        }
        if let awaitExpression = expression.as(AwaitExprSyntax.self) {
            return inferNominalType(from: awaitExpression.expression, scope: scope)
        }
        if let force = expression.as(ForceUnwrapExprSyntax.self) {
            return inferNominalType(from: force.expression, scope: scope)
        }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
        let name = calledName(call.calledExpression)
        if let nominal = nearestNominal(named: name, from: scope) {
            return nominal
        }
        let callableKeys = Set(functionReturnTypes.keys)
        guard let callable = firstVisible(named: name, from: scope, in: callableKeys),
              let returnType = functionReturnTypes[callable] else {
            return nil
        }
        return nearestNominal(named: nominalName(from: returnType), from: callable.scope)
    }

    private func nearestNominal(named name: String, from scope: Int) -> Int? {
        var current: Int? = scope
        while let candidateScope = current {
            let key = ScopedName(scope: candidateScope, name: name)
            if let matches = nominalDeclarations[key], matches.count == 1 {
                return matches[0]
            }
            current = candidateScope == Self.fileScope
                ? nil
                : parents[candidateScope] ?? Self.fileScope
        }
        return nil
    }

    private func registerNominal(
        named name: String,
        syntax: Syntax,
        isFileBounded: Bool
    ) {
        let nominalScope = scopeIdentifier(for: syntax, kind: .nominal)
        registerScopeChain(containing: syntax)
        let declarationScope = parents[nominalScope] ?? Self.fileScope
        nominalDeclarations[ScopedName(scope: declarationScope, name: name), default: []]
            .append(nominalScope)
        if isFileBounded {
            fileBoundedNominals.insert(nominalScope)
        }
    }

    private func hasFileBoundedAccess(_ modifiers: DeclModifierListSyntax) -> Bool {
        modifiers.contains {
            $0.name.text == "private" || $0.name.text == "fileprivate"
        }
    }

    private func isPathType(_ description: String) -> Bool {
        ["URL", "String", "NSString"].contains(nominalName(from: description))
    }

    private func nominalName(from description: String) -> String {
        description
            .trimmingCharacters(in: CharacterSet(charactersIn: "?! "))
            .split(separator: ".")
            .last
            .map(String.init) ?? description
    }

    private func firstVisible(
        named name: String,
        from scope: Int,
        in candidates: Set<ScopedName>
    ) -> ScopedName? {
        var current: Int? = scope
        while let candidateScope = current {
            let key = ScopedName(scope: candidateScope, name: name)
            if candidates.contains(key) { return key }
            current = candidateScope == Self.fileScope ? nil : parents[candidateScope] ?? Self.fileScope
        }
        return nil
    }

    private func recordAssignment(name: String, left: ExprSyntax, right: ExprSyntax) {
        let lexicalScope = innermostScope(containing: Syntax(left))
        let nominalScope = nearestNominalScope(from: lexicalScope)
        let explicitlyQualified = left.as(MemberAccessExprSyntax.self)?.base?.description
            .trimmingCharacters(in: .whitespacesAndNewlines) == "self"
        let nominalKey = nominalScope.map { ScopedName(scope: $0, name: name) }
        let hasLocalDeclaration = nearestDeclaration(named: name, from: lexicalScope).map {
            $0.scope != nominalScope
        } ?? false
        let targetScope: Int
        if let nominalKey,
           explicitlyQualified || (declarations.contains(nominalKey) && !hasLocalDeclaration) {
            targetScope = nominalKey.scope
        } else {
            targetScope = lexicalScope
            declarations.insert(ScopedName(scope: targetScope, name: name))
        }
        let key = ScopedName(scope: targetScope, name: name)
        definitions[key, default: []].append(
            ScopedExpression(
                scope: innermostScope(containing: Syntax(right)),
                expression: right
            )
        )
    }

    private func nearestNominalScope(from scope: Int) -> Int? {
        var current: Int? = scope
        while let candidate = current {
            if scopeKinds[candidate] == .nominal { return candidate }
            current = candidate == Self.fileScope ? nil : parents[candidate] ?? Self.fileScope
        }
        return nil
    }

    @discardableResult
    private func registerScopeChain(containing syntax: Syntax) -> [Int] {
        var chain: [(id: Int, kind: TemporaryPathScopeKind)] = []
        var cursor: Syntax? = syntax
        while let current = cursor {
            if let kind = scopeKind(of: current) {
                chain.append((scopeIdentifier(for: current, kind: kind), kind))
            }
            cursor = current.parent
        }
        chain.append((Self.fileScope, .lexical))

        for (index, scope) in chain.enumerated() {
            scopeKinds[scope.id] = scope.kind
            if index + 1 < chain.count {
                parents[scope.id] = chain[index + 1].id
            }
        }
        return chain.map(\.id)
    }

    private func scopeKind(of syntax: Syntax) -> TemporaryPathScopeKind? {
        if syntax.is(ClassDeclSyntax.self)
            || syntax.is(StructDeclSyntax.self)
            || syntax.is(ActorDeclSyntax.self)
            || syntax.is(EnumDeclSyntax.self)
            || syntax.is(ExtensionDeclSyntax.self) {
            return .nominal
        }
        if syntax.is(CodeBlockSyntax.self)
            || syntax.is(FunctionDeclSyntax.self)
            || syntax.is(InitializerDeclSyntax.self)
            || syntax.is(DeinitializerDeclSyntax.self)
            || syntax.is(ClosureExprSyntax.self) {
            return .lexical
        }
        return nil
    }

    private func scopeIdentifier(for syntax: Syntax, kind: TemporaryPathScopeKind) -> Int {
        syntax.positionAfterSkippingLeadingTrivia.utf8Offset
    }

    private func nearestFunction(containing syntax: Syntax) -> FunctionDeclSyntax? {
        var cursor = syntax.parent
        while let current = cursor {
            if let function = current.as(FunctionDeclSyntax.self) { return function }
            cursor = current.parent
        }
        return nil
    }

    private func assignedName(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return member.declName.baseName.text
        }
        return nil
    }
}
