import Foundation
import SwiftSyntax

final class TemporaryPathInventory: SyntaxVisitor {
    static let fileScope = -1

    var definitions: [ScopedName: [ScopedExpression]] = [:]
    var functionReturns: [ScopedName: [ScopedExpression]] = [:]
    var tupleMemberReturns: [TupleFactoryMember: [ScopedExpression]] = [:]
    private var declarations: Set<ScopedName> = []
    private var factories: Set<ScopedName> = []
    private var nominalDeclarations: [ScopedName: [Int]] = [:]
    private var fileBoundedNominals: Set<Int> = []
    private var functionReturnTypes: [ScopedName: String] = [:]
    private var privateCallables: [ScopedName: [PrivateCallable]] = [:]
    private var initializers: [Int: [InitializerCallable]] = [:]
    private var tupleFactoryElements: [ScopedName: [TupleFactoryElement]] = [:]
    private var invalidTupleFactories: Set<ScopedName> = []
    private var functionDeclarationCounts: [ScopedName: Int] = [:]
    private var nominalsWithExplicitInitializers: Set<Int> = []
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
            if let value = binding.initializer?.value,
               !value.is(NilLiteralExprSyntax.self) {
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
        functionDeclarationCounts[key, default: 0] += 1
        if functionDeclarationCounts[key, default: 0] > 1 {
            invalidTupleFactories.insert(key)
            removeTupleReturns(for: key)
        }
        if let returnType = node.signature.returnClause?.type.trimmedDescription {
            functionReturnTypes[key] = returnType
            if TemporaryPathTypeClassifier.isPath(returnType) {
                factories.insert(key)
            }
        }

        let isFileBounded = node.modifiers.contains {
            $0.name.text == "private" || $0.name.text == "fileprivate"
        }
        if isFileBounded {
            registerTupleFactory(node, key: key)
            let signatureParameters = Array(node.signature.parameterClause.parameters)
            let parameters = signatureParameters.enumerated().compactMap {
                index, parameter -> PathParameter? in
                guard TemporaryPathTypeClassifier.isPath(parameter.type.trimmedDescription) else {
                    return nil
                }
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
        if let statements = node.body?.statements,
           statements.count == 1,
           let item = statements.first,
           let expression = item.item.as(ExprSyntax.self) {
            recordTupleReturn(expression, for: key)
        }
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        let initializerScope = scopeIdentifier(for: Syntax(node), kind: .lexical)
        registerScopeChain(containing: Syntax(node))
        guard let nominalScope = nearestNominalScope(from: initializerScope) else {
            return .visitChildren
        }
        nominalsWithExplicitInitializers.insert(nominalScope)
        guard fileBoundedNominals.contains(nominalScope) else { return .visitChildren }
        let parameters = Array(node.signature.parameterClause.parameters)
        let pathParameters = parameters.enumerated().compactMap {
            index, parameter -> PathParameter? in
            guard TemporaryPathTypeClassifier.isPath(parameter.type.trimmedDescription) else {
                return nil
            }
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
        if factories.contains(key) {
            functionReturns[key, default: []].append(
                ScopedExpression(
                    scope: innermostScope(containing: Syntax(expression)),
                    expression: expression
                )
            )
        }
        recordTupleReturn(expression, for: key)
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

    func factoryKey(for node: FunctionDeclSyntax) -> ScopedName {
        let functionScope = scopeIdentifier(for: Syntax(node), kind: .lexical)
        registerScopeChain(containing: Syntax(node))
        return ScopedName(
            scope: parents[functionScope] ?? Self.fileScope,
            name: node.name.text
        )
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

    func provenTemporaryTupleMember(
        _ member: String,
        onInstanceNamed instance: String,
        from scope: Int,
        temporaryMembers: Set<TupleFactoryMember>
    ) -> Bool {
        guard let binding = nearestDeclaration(named: instance, from: scope),
              let expressions = definitions[binding],
              !expressions.isEmpty else {
            return false
        }
        return expressions.allSatisfy { definition in
            guard let call = unwrappedCall(definition.expression),
                  canResolvePrivateCallable(call.calledExpression),
                  let factory = nearestTupleFactory(
                      named: calledName(call.calledExpression),
                      from: definition.scope
                  ) else {
                return false
            }
            return temporaryMembers.contains(
                TupleFactoryMember(factory: factory, member: member)
            )
        }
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
            guard let nominalScope = nearestNominal(named: call.name, from: call.scope),
                  !nominalsWithExplicitInitializers.contains(nominalScope) else {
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
            var visitedDeclarations: Set<ScopedName> = []
            if let argumentType = inferredSyntacticType(
                of: argument.expression,
                from: call.scope,
                visited: &visitedDeclarations
            ), !TemporaryPathTypeClassifier.canMatch(
                argumentType,
                parameterType: callable.parameterTypes[parameterIndex]
            ) {
                return nil
            }
            bindings[parameterIndex] = argumentIndex
        }

        let missingRequired = callable.argumentLabels.indices.contains {
            bindings[$0] == nil && !callable.defaultedParameterIndices.contains($0)
        }
        return missingRequired ? nil : bindings
    }

    private func inferredSyntacticType(
        of expression: ExprSyntax,
        from scope: Int,
        visited: inout Set<ScopedName>
    ) -> String? {
        if expression.is(StringLiteralExprSyntax.self) { return "String" }
        if let wrapped = expression.as(TryExprSyntax.self)?.expression
            ?? expression.as(AwaitExprSyntax.self)?.expression
            ?? expression.as(ForceUnwrapExprSyntax.self)?.expression {
            return inferredSyntacticType(of: wrapped, from: scope, visited: &visited)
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
        visited.insert(declaration)
        defer { visited.remove(declaration) }

        var inferred: [String] = []
        inferred.reserveCapacity(values.count)
        for value in values {
            guard let type = inferredSyntacticType(
                of: value.expression,
                from: value.scope,
                visited: &visited
            ) else {
                return nil
            }
            inferred.append(type)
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
        return nearestNominal(
            named: TemporaryPathTypeClassifier.nominalName(from: returnType),
            from: callable.scope
        )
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

    private func nearestTupleFactory(named name: String, from scope: Int) -> ScopedName? {
        let validFactories = Set(tupleFactoryElements.keys).subtracting(invalidTupleFactories)
        return firstVisible(named: name, from: scope, in: validFactories)
    }

    private func registerTupleFactory(_ node: FunctionDeclSyntax, key: ScopedName) {
        guard let tuple = node.signature.returnClause?.type.as(TupleTypeSyntax.self) else { return }
        let elements = tuple.elements.enumerated().compactMap { index, element -> TupleFactoryElement? in
            let name = element.secondName?.text ?? element.firstName?.text
            guard let name,
                  name != "_",
                  TemporaryPathTypeClassifier.isPath(element.type.trimmedDescription) else {
                return nil
            }
            return TupleFactoryElement(index: index, member: name)
        }
        guard !elements.isEmpty else { return }
        if tupleFactoryElements.updateValue(elements, forKey: key) != nil {
            invalidTupleFactories.insert(key)
        }
    }

    private func recordTupleReturn(_ expression: ExprSyntax, for key: ScopedName) {
        guard let elements = tupleFactoryElements[key],
              !invalidTupleFactories.contains(key) else {
            return
        }
        guard let tuple = expression.as(TupleExprSyntax.self) else {
            invalidTupleFactories.insert(key)
            removeTupleReturns(for: key)
            return
        }
        let returned = Array(tuple.elements)
        guard elements.allSatisfy({ $0.index < returned.count }) else {
            invalidTupleFactories.insert(key)
            removeTupleReturns(for: key)
            return
        }
        for element in elements {
            let expression = returned[element.index].expression
            tupleMemberReturns[
                TupleFactoryMember(factory: key, member: element.member),
                default: []
            ].append(
                ScopedExpression(
                    scope: innermostScope(containing: Syntax(expression)),
                    expression: expression
                )
            )
        }
    }

    private func removeTupleReturns(for factory: ScopedName) {
        tupleMemberReturns = tupleMemberReturns.filter { $0.key.factory != factory }
    }

    func unwrappedCall(_ expression: ExprSyntax) -> FunctionCallExprSyntax? {
        if let call = expression.as(FunctionCallExprSyntax.self) { return call }
        if let wrapped = expression.as(TryExprSyntax.self)?.expression
            ?? expression.as(AwaitExprSyntax.self)?.expression
            ?? expression.as(ForceUnwrapExprSyntax.self)?.expression
            ?? expression.as(AsExprSyntax.self)?.expression {
            return unwrappedCall(wrapped)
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
        // Clearing an optional path removes a possible location; it does not
        // introduce a non-temporary one. Retain every concrete assignment so
        // mixed temporary/shared provenance remains conservative.
        guard !right.is(NilLiteralExprSyntax.self) else { return }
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
