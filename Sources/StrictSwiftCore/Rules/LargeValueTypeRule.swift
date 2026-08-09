import Foundation
import SwiftSyntax
/// Reports source-level copy candidates for large, locally declared value types.
public final class LargeValueTypeRule: Rule {
    public var id: String { "large-value-type" }
    public var name: String { "Large Value Type" }
    public var description: String {
        "Reports duplicate bindings of large local value types inside explicitly performance-critical callables"
    }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .info }
    public var enabledByDefault: Bool { true }
    public init() {}
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              ruleConfig.enabled else {
            return []
        }

        let layouts = LocalStructLayoutIndex(tree: sourceFile.tree)
        let analyzer = LargeValueCopyAnalyzer(
            sourceFile: sourceFile,
            layouts: layouts,
            sizeThreshold: ruleConfig.parameter("maxStructSize", defaultValue: 256),
            severity: ruleConfig.severity,
            requireHotPathAnnotation: ruleConfig.parameter(
                "requireHotPathAnnotation",
                defaultValue: true
            )
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }
}
private struct LocalStructLayout {
    let typeName: String
    let minimumBytes: Int
    let unknownStoredPropertyCount: Int
}

/// Unknown fields contribute zero bytes, preventing invented word-sized estimates.
private final class LocalStructLayoutIndex {
    private struct Estimate {
        var minimumBytes: Int
        var unknownCount: Int

        static let unknown = Estimate(minimumBytes: 0, unknownCount: 1)

        static func + (lhs: Estimate, rhs: Estimate) -> Estimate {
            Estimate(
                minimumBytes: lhs.minimumBytes + rhs.minimumBytes,
                unknownCount: lhs.unknownCount + rhs.unknownCount
            )
        }
    }

    private static let fixedWidthBytes: [String: Int] = [
        "Bool": 1,
        "Int8": 1, "UInt8": 1,
        "Int16": 2, "UInt16": 2,
        "Int32": 4, "UInt32": 4, "Float": 4,
        "Int": 8, "UInt": 8, "Int64": 8, "UInt64": 8, "Double": 8,
        "String": 16,
    ]

    private let declarations: [String: StructDeclSyntax]
    private var cachedEstimates: [String: Estimate] = [:]
    private var resolving: Set<String> = []

    init(tree: SourceFileSyntax) {
        let collector = LocalStructCollector()
        collector.walk(tree)
        declarations = collector.uniqueDeclarations
    }

    func layout(for type: TypeSyntax) -> LocalStructLayout? {
        guard let typeName = localStructName(in: type),
              declarations[typeName] != nil else {
            return nil
        }
        let estimate = estimateStruct(named: typeName)
        return LocalStructLayout(
            typeName: typeName,
            minimumBytes: estimate.minimumBytes,
            unknownStoredPropertyCount: estimate.unknownCount
        )
    }

