import Foundation
import SwiftSyntax

/// Resolves types from source files and maintains a type registry
/// SAFETY: @unchecked Sendable is safe because all mutable state (typeRegistry)
/// is protected by NSLock for thread-safe access.
public final class TypeResolver: @unchecked Sendable {
    private static let commonProtocolNames: Set<String> = [
        "Codable", "Encodable", "Decodable", "Hashable", "Equatable",
        "Identifiable", "Sendable", "Comparable", "CustomStringConvertible",
        "CustomDebugStringConvertible", "CaseIterable", "Error", "Collection",
        "Sequence", "RandomAccessCollection", "BidirectionalCollection",
    ]

    private var typeRegistry: [String: ResolvedType] = [:]
    private let lock = NSLock()

    public init() {}

    // MARK: - Public API

    /// Resolve types from source files
    public func resolveTypes(from files: [SourceFile]) {
        lock.lock()
        defer { lock.unlock() }

        typeRegistry.removeAll()

        for file in files {
            for type in ResolvedTypeSyntaxCollector.collect(from: file) {
                typeRegistry[type.name] = type
            }
        }
        
        // Categorize inherited types as superclasses vs protocol conformances
        resolveInheritanceAndConformances()
        
        // Build full inheritance chains (transitive)
        resolveTransitiveInheritance()
    }

    /// Get all resolved types
    public var allTypes: [ResolvedType] {
        lock.lock()
        defer { lock.unlock() }
        return sortedTypes(typeRegistry.values)
    }

    /// Get a specific type by name
    public func type(named name: String) -> ResolvedType? {
        lock.lock()
        defer { lock.unlock() }
        return typeRegistry[name]
    }

    /// Get types that conform to a specific protocol
    public func typesConforming(to protocolName: String) -> [ResolvedType] {
        lock.lock()
        defer { lock.unlock() }

        return sortedTypes(typeRegistry.values.filter { type in
            type.conformances.contains(protocolName)
        })
    }

    /// Get types that inherit from a specific class
    public func typesInheriting(from className: String) -> [ResolvedType] {
        lock.lock()
        defer { lock.unlock() }

        return sortedTypes(typeRegistry.values.filter { type in
            type.inheritanceChain.contains(className)
        })
    }

    /// Check if two types are compatible (type1 can be used where type2 is expected)
    public func areTypesCompatible(_ type1: String, _ type2: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let resolvedType1 = typeRegistry[type1],
              let resolvedType2 = typeRegistry[type2] else {
            return false
        }

        // Types are compatible if they are the same
        if type1 == type2 { return true }

        // type1 inherits from type2
        if resolvedType1.inheritanceChain.contains(type2) {
            return true
        }
        
        // type2 is a protocol and type1 conforms to it
        if resolvedType2.kind == .protocol {
            if resolvedType1.conformances.contains(type2) {
                return true
            }
            
            // Check inherited conformance
            for parentTypeName in resolvedType1.inheritanceChain {
                if let parentType = typeRegistry[parentTypeName] {
                    if parentType.conformances.contains(type2) {
                        return true
                    }
                }
            }
        }

        return false
    }

    /// Analyze complexity of a type
    public func complexity(of typeName: String) -> TypeComplexity? {
        lock.lock()
        defer { lock.unlock() }

        guard let type = typeRegistry[typeName] else { return nil }

        return TypeComplexity(
            propertyCount: type.properties.count,
            methodCount: type.methods.count,
            inheritanceDepth: type.inheritanceChain.count,
            protocolCount: type.conformances.count,
            publicMembersCount: type.properties.filter { $0.accessLevel == .public || $0.accessLevel == .open }.count +
                              type.methods.filter { $0.accessLevel == .public || $0.accessLevel == .open }.count
        )
    }

    // MARK: - Inheritance Resolution

