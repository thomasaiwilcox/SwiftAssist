import Foundation
import SwiftSyntax

final class OwnershipMemorySyntaxCollector: SyntaxAnyVisitor {
    private struct TypeContext {
        let id: String
        let name: String
        let qualifiedName: String
        let storedPropertyNames: Set<String>
        var storedPropertyIDs: [String: String]
        var storedPropertyKinds: [String: OwnershipNodeKind]
    }

    private struct FunctionContext {
        let id: String
        let name: String
        let qualifiedName: String
        var parameterIDs: [String: String]
        var shadowedParameterNames: Set<String>
        var localBindingNames: Set<String>
        var storedPropertyAliases: [String: String]
    }

    private let sourceFile: SourceFile
    private let projectRoot: URL
    private let relativePath: String
    private let semanticDeclarationUSRs: [String: String]
    private var typeStack: [TypeContext] = []
    private var functionStack: [FunctionContext] = []
    private(set) var nodes: [OwnershipNode] = []
    private(set) var edges: [OwnershipEdge] = []

    init(
        sourceFile: SourceFile,
        projectRoot: URL,
        semanticDeclarationUSRs: [String: String]
    ) {
        self.sourceFile = sourceFile
        self.projectRoot = projectRoot
        self.relativePath = WorkspaceLoader.relativePath(sourceFile.url, from: projectRoot)
        self.semanticDeclarationUSRs = semanticDeclarationUSRs
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        pushType(
            name: node.name.text,
            kind: .nominalType,
            typeName: "class",
            inheritanceClause: node.inheritanceClause,
            members: node.memberBlock.members,
            syntax: Syntax(node)
        )
        return .visitChildren
    }

    override func visitPost(_ node: ClassDeclSyntax) {
        _ = typeStack.popLast()
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        pushType(
            name: node.name.text,
            kind: .actor,
            typeName: "actor",
            inheritanceClause: node.inheritanceClause,
            members: node.memberBlock.members,
            syntax: Syntax(node)
        )
        return .visitChildren
    }

    override func visitPost(_ node: ActorDeclSyntax) {
        _ = typeStack.popLast()
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        pushType(
            name: node.name.text,
            kind: .nominalType,
            typeName: "struct",
            inheritanceClause: node.inheritanceClause,
            members: node.memberBlock.members,
            syntax: Syntax(node)
        )
        return .visitChildren
    }

    override func visitPost(_ node: StructDeclSyntax) {
        _ = typeStack.popLast()
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        pushType(
            name: node.name.text,
            kind: .nominalType,
            typeName: "enum",
            inheritanceClause: node.inheritanceClause,
            members: node.memberBlock.members,
            syntax: Syntax(node)
        )
        return .visitChildren
    }

    override func visitPost(_ node: EnumDeclSyntax) {
        _ = typeStack.popLast()
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        pushFunction(
            name: node.name.text,
            declarationSignature: node.signature.trimmedDescription,
            syntax: Syntax(node)
        )
        if let returnType = node.signature.returnClause?.type,
           isLifetimeViewType(returnType.trimmedDescription),
           let functionID = functionStack.last?.id {
            let view = makeNode(
                name: "return",
                qualifiedName: qualified("return@\(syntaxPath(Syntax(returnType)))"),
                kind: .lifetimeView,
                typeName: returnType.trimmedDescription,
                syntax: Syntax(returnType)
            )
            nodes.append(view)
            appendEdge(
                source: functionID,
                destination: view.id,
                kind: .vendsLifetimeView,
                location: view.location,
                identityCompleteness: .exact,
                lifecycleCompleteness: .conservative,
                detail: "Function returns a lifetime-bounded view; backing-storage identity requires semantic/compiler evidence."
            )
            appendEdge(
                source: functionID,
                destination: view.id,
                kind: .returnsBorrowed,
                location: view.location,
                identityCompleteness: .exact,
                lifecycleCompleteness: .conservative,
                detail: "Syntax-visible lifetime-bounded return convention."
            )
        }
        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        _ = functionStack.popLast()
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        pushFunction(
            name: "init",
            declarationSignature: node.signature.trimmedDescription,
            syntax: Syntax(node)
        )
        return .visitChildren
    }