    private func estimateStruct(named name: String) -> Estimate {
        if let cached = cachedEstimates[name] {
            return cached
        }
        guard let declaration = declarations[name], resolving.insert(name).inserted else {
            return .unknown
        }
        defer { resolving.remove(name) }

        var result = Estimate(minimumBytes: 0, unknownCount: 0)
        for member in declaration.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                  !isTypeProperty(variable) else {
                continue
            }
            for binding in variable.bindings where !isComputed(binding.accessorBlock) {
                guard let type = binding.typeAnnotation?.type else {
                    result = result + .unknown
                    continue
                }
                result = result + estimate(type)
            }
        }
        cachedEstimates[name] = result
        return result
    }

    private func estimate(_ type: TypeSyntax) -> Estimate {
        if let attributed = type.as(AttributedTypeSyntax.self) {
            return estimate(attributed.baseType)
        }
        if let optional = type.as(OptionalTypeSyntax.self) {
            return estimate(optional.wrappedType)
        }
        if let implicitlyUnwrapped = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            return estimate(implicitlyUnwrapped.wrappedType)
        }
        if type.is(ArrayTypeSyntax.self) || type.is(DictionaryTypeSyntax.self) {
            return Estimate(minimumBytes: 8, unknownCount: 0)
        }
        if let tuple = type.as(TupleTypeSyntax.self) {
            return tuple.elements.reduce(
                Estimate(minimumBytes: 0, unknownCount: 0)
            ) { partial, element in
                partial + estimate(element.type)
            }
        }

        let spelling = type.trimmedDescription.replacingOccurrences(of: "Swift.", with: "")
        if let fixed = Self.fixedWidthBytes[spelling] {
            return Estimate(minimumBytes: fixed, unknownCount: 0)
        }
        if spelling.hasPrefix("Array<") || spelling.hasPrefix("Dictionary<") ||
            spelling.hasPrefix("Set<") || spelling == "Array" ||
            spelling == "Dictionary" || spelling == "Set" {
            return Estimate(minimumBytes: 8, unknownCount: 0)
        }
        if let name = localStructName(in: type), declarations[name] != nil {
            return estimateStruct(named: name)
        }
        return .unknown
    }

    private func localStructName(in type: TypeSyntax) -> String? {
        if let attributed = type.as(AttributedTypeSyntax.self) {
            return localStructName(in: attributed.baseType)
        }
        if let optional = type.as(OptionalTypeSyntax.self) {
            return localStructName(in: optional.wrappedType)
        }
        if let implicitlyUnwrapped = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            return localStructName(in: implicitlyUnwrapped.wrappedType)
        }
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            return identifier.name.text
        }
        if let member = type.as(MemberTypeSyntax.self) {
            return member.name.text
        }
        return nil
    }

    private func isTypeProperty(_ declaration: VariableDeclSyntax) -> Bool {
        declaration.modifiers.contains {
            $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
        }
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
}

private final class LocalStructCollector: SyntaxVisitor {
    private var declarationsByName: [String: [StructDeclSyntax]] = [:]

    var uniqueDeclarations: [String: StructDeclSyntax] {
        declarationsByName.compactMapValues { declarations in
            declarations.count == 1 ? declarations[0] : nil
        }
    }

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        declarationsByName[node.name.text, default: []].append(node)
        return .visitChildren
    }
}

private final class LargeValueCopyAnalyzer: SyntaxAnyVisitor {
    private struct CallableScope {
        let name: String
        let performanceCritical: Bool
        var bindings: [String: LocalStructLayout]
    }

    private enum CopyKind: String {
        case duplicateBinding = "duplicate-binding"
        case explicitCopy = "explicit-copy"
    }

    private let sourceFile: SourceFile
    private let layouts: LocalStructLayoutIndex
    private let sizeThreshold: Int
    private let severity: DiagnosticSeverity
    private let requireHotPathAnnotation: Bool
    private var callableScopes: [CallableScope] = []

