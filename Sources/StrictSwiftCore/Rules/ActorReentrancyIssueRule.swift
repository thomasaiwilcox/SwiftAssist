import SwiftSyntax

/// Reports syntax-derived actor reentrancy leads whose events share a compatible path.
public final class ActorReentrancyIssueRule: Rule {
    public static let version = "1.1.0"

    public let id = "actor-reentrancy-issue"
    public let name = "Actor Reentrancy Issue"
    public let description =
        "Reports actor-state mutation followed by a branch-compatible suspension and later state access"
    public let category = RuleCategory.concurrency
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else { return [] }

        let inventory = ActorPropertyInventory()
        inventory.walk(sourceFile.tree)

        let analyzer = ActorReentrancyAnalyzer(
            sourceFile: sourceFile,
            severity: configuration.severity,
            propertiesByActor: inventory.propertiesByActor
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }
}

private final class ActorPropertyInventory: SyntaxVisitor {
    private(set) var propertiesByActor: [String: [Set<String>]] = [:]

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        propertiesByActor[node.name.text, default: []].append(
            Self.mutableProperties(in: node.memberBlock.members)
        )
        return .visitChildren
    }

    static func mutableProperties(in members: MemberBlockItemListSyntax) -> Set<String> {
        var properties: Set<String> = []
        for member in members {
            guard let declaration = member.decl.as(VariableDeclSyntax.self),
                  declaration.bindingSpecifier.text == "var",
                  !declaration.modifiers.contains(where: {
                      $0.name.tokenKind == .keyword(.static) ||
                          $0.name.tokenKind == .keyword(.class) ||
                          $0.name.tokenKind == .keyword(.nonisolated)
                  }) else { continue }
            for binding in declaration.bindings {
                if let identifier = binding.pattern.as(IdentifierPatternSyntax.self) {
                    properties.insert(identifier.identifier.text)
                }
            }
        }
        return properties
    }
}

private final class ActorReentrancyAnalyzer: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let propertiesByActor: [String: [Set<String>]]
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        propertiesByActor: [String: [Set<String>]]
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.propertiesByActor = propertiesByActor
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        analyze(
            members: node.memberBlock.members,
            actorName: node.name.text,
            properties: ActorPropertyInventory.mutableProperties(in: node.memberBlock.members)
        )
        return .visitChildren
    }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        let actorName = node.extendedType.trimmedDescription
        guard let matches = propertiesByActor[actorName], matches.count == 1,
              var properties = matches.first else { return .visitChildren }
        properties.formUnion(ActorPropertyInventory.mutableProperties(in: node.memberBlock.members))
        analyze(members: node.memberBlock.members, actorName: actorName, properties: properties)
        return .visitChildren
    }

    private func analyze(
        members: MemberBlockItemListSyntax,
        actorName: String,
        properties: Set<String>
    ) {
        guard !properties.isEmpty else { return }
        for member in members {
            guard let function = member.decl.as(FunctionDeclSyntax.self),
                  function.signature.effectSpecifiers?.asyncSpecifier != nil,
                  !function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) }),
                  let body = function.body else { continue }
            analyze(function: function, body: body, actorName: actorName, properties: properties)
        }
    }

    private func analyze(
        function: FunctionDeclSyntax,
        body: CodeBlockSyntax,
        actorName: String,
        properties: Set<String>
    ) {
        let shadows = LocalBindingCollector(function: function)
        shadows.walk(body)

        let collector = ActorStateEventCollector(
            actorProperties: properties,
            shadowedNames: shadows.names,
            functionBody: body
        )
        collector.walk(body)
        let events = collector.events.sorted(by: ActorStateEvent.isOrderedBefore)

        for (mutationIndex, mutation) in events.enumerated() {
            guard case .mutation(let property) = mutation.kind else { continue }
            for suspensionIndex in events.indices.dropFirst(mutationIndex + 1) {
                let suspension = events[suspensionIndex]
                guard case .suspension = suspension.kind,
                      ActorStateEvent.canFlow(from: mutation, to: suspension),
                      let access = events.dropFirst(suspensionIndex + 1).first(where: { candidate in
                          guard case .access(property) = candidate.kind,
                                candidate.enclosingSuspensionOffset != suspension.offset else { return false }
                          return ActorStateEvent.canFlow(from: mutation, to: candidate) &&
                              ActorStateEvent.canFlow(from: suspension, to: candidate)
                      }) else { continue }

                violations.append(
                    finding(
                        property: property,
                        mutation: mutation,
                        suspension: suspension,
                        access: access,
                        actorName: actorName,
                        functionName: function.name.text
                    )
                )
                break
            }
        }
    }

    private func finding(
        property: String,
        mutation: ActorStateEvent,
        suspension: ActorStateEvent,
        access: ActorStateEvent,
        actorName: String,
        functionName: String
    ) -> Violation {
        ViolationBuilder(
            ruleId: "actor-reentrancy-issue",
            category: .concurrency,
            location: sourceFile.location(of: mutation.node)
        )
        .message(
            "Actor state '\(property)' is mutated, then a branch-compatible await occurs " +
                "before a later access; reentrancy may invalidate the operation's assumptions"
        )
        .suggestFix(
            "Revalidate state after the await, use an operation token, or apply an explicitly " +
                "reviewed harden-actor-reentrancy@1 strategy"
        )
        .severity(severity)
        .matchedConstruct(mutation.node.trimmedDescription)
        .addRelatedLocation(sourceFile.location(of: suspension.node))
        .addRelatedLocation(sourceFile.location(of: access.node))
        .addSupportingContext(key: "actor", value: actorName)
        .addSupportingContext(key: "function", value: functionName)
        .addSupportingContext(key: "property", value: property)
        .addSupportingContext(key: "flowEvidence", value: "lexically-ordered, branch-compatible")
        .addSupportingContext(key: "analysisScope", value: "same async actor member")
        .addSupportingContext(key: "transformationRecipe", value: "harden-actor-reentrancy@1")
        .stableIdentityKey("\(actorName)|\(functionName)|\(property)|\(mutation.offset)")
        .build()
    }
}