    override func visitPost(_ node: InitializerDeclSyntax) {
        _ = functionStack.popLast()
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        pushFunction(name: "deinit", declarationSignature: nil, syntax: Syntax(node))
        return .visitChildren
    }

    override func visitPost(_ node: DeinitializerDeclSyntax) {
        _ = functionStack.popLast()
    }

    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        guard let function = functionStack.last else { return .visitChildren }
        let nameToken = node.secondName ?? node.firstName
        guard nameToken.text != "_" else { return .visitChildren }
        let parameter = makeNode(
            name: nameToken.text,
            qualifiedName: function.qualifiedName + "." + nameToken.text +
                "@" + syntaxPath(Syntax(node)),
            kind: isLifetimeViewType(node.type.trimmedDescription) ? .lifetimeView : .localBinding,
            typeName: node.type.trimmedDescription,
            syntax: Syntax(node)
        )
        nodes.append(parameter)
        functionStack[functionStack.count - 1].parameterIDs[nameToken.text] = parameter.id
        appendEdge(
            source: parameter.id,
            destination: function.id,
            kind: .containedBy,
            location: parameter.location,
            identityCompleteness: .exact,
            lifecycleCompleteness: .exact,
            detail: "Parameter belongs to callable '\(function.qualifiedName)'."
        )

        var ownershipSpecifiers = Set(node.modifiers.map { $0.name.text })
        if let attributed = node.type.as(AttributedTypeSyntax.self) {
            ownershipSpecifiers.formUnion(attributed.specifiers.map(\.trimmedDescription))
        }
        let edgeKind: OwnershipEdgeKind?
        if ownershipSpecifiers.contains("consuming") {
            edgeKind = .consumes
        } else if ownershipSpecifiers.contains("borrowing") {
            edgeKind = .borrows
        } else if ownershipSpecifiers.contains("inout") ||
                    node.type.trimmedDescription.hasPrefix("inout ") {
            edgeKind = .mutablyBorrows
        } else {
            edgeKind = nil
        }
        if let edgeKind {
            appendEdge(
                source: function.id,
                destination: parameter.id,
                kind: edgeKind,
                location: parameter.location,
                identityCompleteness: .exact,
                lifecycleCompleteness: .exact,
                detail: "Explicit '\(edgeKind.rawValue)' parameter ownership contract."
            )
        }
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        if node.parent?.is(MemberBlockItemSyntax.self) != true,
           !functionStack.isEmpty {
            for binding in node.bindings {
                if let identifier = binding.pattern.as(IdentifierPatternSyntax.self) {
                    let name = identifier.identifier.text
                    functionStack[functionStack.count - 1].localBindingNames.insert(name)
                    if functionStack[functionStack.count - 1].parameterIDs[name] != nil {
                        functionStack[functionStack.count - 1].shadowedParameterNames.insert(name)
                    }
                    if let initializer = binding.initializer?.value,
                       let type = typeStack.last {
                        let property = normalizedPropertyName(initializer.trimmedDescription)
                        if type.storedPropertyIDs[property] != nil,
                           isStoredPropertyReference(
                               initializer.trimmedDescription,
                               normalizedName: property,
                               function: functionStack[functionStack.count - 1]
                           ) {
                            functionStack[functionStack.count - 1]
                                .storedPropertyAliases[name] = property
                        }
                    }
                }
            }
        }
        guard node.parent?.is(MemberBlockItemSyntax.self) == true,
              !node.modifiers.contains(where: {
                  $0.name.tokenKind == .keyword(.static) ||
                      $0.name.tokenKind == .keyword(.class)
              }),
              !typeStack.isEmpty else {
            return .visitChildren
        }

