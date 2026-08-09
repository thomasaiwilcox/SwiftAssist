import Foundation
import SwiftSyntax

/// Reports a source-visible alias of a standard-library copy-on-write value
/// followed by mutation of that alias. This is an advisory detach candidate,
/// not proof that a buffer copy survives compilation or occurs at runtime.
public final class CopyOnWriteRule: Rule {
    public static let version = "1.1.0"

    public let id = "copy-on-write"
    public let name = "Copy-on-Write Alias and Mutation"
    public let description =
        "Reports undocumented copy-on-write collection aliases that are subsequently mutated within one covered function"
    public let category = RuleCategory.performance
    public let defaultSeverity = DiagnosticSeverity.info
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else { return [] }
        let analyzer = CopyOnWriteFlowAnalyzer(
            sourceFile: sourceFile,
            severity: configuration.severity
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }
}

private final class CopyOnWriteFlowAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let body = node.body else { return .skipChildren }
        let collector = COWFunctionFlowCollector(
            sourceFile: sourceFile,
            severity: severity,
            parameters: node.signature.parameterClause.parameters
        )
        collector.walk(body)
        violations.append(contentsOf: collector.violations)
        return .skipChildren
    }
}

private final class COWFunctionFlowCollector: SyntaxAnyVisitor {
    private struct Alias {
        let original: String
        let location: Location
        let position: AbsolutePosition
    }

    private static let mutatingMethods: Set<String> = [
        "append", "appendContentsOf", "insert", "remove", "removeAll",
        "removeFirst", "removeLast", "replaceSubrange", "reserveCapacity",
        "sort", "shuffle", "swapAt", "updateValue", "merge",
    ]

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private var knownCOWValues: Set<String>
    private var aliases: [String: Alias] = [:]
    private var reportedAliases = Set<String>()
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        parameters: FunctionParameterListSyntax
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.knownCOWValues = Set(parameters.compactMap { parameter in
            Self.isCOWType(parameter.type) ? parameter.secondName?.text ?? parameter.firstName.text : nil
        })
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        // An escaping or concurrently executed closure is a different flow
        // region; syntax alone cannot order its mutation against this scope.
        .skipChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        // A local function has its own invocation order and parameter flow.
        .skipChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else {
                continue
            }
            if binding.typeAnnotation.map({ Self.isCOWType($0.type) }) == true ||
                binding.initializer.map({ Self.isCOWExpression($0.value) }) == true {
                knownCOWValues.insert(name)
            }
            guard node.bindingSpecifier.tokenKind == .keyword(.var),
                  !Self.hasIntentionalCopyRationale(node),
                  let initializer = binding.initializer?.value,
                  let original = Self.rootIdentifier(initializer),
                  knownCOWValues.contains(original) else { continue }
            aliases[name] = Alias(
                original: original,
                location: sourceFile.location(of: binding),
                position: binding.positionAfterSkippingLeadingTrivia
            )
            knownCOWValues.insert(name)
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              Self.mutatingMethods.contains(member.declName.baseName.text),
              let base = member.base,
              let aliasName = Self.rootIdentifier(base),
              let alias = aliases[aliasName],
              alias.position < node.positionAfterSkippingLeadingTrivia,
              reportedAliases.insert(aliasName).inserted else {
            return .visitChildren
        }
        violations.append(
            ViolationBuilder(ruleId: "copy-on-write", category: .performance, location: sourceFile.location(of: node))
                .message("Copy-on-write value '\(alias.original)' is aliased as '\(aliasName)' and then mutated; this may detach storage, but no compiled copy or runtime allocation is established")
                .suggestFix("Measure the path; mutate unique storage in place when possible, or document an intentional value-semantic copy with 'copy-on-write: <reason>'")
                .severity(severity)
                .matchedConstruct(node.trimmedDescription)
                .addRelatedLocation(alias.location)
                .addSupportingContext(key: "original", value: alias.original)
                .addSupportingContext(key: "alias", value: aliasName)
                .addSupportingContext(key: "mutation", value: member.declName.baseName.text)
                .addSupportingContext(key: "compiledCopyEvidence", value: "unavailable")
                .addSupportingContext(key: "transformationAuthority", value: "measurement-or-rationale-required")
                .stableIdentityKey("\(alias.original)|\(aliasName)|\(alias.location.line)")
                .build()
        )
        return .visitChildren
    }

    private static func isCOWType(_ type: TypeSyntax) -> Bool {
        let value = type.trimmedDescription
        return value.hasPrefix("[") || value.hasPrefix("Array<") ||
            value.hasPrefix("Dictionary<") || value.hasPrefix("Set<") ||
            value == "String" || value.hasPrefix("ContiguousArray<")
    }

    private static func isCOWExpression(_ expression: ExprSyntax) -> Bool {
        if expression.is(ArrayExprSyntax.self) || expression.is(DictionaryExprSyntax.self) ||
            expression.is(StringLiteralExprSyntax.self) {
            return true
        }
        let value = expression.trimmedDescription
        return value.hasPrefix("Array(") || value.hasPrefix("Array<") ||
            value.hasPrefix("Dictionary(") || value.hasPrefix("Dictionary<") ||
            value.hasPrefix("Set(") || value.hasPrefix("Set<") ||
            value.hasPrefix("String(") || value.hasPrefix("ContiguousArray(")
    }

    private static func rootIdentifier(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text
        }
        if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base {
            return rootIdentifier(base)
        }
        return nil
    }

    private static func hasIntentionalCopyRationale(_ declaration: VariableDeclSyntax) -> Bool {
        for piece in declaration.leadingTrivia {
            let comment: String
            switch piece {
            case .lineComment(let text),
                 .docLineComment(let text),
                 .blockComment(let text),
                 .docBlockComment(let text):
                comment = text.lowercased()
            default:
                continue
            }

            guard let marker = comment.range(of: "copy-on-write:"),
                  !comment[marker.upperBound...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "*/"))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty else {
                continue
            }
            return true
        }
        return false
    }
}
