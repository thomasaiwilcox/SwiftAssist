import Foundation
import SwiftSyntax

/// Reports explicit existential representation in declared performance-critical code.
public final class ProtocolExistentialRule: Rule {
    public static let version = "1.1.0"

    public let id = "protocol-existential"
    public let name = "Protocol Existential"
    public let description =
        "Reports explicit existential types in declared hot paths where dispatch or boxing cost is unmeasured"
    public let category = RuleCategory.performance
    public let defaultSeverity = DiagnosticSeverity.info
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else { return [] }

        let visitor = ProtocolExistentialVisitor(
            sourceFile: sourceFile,
            severity: configuration.severity,
            requireHotPathAnnotation: configuration.parameter(
                "requireHotPathAnnotation",
                defaultValue: true
            )
        )
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }
}

private final class ProtocolExistentialVisitor: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let requireHotPathAnnotation: Bool
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        requireHotPathAnnotation: Bool
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.requireHotPathAnnotation = requireHotPathAnnotation
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for binding in node.bindings {
            if let type = binding.typeAnnotation?.type {
                reportExistentials(in: type, siteKind: "binding", contextNode: node)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        reportExistentials(in: node.type, siteKind: "parameter", contextNode: node)
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let type = node.signature.returnClause?.type {
            reportExistentials(in: type, siteKind: "return", contextNode: node)
        }
        return .visitChildren
    }

    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
        reportExistentials(
            in: node.initializer.value,
            siteKind: "typealias",
            contextNode: node
        )
        return .visitChildren
    }

    private func reportExistentials(
        in type: TypeSyntax,
        siteKind: String,
        contextNode: some SyntaxProtocol
    ) {
        let hotPath = hasLocalHotPathEvidence(contextNode)
        guard (!requireHotPathAnnotation || hotPath),
              !hasIntentionalExistentialRationale(contextNode) else {
            return
        }

        let collector = ExplicitExistentialCollector()
        collector.walk(type)
        for existential in collector.existentials {
            let constraint = existential.constraint.trimmedDescription
            violations.append(
                ViolationBuilder(
                    ruleId: "protocol-existential",
                    category: .performance,
                    location: sourceFile.location(of: existential)
                )
                .message(
                    "\(hotPath ? "Hot-path" : "Explicit") \(siteKind) uses existential type " +
                        "'any \(constraint)'; dispatch or boxing cost is unmeasured"
                )
                .suggestFix(
                    "Measure this path; preserve the existential when heterogeneity or type erasure " +
                        "is required, and consider generics only when semantics remain equivalent"
                )
                .severity(severity)
                .matchedConstruct(existential.trimmedDescription)
                .addSupportingContext(key: "existentialConstraint", value: constraint)
                .addSupportingContext(key: "siteKind", value: siteKind)
                .addSupportingContext(
                    key: "hotPathEvidence",
                    value: hotPath ? "annotation" : "configuration-disabled-requirement"
                )
                .addSupportingContext(key: "runtimeCostEvidence", value: "unmeasured")
                .addSupportingContext(key: "heterogeneityRequirement", value: "unproven")
                .addSupportingContext(
                    key: "transformationAuthority",
                    value: "measurement-and-semantics-review"
                )
                .stableIdentityKey(
                    "\(siteKind)|\(constraint)|" +
                        "\(existential.positionAfterSkippingLeadingTrivia.utf8Offset)"
                )
                .build()
            )
        }
    }

    private func hasLocalHotPathEvidence(_ node: some SyntaxProtocol) -> Bool {
        var current: Syntax? = Syntax(node)
        while let syntax = current {
            if let function = syntax.as(FunctionDeclSyntax.self) {
                return HotPathAnnotation.hasHotPathAttribute(function.attributes)
            }
            if let initializer = syntax.as(InitializerDeclSyntax.self) {
                return HotPathAnnotation.hasHotPathAttribute(initializer.attributes)
            }
            if let variable = syntax.as(VariableDeclSyntax.self),
               HotPathAnnotation.hasHotPathAttribute(variable.attributes) {
                return true
            }
            if syntax.is(ClosureExprSyntax.self) {
                return false
            }
            current = syntax.parent
        }
        return false
    }

    private func hasIntentionalExistentialRationale(_ node: some SyntaxProtocol) -> Bool {
        var current: Syntax? = Syntax(node)
        while let syntax = current {
            for piece in syntax.leadingTrivia {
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
                guard let marker = comment.range(of: "existential-dispatch:"),
                      !comment[marker.upperBound...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "*/"))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .isEmpty else {
                    continue
                }
                return true
            }
            if syntax.is(CodeBlockItemSyntax.self) || syntax.is(ClosureExprSyntax.self) {
                return false
            }
            current = syntax.parent
        }
        return false
    }
}

private final class ExplicitExistentialCollector: SyntaxVisitor {
    private(set) var existentials: [SomeOrAnyTypeSyntax] = []

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: SomeOrAnyTypeSyntax) -> SyntaxVisitorContinueKind {
        guard node.someOrAnySpecifier.tokenKind == .keyword(.any) else {
            return .visitChildren
        }
        existentials.append(node)
        return .skipChildren
    }
}