        let isWeak = node.modifiers.contains { $0.name.tokenKind == .keyword(.weak) }
        let unownedModifier = node.modifiers.first {
            $0.name.tokenKind == .keyword(.unowned)
        }
        for binding in node.bindings where binding.accessorBlock == nil {
            guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
            let name = identifier.identifier.text
            let typeName = binding.typeAnnotation?.type.trimmedDescription
            let kind = propertyKind(name: name, typeName: typeName, initializer: binding.initializer?.value)
            let qualifiedName = qualified(name)
            let property = makeNode(
                name: name,
                qualifiedName: qualifiedName,
                kind: kind,
                typeName: typeName,
                syntax: Syntax(binding)
            )
            nodes.append(property)
            typeStack[typeStack.count - 1].storedPropertyIDs[name] = property.id
            typeStack[typeStack.count - 1].storedPropertyKinds[name] = kind

            let edgeKind: OwnershipEdgeKind
            if isWeak {
                edgeKind = .weakReference
            } else if let unownedModifier {
                edgeKind = unownedModifier.detail?.detail.trimmedDescription == "unsafe"
                    ? .unownedUnsafeReference
                    : .unownedReference
            } else {
                edgeKind = .stores
            }
            appendEdge(
                source: typeStack[typeStack.count - 1].id,
                destination: property.id,
                kind: edgeKind,
                location: sourceFile.location(of: node),
                detail: "Declared stored property '\(name)'."
            )
            if kind == .task {
                appendEdge(
                    source: property.id,
                    destination: typeStack[typeStack.count - 1].id,
                    kind: .taskOwnedBy,
                    location: property.location,
                    lifecycleCompleteness: .partial,
                    detail: "Stored task handle is owned by '\(typeStack[typeStack.count - 1].qualifiedName)'."
                )
            } else if kind == .pointer || kind == .rawBuffer || kind == .unsafeAllocation {
                appendEdge(
                    source: property.id,
                    destination: typeStack[typeStack.count - 1].id,
                    kind: .unsafeScopeContainedBy,
                    location: property.location,
                    lifecycleCompleteness: .conservative,
                    detail: "Unsafe storage is structurally contained by '\(typeStack[typeStack.count - 1].qualifiedName)'."
                )
            }
        }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        guard let type = typeStack.last else { return .visitChildren }
        let storage = storedProperty(containing: node, in: type)
        let taskCall = nearestTaskCall(containing: node)
        let name = taskCall == nil ? "closure" : "task-closure"
        let closure = makeNode(
            name: name,
            qualifiedName: qualified("\(name)@\(syntaxPath(Syntax(node)))"),
            kind: .closureContext,
            typeName: nil,
            syntax: Syntax(node)
        )
        nodes.append(closure)

        if let storage, let propertyID = type.storedPropertyIDs[storage.name] {
            appendEdge(
                source: propertyID,
                destination: closure.id,
                kind: .stores,
                location: sourceFile.location(of: node),
                identityCompleteness: storage.completeness,
                detail: taskCall == nil
                    ? "Stored closure context for '\(storage.name)'."
                    : "Stored task closure context for '\(storage.name)'."
            )
            if taskCall != nil, let function = functionStack.last {
                appendEdge(
                    source: propertyID,
                    destination: function.id,
                    kind: .taskCreatedBy,
                    location: sourceFile.location(of: node),
                    identityCompleteness: storage.completeness,
                    detail: "Stored task is created or replaced by '\(function.qualifiedName)'."
                )
            }
        }

