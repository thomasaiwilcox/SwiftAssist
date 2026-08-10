import Foundation
import SwiftSyntax

/// Detects fatalError(), preconditionFailure(), and assertionFailure() calls which crash the application
public final class FatalErrorRule: Rule {
    public var id: String { "fatal-error" }
    public var name: String { "Fatal Error" }
    public var description: String {
        "Reports unqualified or Swift-qualified fatalError, preconditionFailure, and assertionFailure call spellings"
    }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        var violations: [Violation] = []
        let tree = sourceFile.tree

        let visitor = FatalErrorVisitor(
            sourceFile: sourceFile,
            collectionTypeNames: context.collectionConformingTypeNames()
        )
        visitor.walk(tree)
        violations = visitor.violations

        return violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Syntax visitor that finds fatalError(), preconditionFailure(), and assertionFailure() calls
private final class FatalErrorVisitor: SyntaxVisitor {
    let sourceFile: SourceFile
    let collectionTypeNames: Set<String>
    var violations: [Violation] = []
    
    /// Fatal/crash functions to detect
    private static let fatalFunctions: Set<String> = ["fatalError", "preconditionFailure", "assertionFailure"]

    init(sourceFile: SourceFile, collectionTypeNames: Set<String>) {
        self.sourceFile = sourceFile
        self.collectionTypeNames = collectionTypeNames
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Get the function name from the called expression
        let funcName: String
        
        if let identifier = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            funcName = identifier.baseName.text
        } else if let memberAccess = node.calledExpression.as(MemberAccessExprSyntax.self) {
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" else {
                return .visitChildren
            }
            funcName = memberAccess.declName.baseName.text
        } else {
            return .visitChildren
        }
        
        // Check if this is a fatal function call
        guard Self.fatalFunctions.contains(funcName) else {
            return .visitChildren
        }
        
        let location = sourceFile.location(of: node)

        var builder = ViolationBuilder(
            ruleId: "fatal-error",
            category: .safety,
            location: location
        )
        .message(message(for: funcName))
        .severity(.error)
        .matchedConstruct(node.trimmedDescription)
        .addSupportingContext(key: "matchedFunctionSpelling", value: funcName)
        .addContext(key: "terminationKind", value: terminationKind(for: funcName))

        switch funcName {
        case "preconditionFailure":
            builder = builder
                .suggestFix("Confirm this is a caller contract; use a recoverable error when callers can respond")
                .advisory(reason: "preconditionFailure explicitly models a failed API precondition; syntax cannot prove that the contract is inappropriate.")
        case "assertionFailure":
            builder = builder
                .suggestFix("Confirm this is a debug-only internal invariant; use a recoverable error for expected runtime failures")
                .advisory(reason: "assertionFailure explicitly models a debug assertion; syntax cannot prove that the invariant is inappropriate.")
        default:
            builder = builder
                .suggestFix("Use a precondition for a caller contract, an assertion for a debug-only internal invariant, or a recoverable error when the caller can respond")
        }

        if let context = collectionInvariantContext(for: node) {
            builder = builder
                .addContext(key: "terminationContext", value: "collection-invariant")
                .addSupportingContext(key: "collectionType", value: context.typeName)
                .addSupportingContext(key: "collectionCallable", value: context.callable)
                .addSupportingContext(key: "contextProvenance", value: "syntax-project-graph")
                .advisory(reason: "The termination call is inside a Collection-family indexing invariant and requires review rather than automatic rejection.")
        }

        violations.append(builder.build())

        return .visitChildren
    }

    private func message(for function: String) -> String {
        switch function {
        case "preconditionFailure":
            return "Call terminates execution when an API precondition is violated"
        case "assertionFailure":
            return "Call records a debug assertion failure"
        default:
            return "Call unconditionally terminates execution with fatalError"
        }
    }

    private func terminationKind(for function: String) -> String {
        switch function {
        case "preconditionFailure": return "precondition-contract"
        case "assertionFailure": return "debug-assertion"
        default: return "unrecoverable"
        }
    }

    private func collectionInvariantContext(
        for node: FunctionCallExprSyntax
    ) -> (typeName: String, callable: String)? {
        var current = Syntax(node).parent
        var callable: String?
        var enclosingTypes: [String] = []

        while let candidate = current {
            if callable == nil, let function = candidate.as(FunctionDeclSyntax.self) {
                callable = function.name.text
            } else if callable == nil, candidate.is(SubscriptDeclSyntax.self) {
                callable = "subscript"
            }
            if let declaration = candidate.as(StructDeclSyntax.self) {
                enclosingTypes.append(declaration.name.text)
            } else if let declaration = candidate.as(ClassDeclSyntax.self) {
                enclosingTypes.append(declaration.name.text)
            } else if let declaration = candidate.as(EnumDeclSyntax.self) {
                enclosingTypes.append(declaration.name.text)
            } else if let declaration = candidate.as(ExtensionDeclSyntax.self) {
                enclosingTypes.append(CollectionConformanceIndex.baseName(
                    declaration.extendedType.trimmedDescription
                ))
            }
            current = candidate.parent
        }

        guard let typeName = enclosingTypes.first(where: collectionTypeNames.contains),
              let callable else { return nil }
        let normalized = callable.lowercased()
        let isIndexOperation = callable == "subscript" ||
            normalized.contains("index") ||
            normalized.contains("offset") ||
            normalized.contains("distance") ||
            normalized.contains("position") ||
            normalized.contains("normalize")
        guard isIndexOperation else { return nil }
        return (typeName, callable)
    }
}

enum CollectionConformanceIndex {
    private static let protocols: Set<String> = [
        "Collection", "BidirectionalCollection", "RandomAccessCollection",
        "MutableCollection",
    ]

    static func typeNames(in sourceFiles: [SourceFile]) -> Set<String> {
        let collector = Collector()
        for sourceFile in sourceFiles { collector.walk(sourceFile.tree) }
        return collector.typeNames
    }

    static func baseName(_ spelling: String) -> String {
        spelling.split(separator: ".").last.map(String.init)?
            .split(separator: "<").first.map(String.init) ?? spelling
    }

    private final class Collector: SyntaxVisitor {
        var typeNames = Set<String>()

        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node.name.text, inheritance: node.inheritanceClause)
            return .visitChildren
        }

        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node.name.text, inheritance: node.inheritanceClause)
            return .visitChildren
        }

        override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node.name.text, inheritance: node.inheritanceClause)
            return .visitChildren
        }

        override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
            record(
                CollectionConformanceIndex.baseName(node.extendedType.trimmedDescription),
                inheritance: node.inheritanceClause
            )
            return .visitChildren
        }

        private func record(_ name: String, inheritance: InheritanceClauseSyntax?) {
            guard inheritance?.inheritedTypes.contains(where: {
                CollectionConformanceIndex.protocols.contains(
                    CollectionConformanceIndex.baseName($0.type.trimmedDescription)
                )
            }) == true else { return }
            typeNames.insert(name)
        }
    }
}