    /// Resolve inherited types into proper superclasses and protocol conformances
    private func resolveInheritanceAndConformances() {
        for typeName in typeRegistry.keys.sorted() {
            guard let type = typeRegistry[typeName] else { continue }
            guard type.kind == .class else { continue }
            
            var inheritanceChain: [String] = []
            var conformances: [String] = []
            
            for inheritedType in type.conformances {
                if let resolvedInherited = typeRegistry[inheritedType] {
                    if resolvedInherited.kind == .class {
                        inheritanceChain.append(inheritedType)
                    } else {
                        conformances.append(inheritedType)
                    }
                } else {
                    // Use heuristics for unknown types
                    if Self.isLikelyProtocol(inheritedType) {
                        conformances.append(inheritedType)
                    } else if inheritanceChain.isEmpty {
                        inheritanceChain.append(inheritedType)
                    } else {
                        conformances.append(inheritedType)
                    }
                }
            }
            
            var updatedType = type
            updatedType.inheritanceChain = inheritanceChain
            updatedType.conformances = conformances
            typeRegistry[typeName] = updatedType
        }
    }
    
    /// Resolve transitive inheritance chains
    private func resolveTransitiveInheritance() {
        var changed = true
        var iterations = 0
        let maxIterations = 100
        
        while changed && iterations < maxIterations {
            changed = false
            iterations += 1
            
            for typeName in typeRegistry.keys.sorted() {
                guard let type = typeRegistry[typeName] else { continue }
                let currentChain = type.inheritanceChain
                var addedTypes = Set<String>()
                
                for parentTypeName in currentChain {
                    if let parentType = typeRegistry[parentTypeName] {
                        for grandparent in parentType.inheritanceChain {
                            if grandparent != typeName,
                               !currentChain.contains(grandparent),
                               !addedTypes.contains(grandparent) {
                                addedTypes.insert(grandparent)
                            }
                        }
                    }
                }
                
                if !addedTypes.isEmpty {
                    var updatedType = type
                    updatedType.inheritanceChain.append(contentsOf: addedTypes.sorted())
                    typeRegistry[typeName] = updatedType
                    changed = true
                }
            }
        }
    }

    private static func isLikelyProtocol(_ name: String) -> Bool {
        commonProtocolNames.contains(name)
            || name.hasSuffix("Protocol")
            || name.hasSuffix("Delegate")
            || name.hasSuffix("able")
            || name.hasSuffix("ible")
    }

    private func sortedTypes<S: Sequence>(_ types: S) -> [ResolvedType]
    where S.Element == ResolvedType {
        types.sorted {
            if $0.module != $1.module { return $0.module < $1.module }
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.filePath < $1.filePath
        }
    }
}

/// Extracts declaration facts from SwiftSyntax. Registry and relationship
/// resolution remain owned by `TypeResolver`.
private final class ResolvedTypeSyntaxCollector: SyntaxVisitor {
    private let module: String
    private let filePath: String
    private var types: [ResolvedType] = []

    private init(sourceFile: SourceFile) {
        module = sourceFile.moduleName
        filePath = sourceFile.url.path
        super.init(viewMode: .sourceAccurate)
    }