        if let captureKind = selfCaptureKind(in: node) {
            appendEdge(
                source: closure.id,
                destination: type.id,
                kind: captureKind,
                location: sourceFile.location(of: node),
                detail: "Closure capture of '\(type.qualifiedName)'."
            )
        }
        if let function = functionStack.last {
            for parameterName in function.parameterIDs.keys.sorted()
            where references(parameterName, in: node) &&
                !function.shadowedParameterNames.contains(parameterName) &&
                !closureDefines(parameterName, closure: node) {
                guard let parameterID = function.parameterIDs[parameterName] else { continue }
                let captureKind = parameterCaptureKind(parameterName, in: node)
                appendEdge(
                    source: closure.id,
                    destination: parameterID,
                    kind: captureKind,
                    location: sourceFile.location(of: node),
                    identityCompleteness: .exact,
                    lifecycleCompleteness: .conservative,
                    detail: "Closure captures the callable parameter '\(parameterName)'."
                )
                if let taskCall {
                    let called = taskCall.calledExpression.trimmedDescription
                    appendEdge(
                        source: parameterID,
                        destination: closure.id,
                        kind: .transfersToTask,
                        location: sourceFile.location(of: node),
                        identityCompleteness: .exact,
                        lifecycleCompleteness: .conservative,
                        detail: called.contains("detached")
                            ? "Parameter may transfer into a detached task."
                            : "Parameter may transfer into an unstructured task."
                    )
                }
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let type = typeStack.last, let function = functionStack.last else {
            return .visitChildren
        }
        let called = node.calledExpression.trimmedDescription
        if called.hasSuffix(".cancel") || called.hasSuffix("?.cancel") ||
            called.hasSuffix(".removeAll") {
            let receiver = called
                .replacingOccurrences(of: "?.cancel", with: "")
                .replacingOccurrences(of: ".cancel", with: "")
                .replacingOccurrences(of: ".removeAll", with: "")
                .replacingOccurrences(of: "self.", with: "")
            let property = function.storedPropertyAliases[receiver] ?? receiver
            guard function.storedPropertyAliases[receiver] != nil || isStoredPropertyReference(
                called,
                normalizedName: receiver,
                function: function
            ) else { return .visitChildren }
            if let propertyID = type.storedPropertyIDs[property] {
                let propertyKind = type.storedPropertyKinds[property]
                appendEdge(
                    source: propertyID,
                    destination: function.id,
                    kind: propertyKind == .subscription
                        ? .subscriptionCancelledBy
                        : .taskCancelledBy,
                    location: sourceFile.location(of: node),
                    lifecycleCompleteness: .partial,
                    detail: property == receiver
                        ? "Cancellation call for '\(property)'."
                        : "Cancellation call through exact local alias '\(receiver)' of '\(property)'."
                )
            }
        }
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.operator.as(AssignmentExprSyntax.self) != nil,
              let type = typeStack.last,
              let function = functionStack.last else {
            return .visitChildren
        }
        let property = normalizedPropertyName(node.leftOperand.trimmedDescription)
        guard isStoredPropertyReference(
            node.leftOperand.trimmedDescription,
            normalizedName: property,
            function: function
        ), let propertyID = type.storedPropertyIDs[property] else {
            return .visitChildren
        }
        if node.rightOperand.is(NilLiteralExprSyntax.self) {
            appendEdge(
                source: propertyID,
                destination: function.id,
                kind: .taskClearedBy,
                location: sourceFile.location(of: node),
                lifecycleCompleteness: .partial,
                detail: "Clears stored handle '\(property)'."
            )
        } else {
            let value = normalizedPropertyName(node.rightOperand.trimmedDescription)
            if let parameterID = function.parameterIDs[value] {
                appendEdge(
                    source: propertyID,
                    destination: parameterID,
                    kind: .stores,
                    location: sourceFile.location(of: node),
                    identityCompleteness: .exact,
                    lifecycleCompleteness: .partial,
                    detail: "Stores parameter '\(value)' in property '\(property)'."
                )
            }
        }
        return .visitChildren
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        let elements = Array(node.elements)
        guard let assignmentIndex = elements.firstIndex(where: {
            $0.as(AssignmentExprSyntax.self) != nil
        }),
        assignmentIndex > elements.startIndex,
        elements.indices.contains(assignmentIndex + 1),
        let type = typeStack.last,
        let function = functionStack.last else {
            return .visitChildren
        }
        let property = normalizedPropertyName(elements[assignmentIndex - 1].trimmedDescription)
        guard isStoredPropertyReference(
            elements[assignmentIndex - 1].trimmedDescription,
            normalizedName: property,
            function: function
        ), let propertyID = type.storedPropertyIDs[property] else {
            return .visitChildren
        }
        if elements[assignmentIndex + 1].is(NilLiteralExprSyntax.self) {
            appendEdge(
                source: propertyID,
                destination: function.id,
                kind: .taskClearedBy,
                location: sourceFile.location(of: node),
                lifecycleCompleteness: .partial,
                detail: "Clears stored handle '\(property)'."
            )
        } else {
            let value = normalizedPropertyName(elements[assignmentIndex + 1].trimmedDescription)
            if let parameterID = function.parameterIDs[value] {
                appendEdge(
                    source: propertyID,
                    destination: parameterID,
                    kind: .stores,
                    location: sourceFile.location(of: node),
                    identityCompleteness: .exact,
                    lifecycleCompleteness: .partial,
                    detail: "Stores parameter '\(value)' in property '\(property)'."
                )
            }
        }
        return .visitChildren
    }

    private func pushType(
        name: String,
        kind: OwnershipNodeKind,
        typeName: String,
        inheritanceClause: InheritanceClauseSyntax?,
        members: MemberBlockItemListSyntax,
        syntax: Syntax
    ) {
        let inherited = inheritanceClause?.inheritedTypes.map {
            $0.type.trimmedDescription
        } ?? []
        let ownershipKind: OwnershipNodeKind
        if inherited.contains("~Copyable") {
            ownershipKind = .uniqueResource
        } else if inherited.contains("~Escapable") {
            ownershipKind = .lifetimeView
        } else {
            ownershipKind = kind
        }
        let ownershipMarkers = inherited.filter { $0 == "~Copyable" || $0 == "~Escapable" }
        let annotatedTypeName = ownershipMarkers.isEmpty
            ? typeName
            : "\(typeName) [\(ownershipMarkers.joined(separator: ", "))]"
        let qualifiedName = qualified(name)
        let typeNode = makeNode(
            name: name,
            qualifiedName: qualifiedName,
            kind: ownershipKind,
            typeName: annotatedTypeName,
            syntax: syntax
        )
        if let parent = typeStack.last {
            appendEdge(
                source: typeNode.id,
                destination: parent.id,
                kind: .containedBy,
                location: typeNode.location,
                detail: "Nested type declaration."
            )
        }
        nodes.append(typeNode)
        typeStack.append(TypeContext(
            id: typeNode.id,
            name: name,
            qualifiedName: qualifiedName,
            storedPropertyNames: ClosureStorageInspector.instanceStoredPropertyNames(in: members),
            storedPropertyIDs: [:],
            storedPropertyKinds: [:]
        ))
    }

    private func pushFunction(
        name: String,
        declarationSignature: String?,
        syntax: Syntax
    ) {
        let qualifiedName = qualified(name)
        let function = makeNode(
            name: name,
            qualifiedName: qualifiedName,
            kind: .declaration,
            typeName: declarationSignature,
            syntax: syntax
        )
        nodes.append(function)
        if let type = typeStack.last {
            appendEdge(
                source: function.id,
                destination: type.id,
                kind: .containedBy,
                location: function.location,
                detail: "Member declaration."
            )
        }
        functionStack.append(FunctionContext(
            id: function.id,
            name: name,
            qualifiedName: qualifiedName,
            parameterIDs: [:],
            shadowedParameterNames: [],
            localBindingNames: [],
            storedPropertyAliases: [:]
        ))
    }

    private func isStoredPropertyReference(
        _ expression: String,
        normalizedName: String,
        function: FunctionContext
    ) -> Bool {
        if expression.contains("self." + normalizedName) { return true }
        return function.parameterIDs[normalizedName] == nil &&
            !function.localBindingNames.contains(normalizedName)
    }

    private func isLifetimeViewType(_ type: String) -> Bool {
        let spelling = type.replacingOccurrences(of: " ", with: "")
        return spelling == "Span" || spelling.hasPrefix("Span<") ||
            spelling == "RawSpan" || spelling.hasPrefix("RawSpan<") ||
            spelling == "MutableSpan" || spelling.hasPrefix("MutableSpan<") ||
            spelling.contains("~Escapable")
    }

    private func makeNode(
        name: String,
        qualifiedName: String,
        kind: OwnershipNodeKind,
        typeName: String?,
        syntax: Syntax
    ) -> OwnershipNode {
        let structuralValue = SHA256Digest.hexDigest([
            sourceFile.moduleName,
            relativePath,
            sourceFile.contentSHA256,
            qualifiedName,
            syntaxPath(syntax),
            kind.rawValue,
        ].joined(separator: "|"))
        let usr = semanticDeclarationUSRs[structuralValue]
        let identity = OwnershipIdentity(
            kind: usr == nil ? .syntaxStructural : .semanticDeclaration,
            value: usr ?? structuralValue,
            module: sourceFile.moduleName,
            path: relativePath,
            sourceSHA256: sourceFile.contentSHA256,
            declarationUSR: usr
        )
        return OwnershipNode(
            id: "ownership-node:\(structuralValue)",
            kind: kind,
            name: name,
            qualifiedName: qualifiedName,
            typeName: typeName,
            identity: identity,
            location: location(of: syntax),
            provenance: usr == nil ? .syntax : .semantic,
            sourceRole: sourceFile.sourceRole,
            targetName: sourceFile.targetName
        )
    }

    private func appendEdge(
        source: String,
        destination: String,
        kind: OwnershipEdgeKind,
        location: Location,
        identityCompleteness: OwnershipEvidenceCompleteness = .exact,
        lifecycleCompleteness: OwnershipEvidenceCompleteness = .unavailable,
        detail: String
    ) {
        let identity = SHA256Digest.hexDigest([
            source, destination, kind.rawValue,
            relativePath, String(location.line), String(location.column), detail,
        ].joined(separator: "|"))
        edges.append(OwnershipEdge(
            id: "ownership-edge:\(identity)",
            source: source,
            destination: destination,
            kind: kind,
            location: location,
            provenance: .syntax,
            identityCompleteness: identityCompleteness,
            lifecycleCompleteness: lifecycleCompleteness,
            detail: detail
        ))
    }

    private func qualified(_ name: String) -> String {
        (typeStack.map(\.name) + [name]).joined(separator: ".")
    }

    private func location(of syntax: Syntax) -> Location {
        let sourceLocation = sourceFile.cachedLocationConverter.location(
            for: syntax.positionAfterSkippingLeadingTrivia
        )
        return Location(
            file: sourceFile.url,
            line: sourceLocation.line,
            column: sourceLocation.column
        )
    }

    private func syntaxPath(_ syntax: Syntax) -> String {
        var current: Syntax? = syntax
        var components: [String] = []
        while let value = current, let parent = value.parent {
            let children = Array(parent.children(viewMode: .sourceAccurate))
            let index = children.firstIndex(where: { $0.id == value.id }) ?? 0
            components.append(String(index))
            current = parent
        }
        return components.reversed().joined(separator: ".")
    }

    private func propertyKind(
        name: String,
        typeName: String?,
        initializer: ExprSyntax?
    ) -> OwnershipNodeKind {
        let type = typeName ?? ""
        let value = initializer?.trimmedDescription ?? ""
        if isTaskProperty(type: type, initializer: initializer) {
            return .task
        }
        if isSubscriptionProperty(type: type, value: value) {
            return .subscription
        }
        if containsIdentifier("NSCache", in: type) || name.lowercased().contains("cache") {
            return .cache
        }
        if containsAnyIdentifier(
            ["UnsafeRawBufferPointer", "UnsafeMutableRawBufferPointer"],
            in: type
        ) {
            return .rawBuffer
        }
        if containsAnyIdentifier([
            "UnsafePointer", "UnsafeMutablePointer",
            "UnsafeBufferPointer", "UnsafeMutableBufferPointer",
            "UnsafeRawPointer", "UnsafeMutableRawPointer",
            "AutoreleasingUnsafeMutablePointer", "OpaquePointer",
        ], in: type) {
            return .pointer
        }
        if isLifetimeViewType(type) {
            return .lifetimeView
        }
        return .storedProperty
    }

    private func isTaskProperty(type: String, initializer: ExprSyntax?) -> Bool {
        if containsIdentifier("Task", in: type) {
            return true
        }
        guard let call = initializer?.as(FunctionCallExprSyntax.self) else {
            return false
        }
        let callee = call.calledExpression.trimmedDescription
        return callee == "Task" || callee.hasSuffix(".Task") ||
            callee == "Task.detached" || callee.hasSuffix(".Task.detached")
    }

    private func isSubscriptionProperty(type: String, value: String) -> Bool {
        let subscriptionTypes = ["AnyCancellable", "Cancellable"]
        return containsAnyIdentifier(subscriptionTypes, in: type) ||
            containsAnyIdentifier(subscriptionTypes, in: value)
    }

    private func containsAnyIdentifier(
        _ identifiers: [String],
        in spelling: String
    ) -> Bool {
        identifiers.contains { containsIdentifier($0, in: spelling) }
    }

    private func containsIdentifier(_ identifier: String, in spelling: String) -> Bool {
        spelling.split(whereSeparator: {
            !$0.isLetter && !$0.isNumber && $0 != "_"
        }).contains { $0 == identifier }
    }

    private func selfCaptureKind(in closure: ClosureExprSyntax) -> OwnershipEdgeKind? {
        if let capture = closure.signature?.capture {
            for item in capture.items where item.expression.trimmedDescription == "self" {
                let specifier = item.specifier?.trimmedDescription ?? ""
                if specifier.hasPrefix("weak") { return .capturesWeakly }
                if specifier.hasPrefix("unowned") { return .capturesUnowned }
                return .capturesStrongly
            }
        }
        return ClosureReferenceInspector.containsExplicitSelf(in: closure)
            ? .capturesStrongly
            : nil
    }

    private func parameterCaptureKind(
        _ parameter: String,
        in closure: ClosureExprSyntax
    ) -> OwnershipEdgeKind {
        if let capture = closure.signature?.capture {
            for item in capture.items {
                let capturedName = item.name?.text ?? item.expression.trimmedDescription
                guard capturedName == parameter || item.expression.trimmedDescription == parameter else {
                    continue
                }
                let specifier = item.specifier?.trimmedDescription ?? ""
                if specifier.hasPrefix("weak") { return .capturesWeakly }
                if specifier.hasPrefix("unowned") { return .capturesUnowned }
                return .capturesStrongly
            }
        }
        return .capturesStrongly
    }

    private func references(_ name: String, in closure: ClosureExprSyntax) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        return closure.statements.trimmedDescription.range(
            of: #"(?:^|[^A-Za-z0-9_])"# + escaped + #"(?:$|[^A-Za-z0-9_])"#,
            options: .regularExpression
        ) != nil
    }