private final class LocalBindingCollector: SyntaxVisitor {
    private(set) var names: Set<String>

    init(function: FunctionDeclSyntax) {
        names = Set(function.signature.parameterClause.parameters.compactMap { parameter in
            let name = parameter.secondName ?? parameter.firstName
            return name.text == "_" ? nil : name.text
        })
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            if let identifier = binding.pattern.as(IdentifierPatternSyntax.self) {
                names.insert(identifier.identifier.text)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
}

private struct ActorStateEvent {
    enum Kind {
        case mutation(String)
        case suspension
        case access(String)

        var ordering: Int {
            switch self {
            case .mutation: 0
            case .suspension: 1
            case .access: 2
            }
        }
    }

    struct BranchConstraint: Equatable {
        let key: String
        let arm: String
        let terminates: Bool
    }

    let kind: Kind
    let node: Syntax
    let offset: Int
    let enclosingSuspensionOffset: Int?
    let constraints: [BranchConstraint]

    static func isOrderedBefore(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.offset != rhs.offset { return lhs.offset < rhs.offset }
        return lhs.kind.ordering < rhs.kind.ordering
    }

    static func canFlow(from source: Self, to destination: Self) -> Bool {
        let destinationByKey = Dictionary(uniqueKeysWithValues: destination.constraints.map { ($0.key, $0) })
        for constraint in source.constraints {
            if let destinationConstraint = destinationByKey[constraint.key] {
                guard destinationConstraint.arm == constraint.arm else { return false }
            } else if constraint.terminates {
                return false
            }
        }
        return true
    }
}

private final class ActorStateEventCollector: SyntaxVisitor {
    private static let assignmentOperators: Set<String> = [
        "=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="
    ]
    private static let mutatingMethods: Set<String> = [
        "append", "insert", "remove", "removeAll", "removeFirst",
        "removeLast", "reserveCapacity", "sort", "shuffle", "swapAt", "updateValue"
    ]

    private let actorProperties: Set<String>
    private let shadowedNames: Set<String>
    private let functionBody: CodeBlockSyntax
    private(set) var events: [ActorStateEvent] = []

    init(
        actorProperties: Set<String>,
        shadowedNames: Set<String>,
        functionBody: CodeBlockSyntax
    ) {
        self.actorProperties = actorProperties
        self.shadowedNames = shadowedNames
        self.functionBody = functionBody
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        guard Self.assignmentOperators.contains(node.operator.trimmedDescription),
              let property = actorPropertyRoot(of: node.leftOperand) else { return .visitChildren }
        append(.mutation(property), node: Syntax(node))
        return .visitChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        for operatorIndex in elements.indices.dropFirst() {
            guard Self.isAssignmentOperator(elements[operatorIndex]),
                  let property = actorPropertyRoot(of: elements[operatorIndex - 1]) else { continue }
            append(.mutation(property), node: Syntax(elements[operatorIndex - 1]))
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              Self.mutatingMethods.contains(member.declName.baseName.text),
              let base = member.base,
              let property = actorPropertyRoot(of: base) else { return .visitChildren }
        append(.mutation(property), node: Syntax(node))
        return .visitChildren
    }

    override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
        append(.suspension, node: Syntax(node))
        return .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.text
        guard actorProperties.contains(name),
              !shadowedNames.contains(name),
              !isAssignmentTarget(Syntax(node)) else { return .visitChildren }
        append(.access(name), node: Syntax(node))
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self",
              actorProperties.contains(node.declName.baseName.text),
              !isAssignmentTarget(Syntax(node)) else { return .visitChildren }
        append(.access(node.declName.baseName.text), node: Syntax(node))
        return .visitChildren
    }

    private func append(_ kind: ActorStateEvent.Kind, node: Syntax) {
        events.append(
            ActorStateEvent(
                kind: kind,
                node: node,
                offset: node.positionAfterSkippingLeadingTrivia.utf8Offset,
                enclosingSuspensionOffset: enclosingAwait(of: node)?.positionAfterSkippingLeadingTrivia.utf8Offset,
                constraints: branchConstraints(for: node)
            )
        )
    }

    private func actorPropertyRoot(of expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let name = reference.baseName.text
            return actorProperties.contains(name) && !shadowedNames.contains(name) ? name : nil
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            if member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self",
               actorProperties.contains(member.declName.baseName.text) {
                return member.declName.baseName.text
            }
            if let base = member.base { return actorPropertyRoot(of: base) }
        }
        if let optional = expression.as(OptionalChainingExprSyntax.self) {
            return actorPropertyRoot(of: optional.expression)
        }
        if let forced = expression.as(ForceUnwrapExprSyntax.self) {
            return actorPropertyRoot(of: forced.expression)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
            return actorPropertyRoot(of: subscriptCall.calledExpression)
        }
        return nil
    }

    private func isAssignmentTarget(_ node: Syntax) -> Bool {
        var current: Syntax? = node
        while let candidate = current, candidate.position >= functionBody.position {
            if let assignment = candidate.parent?.as(InfixOperatorExprSyntax.self),
               Self.assignmentOperators.contains(assignment.operator.trimmedDescription),
               assignment.leftOperand.position <= node.position,
               node.endPosition <= assignment.leftOperand.endPosition {
                return true
            }
            if let sequence = candidate.parent?.as(SequenceExprSyntax.self) {
                let elements = Array(sequence.elements)
                for operatorIndex in elements.indices.dropFirst()
                where Self.isAssignmentOperator(elements[operatorIndex]) {
                    let target = elements[operatorIndex - 1]
                    if target.position <= node.position, node.endPosition <= target.endPosition {
                        return true
                    }
                }
            }
            current = candidate.parent
        }
        return false
    }

    private func enclosingAwait(of node: Syntax) -> AwaitExprSyntax? {
        var current = node.parent
        while let candidate = current, candidate.position >= functionBody.position {
            if let awaitExpression = candidate.as(AwaitExprSyntax.self) { return awaitExpression }
            current = candidate.parent
        }
        return nil
    }

    private func branchConstraints(for node: Syntax) -> [ActorStateEvent.BranchConstraint] {
        let position = node.positionAfterSkippingLeadingTrivia
        var constraints: [ActorStateEvent.BranchConstraint] = []
        var current = node.parent

        while let candidate = current, candidate.position >= functionBody.position {
            if let ifExpression = candidate.as(IfExprSyntax.self) {
                let key = "if:\(ifExpression.positionAfterSkippingLeadingTrivia.utf8Offset)"
                if Self.contains(position, in: ifExpression.body) {
                    constraints.append(
                        .init(key: key, arm: "then", terminates: Self.terminates(ifExpression.body))
                    )
                } else if let elseBody = ifExpression.elseBody {
                    switch elseBody {
                    case .codeBlock(let block) where Self.contains(position, in: block):
                        constraints.append(.init(key: key, arm: "else", terminates: Self.terminates(block)))
                    case .ifExpr(let nested) where Self.contains(position, in: nested):
                        constraints.append(.init(key: key, arm: "else", terminates: false))
                    default:
                        break
                    }
                }
            } else if let guardStatement = candidate.as(GuardStmtSyntax.self),
                      Self.contains(position, in: guardStatement.body) {
                constraints.append(
                    .init(
                        key: "guard:\(guardStatement.positionAfterSkippingLeadingTrivia.utf8Offset)",
                        arm: "else",
                        terminates: true
                    )
                )
            } else if let switchCase = candidate.as(SwitchCaseSyntax.self) {
                constraints.append(
                    .init(
                        key: Self.enclosingSwitchKey(for: switchCase),
                        arm: String(switchCase.positionAfterSkippingLeadingTrivia.utf8Offset),
                        terminates: Self.terminates(switchCase.statements)
                    )
                )
            }
            current = candidate.parent
        }
        return constraints
    }

    private static func contains(_ position: AbsolutePosition, in node: some SyntaxProtocol) -> Bool {
        node.position <= position && position < node.endPosition
    }

    private static func isAssignmentOperator(_ expression: ExprSyntax) -> Bool {
        if expression.is(AssignmentExprSyntax.self) { return true }
        guard let binaryOperator = expression.as(BinaryOperatorExprSyntax.self) else { return false }
        return assignmentOperators.contains(binaryOperator.operator.trimmedDescription)
    }

    private static func terminates(_ block: CodeBlockSyntax) -> Bool {
        terminates(block.statements)
    }

    private static func terminates(_ statements: CodeBlockItemListSyntax) -> Bool {
        guard let last = statements.last else { return false }
        return last.item.is(ReturnStmtSyntax.self) || last.item.is(ThrowStmtSyntax.self)
    }

    private static func enclosingSwitchKey(for switchCase: SwitchCaseSyntax) -> String {
        var current = switchCase.parent
        while let candidate = current {
            if let switchExpression = candidate.as(SwitchExprSyntax.self) {
                return "switch:\(switchExpression.positionAfterSkippingLeadingTrivia.utf8Offset)"
            }
            current = candidate.parent
        }
        return "switch-case:\(switchCase.positionAfterSkippingLeadingTrivia.utf8Offset)"
    }
}