    static func collect(from sourceFile: SourceFile) -> [ResolvedType] {
        let collector = ResolvedTypeSyntaxCollector(sourceFile: sourceFile)
        collector.walk(sourceFile.tree)
        return collector.types
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        collect(node.name.text, .class, node.modifiers, node.inheritanceClause, node.memberBlock.members)
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        collect(node.name.text, .struct, node.modifiers, node.inheritanceClause, node.memberBlock.members)
    }

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        collect(node.name.text, .protocol, node.modifiers, node.inheritanceClause, node.memberBlock.members)
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        collect(node.name.text, .enum, node.modifiers, node.inheritanceClause, node.memberBlock.members)
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        collect(node.name.text, .actor, node.modifiers, node.inheritanceClause, node.memberBlock.members)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    private func collect(
        _ name: String,
        _ kind: TypeKind,
        _ modifiers: DeclModifierListSyntax,
        _ inheritanceClause: InheritanceClauseSyntax?,
        _ members: MemberBlockItemListSyntax
    ) -> SyntaxVisitorContinueKind {
        var properties: [Property] = []
        var methods: [Method] = []
        for member in members {
            if let declaration = member.decl.as(VariableDeclSyntax.self) {
                collect(declaration, properties: &properties, methods: &methods)
            } else if let declaration = member.decl.as(FunctionDeclSyntax.self) {
                methods.append(method(from: declaration))
            }
        }

        let accessLevel = accessLevel(in: modifiers)
        types.append(ResolvedType(
            name: name,
            kind: kind,
            module: module,
            properties: properties,
            methods: methods,
            conformances: inheritanceClause?.inheritedTypes.map {
                $0.type.trimmedDescription
            } ?? [],
            isPublic: accessLevel == .public || accessLevel == .open,
            filePath: filePath
        ))

        for member in members {
            walk(member)
        }
        return .skipChildren
    }

    private func collect(
        _ declaration: VariableDeclSyntax,
        properties: inout [Property],
        methods: inout [Method]
    ) {
        let accessLevel = accessLevel(in: declaration.modifiers)
        let isStatic = isStatic(declaration.modifiers)
        let isMutable = declaration.bindingSpecifier.tokenKind == .keyword(.var)

        for binding in declaration.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                  let type = binding.typeAnnotation?.type.trimmedDescription else {
                continue
            }
            if isComputed(binding.accessorBlock) {
                methods.append(Method(
                    name: name,
                    returnType: type,
                    isStatic: isStatic,
                    accessLevel: accessLevel
                ))
            } else {
                properties.append(Property(
                    name: name,
                    type: type,
                    isMutable: isMutable,
                    isOptional: type.hasSuffix("?") || type.hasSuffix("!"),
                    isStatic: isStatic,
                    accessLevel: accessLevel
                ))
            }
        }
    }

    private func method(from declaration: FunctionDeclSyntax) -> Method {
        let parameters = declaration.signature.parameterClause.parameters.map { parameter in
            let type = parameter.type.trimmedDescription
            return Parameter(
                name: parameter.secondName?.text ?? parameter.firstName.text,
                type: type,
                isOptional: type.hasSuffix("?") || type.hasSuffix("!"),
                hasDefaultValue: parameter.defaultValue != nil
            )
        }
        return Method(
            name: declaration.name.text,
            parameters: parameters,
            returnType: declaration.signature.returnClause?.type.trimmedDescription ?? "Void",
            isStatic: isStatic(declaration.modifiers),
            isAsync: declaration.signature.effectSpecifiers?.asyncSpecifier != nil,
            throwsError: declaration.signature.effectSpecifiers?.throwsClause != nil,
            accessLevel: accessLevel(in: declaration.modifiers)
        )
    }

    private func isComputed(_ accessorBlock: AccessorBlockSyntax?) -> Bool {
        guard let accessorBlock else { return false }
        switch accessorBlock.accessors {
        case .getter:
            return true
        case .accessors(let accessors):
            return accessors.contains {
                let specifier = $0.accessorSpecifier.text
                return specifier != "willSet" && specifier != "didSet"
            }
        }
    }

    private func isStatic(_ modifiers: DeclModifierListSyntax) -> Bool {
        modifiers.contains {
            $0.name.tokenKind == .keyword(.static)
                || $0.name.tokenKind == .keyword(.class)
        }
    }

    private func accessLevel(in modifiers: DeclModifierListSyntax) -> AccessLevel {
        for modifier in modifiers {
            switch modifier.name.tokenKind {
            case .keyword(.private): return .private
            case .keyword(.fileprivate): return .fileprivate
            case .keyword(.public): return .public
            case .keyword(.open): return .open
            default: continue
            }
        }
        return .internal
    }
}