    private func closureDefines(_ name: String, closure: ClosureExprSyntax) -> Bool {
        guard let signature = closure.signature else { return false }
        let escaped = NSRegularExpression.escapedPattern(for: name)
        return signature.trimmedDescription.range(
            of: #"(?:^|[,(\s])"# + escaped + #"(?:\s*:|\s*(?:,|\)))"#,
            options: .regularExpression
        ) != nil
    }

    private func nearestTaskCall(containing closure: ClosureExprSyntax) -> FunctionCallExprSyntax? {
        var current: Syntax? = Syntax(closure)
        while let parent = current?.parent {
            if let call = parent.as(FunctionCallExprSyntax.self) {
                let callee = call.calledExpression.trimmedDescription
                if callee == "Task" || callee == "Task.detached" || callee.hasSuffix(".Task") {
                    return call
                }
            }
            if isDeclarationBoundary(parent) { return nil }
            current = parent
        }
        return nil
    }

    private func storedProperty(
        containing closure: ClosureExprSyntax,
        in type: TypeContext
    ) -> (name: String, completeness: OwnershipEvidenceCompleteness)? {
        switch ClosureStorageInspector.target(
            of: closure,
            storedProperties: type.storedPropertyNames
        ) {
        case .currentInstanceAssignment(let property),
             .currentInstanceInitializer(let property, _):
            return (property, .exact)
        case .externalAssignment, nil:
            break
        }

        if let taskCall = nearestTaskCall(containing: closure) {
            if let property = assignedStoredProperty(
                containing: Syntax(taskCall),
                names: type.storedPropertyNames
            ) {
                return (property, .exact)
            }
        }
        if let property = statementStoredProperty(
            containing: closure,
            names: type.storedPropertyNames
        ) {
            return (property, .conservative)
        }
        if let property = combineSubscriptionStorage(containing: closure, in: type) {
            return (property, .exact)
        }
        return nil
    }

