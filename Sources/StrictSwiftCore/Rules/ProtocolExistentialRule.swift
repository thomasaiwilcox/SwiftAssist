import Foundation
import SwiftSyntax

/// Detects existential types (any Protocol) that can impact performance
public final class ProtocolExistentialRule: Rule {
    public var id: String { "protocol-existential" }
    public var name: String { "Protocol Existential" }
    public var description: String { "Flags existential types (any Protocol) that can impact performance; suggests using generics when possible" }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .info }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let visitor = ProtocolExistentialVisitor(sourceFile: sourceFile)
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Syntax visitor that finds existential type usages
private final class ProtocolExistentialVisitor: SyntaxVisitor {
    let sourceFile: SourceFile
    var violations: [Violation] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    // Check variable declarations for existential types
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check each binding in the variable declaration
        for binding in node.bindings {
            if let typeAnnotation = binding.typeAnnotation {
                checkTypeForExistential(typeAnnotation.type, at: typeAnnotation)
            }
        }
        return .visitChildren
    }

    // Check function parameters for existential types
    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        checkTypeForExistential(node.type, at: node.type)
        return .visitChildren
    }

    // Check function return types for existential types
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let returnClause = node.signature.returnClause {
            checkTypeForExistential(returnClause.type, at: returnClause.type)
        }
        return .visitChildren
    }

    // Check typealiases for existential types
    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTypeForExistential(node.initializer.value, at: node.initializer.value)
        return .visitChildren
    }

    /// Check if a type uses an existential (any Protocol) and flag it if appropriate
    private func checkTypeForExistential(_ type: TypeSyntax, at node: some SyntaxProtocol) {
        // Skip if we're in an allowed context (collection, optional, composition)
        if isInAllowedContext(type) {
            return
        }

        // Look for SomeOrAnyTypeSyntax with 'any' specifier
        if let someOrAnyType = type.as(SomeOrAnyTypeSyntax.self) {
            // Check if it's specifically 'any' (not 'some')
            let specifier = someOrAnyType.someOrAnySpecifier
            if specifier.tokenKind == .keyword(.any) {
                // Check if the constraint is a protocol composition (any Protocol1 & Protocol2)
                if someOrAnyType.constraint.is(CompositionTypeSyntax.self) {
                    // Protocol composition is allowed - generics can't express this easily
                    return
                }
                
                let protocolName = someOrAnyType.constraint.trimmedDescription
                createViolation(for: protocolName, at: node)
            }
        }
    }

    /// Check if the type is in an allowed context where existentials are acceptable
    private func isInAllowedContext(_ type: TypeSyntax) -> Bool {
        // Check for array types: [any Protocol]
        if type.is(ArrayTypeSyntax.self) {
            return true
        }

        // Check for dictionary types: [String: any Protocol]
        if type.is(DictionaryTypeSyntax.self) {
            return true
        }

        // Check for optional types: (any Protocol)?
        if let optionalType = type.as(OptionalTypeSyntax.self) {
            // Check if the wrapped type is an existential
            if let someOrAnyType = optionalType.wrappedType.as(SomeOrAnyTypeSyntax.self) {
                let specifier = someOrAnyType.someOrAnySpecifier
                if specifier.tokenKind == .keyword(.any) {
                    return true
                }
            }
        }

        // Check for protocol composition: any Protocol1 & Protocol2
        if type.is(CompositionTypeSyntax.self) {
            return true
        }

        // Check if type contains an array or optional in its structure
        // This handles cases like Array<any Protocol> or Optional<any Protocol>
        let typeDescription = type.trimmedDescription
        if typeDescription.hasPrefix("[") && typeDescription.hasSuffix("]") {
            return true
        }
        if typeDescription.hasSuffix("?") && typeDescription.contains("any ") {
            // This catches (any Protocol)? patterns
            return true
        }

        return false
    }

    /// Create a violation for an existential type usage
    private func createViolation(for protocolName: String, at node: some SyntaxProtocol) {
        let location = sourceFile.location(of: node)
        
        let builder = ViolationBuilder(
            ruleId: "protocol-existential",
            category: .performance,
            location: location
        )
        .message("Existential type 'any \(protocolName)' uses runtime type erasure/dynamic dispatch; measure this site before considering a generic redesign")
        .severity(.info)
        .addContext(key: "protocol", value: protocolName)
        
        violations.append(builder.build())
    }
}