    var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        layouts: LocalStructLayoutIndex,
        sizeThreshold: Int,
        severity: DiagnosticSeverity,
        requireHotPathAnnotation: Bool
    ) {
        self.sourceFile = sourceFile
        self.layouts = layouts
        self.sizeThreshold = sizeThreshold
        self.severity = severity
        self.requireHotPathAnnotation = requireHotPathAnnotation
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        pushCallable(
            name: node.name.text,
            parameters: node.signature.parameterClause.parameters,
            attributes: node.attributes
        )
        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        callableScopes.removeLast()
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        pushCallable(
            name: "init",
            parameters: node.signature.parameterClause.parameters,
            attributes: node.attributes
        )
        return .visitChildren
    }

    override func visitPost(_ node: InitializerDeclSyntax) {
        callableScopes.removeLast()
    }

    // A closure nested in a hot callable is a deferred body. Syntax alone does
    // not prove that it runs on the annotated path, so do not inherit the scope.
    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        callableScopes.isEmpty ? .visitChildren : .skipChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard !callableScopes.isEmpty else { return .visitChildren }

        for binding in node.bindings {
            guard let targetName = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else {
                continue
            }

            if let initializer = binding.initializer?.value,
               let source = copySource(in: initializer),
               let sourceLayout = lookup(source.name) {
                callableScopes[callableScopes.count - 1].bindings[targetName] = sourceLayout
                if shouldReport(sourceLayout) {
                    appendViolation(
                        declaration: node,
                        sourceName: source.name,
                        targetName: targetName,
                        kind: source.kind,
                        layout: sourceLayout
                    )
                }
                continue
            }

            if let type = binding.typeAnnotation?.type,
               let layout = layouts.layout(for: type) {
                callableScopes[callableScopes.count - 1].bindings[targetName] = layout
            }
        }
        return .visitChildren
    }

    private func pushCallable(
        name: String,
        parameters: FunctionParameterListSyntax,
        attributes: AttributeListSyntax
    ) {
        var bindings: [String: LocalStructLayout] = [:]
        for parameter in parameters {
            let parameterName = (parameter.secondName ?? parameter.firstName).text
            guard parameterName != "_", let layout = layouts.layout(for: parameter.type) else {
                continue
            }
            bindings[parameterName] = layout
        }
        callableScopes.append(CallableScope(
            name: name,
            performanceCritical: !requireHotPathAnnotation ||
                HotPathAnnotation.hasHotPathAttribute(attributes),
            bindings: bindings
        ))
    }

    private func copySource(in expression: ExprSyntax) -> (name: String, kind: CopyKind)? {
        if let explicit = expression.as(CopyExprSyntax.self),
           let reference = explicit.expression.as(DeclReferenceExprSyntax.self) {
            return (reference.baseName.text, .explicitCopy)
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return (reference.baseName.text, .duplicateBinding)
        }
        return nil
    }

    private func lookup(_ name: String) -> LocalStructLayout? {
        for scope in callableScopes.reversed() {
            if let binding = scope.bindings[name] {
                return binding
            }
        }
        return nil
    }

    private func shouldReport(_ layout: LocalStructLayout) -> Bool {
        guard let scope = callableScopes.last else { return false }
        return scope.performanceCritical && layout.minimumBytes >= sizeThreshold
    }

    private func appendViolation(
        declaration: VariableDeclSyntax,
        sourceName: String,
        targetName: String,
        kind: CopyKind,
        layout: LocalStructLayout
    ) {
        guard let scope = callableScopes.last else { return }
        let copyDescription = kind == .explicitCopy ? "explicit copy" : "duplicate binding"
        violations.append(
            ViolationBuilder(
                ruleId: "large-value-type",
                category: .performance,
                location: sourceFile.location(of: declaration)
            )
            .message(
                "Hot-path \(copyDescription) of local value type '\(layout.typeName)' has a " +
                    "known inline footprint of at least \(layout.minimumBytes) bytes; confirm " +
                    "the optimized copy traffic before changing ownership or representation"
            )
            .severity(severity)
            .matchedConstruct(declaration.trimmedDescription)
            .suggestFix(
                "Inspect release compiler-ownership evidence for this callable and benchmark the annotated workload"
            )
            .addContext(key: "callable_name", value: scope.name)
            .addContext(key: "copy_kind", value: kind.rawValue)
            .addContext(key: "source_binding", value: sourceName)
            .addContext(key: "target_binding", value: targetName)
            .addContext(key: "type_name", value: layout.typeName)
            .addContext(key: "minimum_inline_bytes", value: String(layout.minimumBytes))
            .addContext(
                key: "unknown_stored_property_count",
                value: String(layout.unknownStoredPropertyCount)
            )
            .addSupportingContext(key: "performanceScope", value: "explicit")
            .addSupportingContext(key: "requiredFollowUp", value: "compiler-ownership")
            .build()
        )
    }
}