    private func combineSubscriptionStorage(
        containing closure: ClosureExprSyntax,
        in type: TypeContext
    ) -> String? {
        let subscriptionNames = type.storedPropertyKinds.compactMap { name, kind in
            kind == .subscription ? name : nil
        }.sorted()
        guard !subscriptionNames.isEmpty else { return nil }
        var current: Syntax? = Syntax(closure)
        while let parent = current?.parent {
            if let item = parent.as(CodeBlockItemSyntax.self) {
                let source = item.item.trimmedDescription
                for name in subscriptionNames {
                    let escaped = NSRegularExpression.escapedPattern(for: name)
                    let pattern = #"\.store\s*\(\s*in\s*:\s*&\s*(?:self\.)?"# + escaped + #"\s*\)"#
                    if source.range(of: pattern, options: .regularExpression) != nil {
                        return name
                    }
                }
                return nil
            }
            if isDeclarationBoundary(parent) { return nil }
            current = parent
        }
        return nil
    }

    private func statementStoredProperty(
        containing closure: ClosureExprSyntax,
        names: Set<String>
    ) -> String? {
        var current: Syntax? = Syntax(closure)
        while let parent = current?.parent {
            if let item = parent.as(CodeBlockItemSyntax.self) {
                let source = item.item.trimmedDescription
                for name in names.sorted() {
                    let escaped = NSRegularExpression.escapedPattern(for: name)
                    let pattern = #"^(?:self\.)?"# + escaped + #"\s*=\s*Task(?:\.detached)?\b"#
                    if source.range(of: pattern, options: .regularExpression) != nil {
                        return name
                    }
                }
                return nil
            }
            if isDeclarationBoundary(parent) { return nil }
            current = parent
        }
        return nil
    }

