import SwiftSyntax

/// Reports strong delegate-like stored properties as ownership-review leads.
public final class WeakDelegateRule: Rule {
    public static let version = "1.1.0"

    public let id = "weak-delegate"
    public let name = "Weak Delegate"
    public let description =
        "Reports strong stored instance properties with delegate-like names or types for ownership review"
    public let category = RuleCategory.memory
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else { return [] }

        let inventory = DelegateTypeInventory()
        inventory.walk(sourceFile.tree)

        let analyzer = WeakDelegateAnalyzer(
            sourceFile: sourceFile,
            severity: configuration.severity,
            typeEvidence: inventory.resolvedEvidence()
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }
}

private enum DelegateReferenceEvidence: String {
    case localReferenceType = "local-reference-type"
    case localClassBoundProtocol = "local-class-bound-protocol"
    case unresolved = "unresolved-reference-semantics"
    case knownValueOrNonClassBound = "known-value-or-non-class-bound"
}

private final class DelegateTypeInventory: SyntaxVisitor {
    private struct ProtocolDeclaration {
        let inheritedNames: Set<String>
        let isObjectiveC: Bool
    }

    private var referenceTypes: Set<String> = []
    private var valueTypes: Set<String> = []
    private var protocols: [String: ProtocolDeclaration] = [:]

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        referenceTypes.insert(node.name.text)
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        referenceTypes.insert(node.name.text)
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        valueTypes.insert(node.name.text)
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        valueTypes.insert(node.name.text)
        return .visitChildren
    }

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        protocols[node.name.text] = ProtocolDeclaration(
            inheritedNames: Set(
                node.inheritanceClause?.inheritedTypes.map {
                    Self.nominalName(in: $0.type) ?? $0.type.trimmedDescription
                } ?? []
            ),
            isObjectiveC: node.attributes.contains { element in
                guard case .attribute(let attribute) = element else { return false }
                return attribute.attributeName.trimmedDescription == "objc"
            }
        )
        return .visitChildren
    }

    func resolvedEvidence() -> [String: DelegateReferenceEvidence] {
        var classBoundProtocols = Set(
            protocols.compactMap { name, declaration in
                declaration.isObjectiveC ||
                    !declaration.inheritedNames.isDisjoint(with: ["AnyObject", "Actor", "NSObjectProtocol"])
                    ? name
                    : nil
            }
        )

        var changed = true
        while changed {
            changed = false
            for (name, declaration) in protocols where !classBoundProtocols.contains(name) {
                if !declaration.inheritedNames.isDisjoint(with: classBoundProtocols) {
                    changed = classBoundProtocols.insert(name).inserted || changed
                }
            }
        }

        var evidence = Dictionary(
            uniqueKeysWithValues: referenceTypes.map { ($0, DelegateReferenceEvidence.localReferenceType) }
        )
        evidence["AnyObject"] = .localClassBoundProtocol
        evidence["Actor"] = .localClassBoundProtocol
        evidence["NSObjectProtocol"] = .localClassBoundProtocol
        for name in valueTypes {
            evidence[name] = .knownValueOrNonClassBound
        }
        for name in protocols {
            evidence[name.key] = classBoundProtocols.contains(name.key)
                ? .localClassBoundProtocol
                : .knownValueOrNonClassBound
        }
        return evidence
    }

    static func nominalName(in type: TypeSyntax) -> String? {
        if let identifier = type.as(IdentifierTypeSyntax.self) { return identifier.name.text }
        if let member = type.as(MemberTypeSyntax.self) { return member.name.text }
        return nil
    }
}