    private func assignedStoredProperty(
        containing syntax: Syntax,
        names: Set<String>
    ) -> String? {
        var current: Syntax? = syntax
        while let value = current, let parent = value.parent {
            if let binding = parent.as(PatternBindingSyntax.self),
               binding.initializer?.value.id == value.id,
               let identifier = binding.pattern.as(IdentifierPatternSyntax.self),
               names.contains(identifier.identifier.text) {
                return identifier.identifier.text
            }
            if let infix = parent.as(InfixOperatorExprSyntax.self),
               infix.operator.as(AssignmentExprSyntax.self) != nil,
               infix.rightOperand.id == value.id {
                let property = normalizedPropertyName(infix.leftOperand.trimmedDescription)
                return names.contains(property) ? property : nil
            }
            if let sequence = parent.as(SequenceExprSyntax.self) {
                let elements = Array(sequence.elements)
                if let assignmentIndex = elements.firstIndex(where: {
                    $0.as(AssignmentExprSyntax.self) != nil
                }),
                assignmentIndex > elements.startIndex,
                elements.indices.contains(assignmentIndex + 1),
                elements[assignmentIndex + 1].id == value.id {
                    let property = normalizedPropertyName(
                        elements[assignmentIndex - 1].trimmedDescription
                    )
                    return names.contains(property) ? property : nil
                }
            }
            if isDeclarationBoundary(parent) { return nil }
            current = parent
        }
        return nil
    }

    private func normalizedPropertyName(_ expression: String) -> String {
        var value = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("self.") { value.removeFirst("self.".count) }
        while value.last == "?" || value.last == "!" { value.removeLast() }
        return value
    }

    private func isDeclarationBoundary(_ syntax: Syntax) -> Bool {
        syntax.is(FunctionDeclSyntax.self) ||
            syntax.is(InitializerDeclSyntax.self) ||
            syntax.is(DeinitializerDeclSyntax.self) ||
            syntax.is(AccessorDeclSyntax.self) ||
            syntax.is(ClassDeclSyntax.self) ||
            syntax.is(ActorDeclSyntax.self) ||
            syntax.is(StructDeclSyntax.self) ||
            syntax.is(EnumDeclSyntax.self)
    }
}