private final class WeakDelegateAnalyzer: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let typeEvidence: [String: DelegateReferenceEvidence]
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        typeEvidence: [String: DelegateReferenceEvidence]
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.typeEvidence = typeEvidence
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        for member in node.memberBlock.members {
            guard let declaration = member.decl.as(VariableDeclSyntax.self) else { continue }
            analyze(declaration, owner: node.name.text)
        }
        return .visitChildren
    }

    private func analyze(_ declaration: VariableDeclSyntax, owner: String) {
        guard !hasModifier(in: declaration, named: ["weak", "unowned", "static", "class"]),
              declaration.attributes.isEmpty else { return }

        for binding in declaration.bindings {
            guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self),
                  isStored(binding.accessorBlock),
                  let annotation = binding.typeAnnotation else { continue }

            let property = identifier.identifier.text
            let type = annotation.type
            guard let typeNames = referenceTypeNames(in: type) else { continue }
            let delegateTypeNames = typeNames.filter {
                $0.hasSuffix("Delegate") || $0.hasSuffix("DataSource")
            }
            let hasNameEvidence = isDelegatePropertyName(property)
            guard hasNameEvidence || !delegateTypeNames.isEmpty else { continue }

            let referenceEvidence = strongestReferenceEvidence(for: typeNames)
            guard referenceEvidence != .knownValueOrNonClassBound else { continue }

            violations.append(
                finding(
                    declaration: declaration,
                    binding: binding,
                    owner: owner,
                    property: property,
                    type: type.trimmedDescription,
                    nameEvidence: hasNameEvidence,
                    typeNames: delegateTypeNames,
                    referenceEvidence: referenceEvidence
                )
            )
        }
    }

    private func finding(
        declaration: VariableDeclSyntax,
        binding: PatternBindingSyntax,
        owner: String,
        property: String,
        type: String,
        nameEvidence: Bool,
        typeNames: [String],
        referenceEvidence: DelegateReferenceEvidence
    ) -> Violation {
        ViolationBuilder(
            ruleId: "weak-delegate",
            category: .memory,
            location: sourceFile.location(of: binding)
        )
        .message(
            "Strong stored property '\(property)' in '\(owner)' has delegate-like type '\(type)'; " +
                "ownership direction and cycle risk require review"
        )
        .suggestFix(
            "Confirm the value is a class-bound back-reference and review its lifetime; use weak " +
                "only when non-ownership is the intended contract"
        )
        .severity(severity)
        .matchedConstruct(declaration.trimmedDescription)
        .addSupportingContext(key: "owner", value: owner)
        .addSupportingContext(key: "property", value: property)
        .addSupportingContext(key: "type", value: type)
        .addSupportingContext(key: "nameEvidence", value: nameEvidence ? "delegate-like" : "none")
        .addSupportingContext(key: "typeEvidence", value: typeNames.joined(separator: ","))
        .addSupportingContext(key: "referenceEvidence", value: referenceEvidence.rawValue)
        .addSupportingContext(key: "cycleEvidence", value: "unproven")
        .addSupportingContext(key: "requiredFollowUp", value: "ownership-graph-and-lifetime-contract")
        .stableIdentityKey("\(owner)|\(property)|\(type)")
        .build()
    }

    private func strongestReferenceEvidence(
        for delegateTypeNames: [String]
    ) -> DelegateReferenceEvidence {
        guard !delegateTypeNames.isEmpty else { return .unresolved }
        let evidence = delegateTypeNames.map { typeEvidence[$0, default: .unresolved] }
        if evidence.contains(.localReferenceType) { return .localReferenceType }
        if evidence.contains(.localClassBoundProtocol) { return .localClassBoundProtocol }
        if evidence.allSatisfy({ $0 == .knownValueOrNonClassBound }) {
            return .knownValueOrNonClassBound
        }
        return .unresolved
    }

    /// Returns nil for value containers, functions, metatypes, and tuple values that cannot be weak.
    private func referenceTypeNames(in type: TypeSyntax) -> [String]? {
        if let attributed = type.as(AttributedTypeSyntax.self) {
            return referenceTypeNames(in: attributed.baseType)
        }
        if let optional = type.as(OptionalTypeSyntax.self) {
            return referenceTypeNames(in: optional.wrappedType)
        }
        if let implicitlyUnwrapped = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            return referenceTypeNames(in: implicitlyUnwrapped.wrappedType)
        }
        if let someOrAny = type.as(SomeOrAnyTypeSyntax.self) {
            return referenceTypeNames(in: someOrAny.constraint)
        }
        if let composition = type.as(CompositionTypeSyntax.self) {
            var names: [String] = []
            for element in composition.elements {
                guard let elementNames = referenceTypeNames(in: element.type) else { return nil }
                names.append(contentsOf: elementNames)
            }
            return names
        }
        if let tuple = type.as(TupleTypeSyntax.self) {
            guard tuple.elements.count == 1, let element = tuple.elements.first else { return nil }
            return referenceTypeNames(in: element.type)
        }
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            if identifier.name.text == "Optional",
               let arguments = identifier.genericArgumentClause?.arguments,
               arguments.count == 1,
               let argument = arguments.first {
                return referenceTypeNames(in: argument.argument)
            }
            guard identifier.genericArgumentClause == nil else { return nil }
            return [identifier.name.text]
        }
        if let member = type.as(MemberTypeSyntax.self) {
            guard member.genericArgumentClause == nil else { return nil }
            return [member.name.text]
        }
        return nil
    }

    private func isDelegatePropertyName(_ name: String) -> Bool {
        let normalized = name.replacingOccurrences(of: "_", with: "").lowercased()
        return normalized == "delegate" || normalized == "datasource" ||
            normalized.hasSuffix("delegate") || normalized.hasSuffix("datasource")
    }

    private func hasModifier(in declaration: VariableDeclSyntax, named names: Set<String>) -> Bool {
        declaration.modifiers.contains { names.contains($0.name.text) }
    }

    private func isStored(_ accessorBlock: AccessorBlockSyntax?) -> Bool {
        guard let accessorBlock else { return true }
        switch accessorBlock.accessors {
        case .getter:
            return false
        case .accessors(let accessors):
            return accessors.allSatisfy {
                $0.accessorSpecifier.text == "willSet" || $0.accessorSpecifier.text == "didSet"
            }
        }
    }
}
