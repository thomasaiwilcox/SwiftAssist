import Foundation
import SwiftSyntax

/// Splits the compiler's shared-mutable-state diagnostic by the syntax scope
/// of its declaration. The diagnostic ID supplies semantic authority; syntax
/// only distinguishes file-scope variables from static type properties.
enum SwiftPMSharedMutableStateClassifier {
    static let diagnosticId = "shared_mutable_state_decl"
    static let placeholderRuleId = "swiftassist-shared-mutable-state-declaration"
    static let ruleIds: Set<String> = ["global-state", "mutable-static"]

    static func classify(
        _ findings: [CompilerDiagnosticEvidence],
        sources: [String: Data],
        projectRoot: URL,
        requestedRuleIds: Set<String>,
        moduleName: String
    ) throws -> [CompilerDiagnosticEvidence] {
        let context = ClassificationContext(
            sources: sources,
            projectRoot: projectRoot,
            requestedRuleIds: requestedRuleIds,
            moduleName: moduleName
        )
        var declarationsByFile: [String: SharedMutableStateDeclarationIndex] = [:]
        var result: [CompilerDiagnosticEvidence] = []
        result.reserveCapacity(findings.count)

        for finding in findings {
            guard finding.ruleId == placeholderRuleId else {
                result.append(finding)
                continue
            }
            if let classified = try classifiedFinding(
                finding,
                context: context,
                declarationsByFile: &declarationsByFile
            ) {
                result.append(classified)
            }
        }
        return result
    }

    private static func classifiedFinding(
        _ finding: CompilerDiagnosticEvidence,
        context: ClassificationContext,
        declarationsByFile: inout [String: SharedMutableStateDeclarationIndex]
    ) throws -> CompilerDiagnosticEvidence? {
        guard finding.diagnosticId == diagnosticId,
              let data = context.sources[finding.file],
              let source = String(data: data, encoding: .utf8) else {
            throw invalidStream(
                context.moduleName,
                "shared mutable-state evidence is missing its stable ID or UTF-8 source"
            )
        }
        let sourceFile = declarationsByFile[finding.file]?.sourceFile ?? SourceFile(
            url: context.projectRoot.appendingPathComponent(finding.file),
            source: source
        )
        let index = declarationsByFile[finding.file] ??
            SharedMutableStateDeclarationIndex(sourceFile: sourceFile)
        declarationsByFile[finding.file] = index
        guard let offset = sourceFile.utf8Offset(line: finding.line, column: finding.column),
              let scope = index.scope(at: offset) else {
            throw invalidStream(
                context.moduleName,
                "\(diagnosticId) at \(finding.file):\(finding.line):\(finding.column) " +
                    "does not identify a supported variable binding"
            )
        }
        guard context.requestedRuleIds.contains(scope.ruleId) else { return nil }

        var context = finding.supportingContext
        context["compilerDeclarationScope"] = scope.contextValue
        context["swiftassistDiagnosticClassifier"] = "swift-syntax-declaration-scope"
        return CompilerDiagnosticEvidence(
            ruleId: scope.ruleId,
            invocationId: finding.invocationId,
            factKind: finding.factKind,
            diagnosticId: finding.diagnosticId,
            declarationUSR: finding.declarationUSR,
            message: finding.message,
            file: finding.file,
            line: finding.line,
            column: finding.column,
            matchedConstruct: finding.matchedConstruct,
            supportingContext: context
        )
    }

    private static func invalidStream(
        _ moduleName: String,
        _ detail: String
    ) -> SwiftPMCompilerDiagnosticCaptureError {
        .invalidDiagnosticStream(module: moduleName, detail: detail)
    }

    private struct ClassificationContext {
        let sources: [String: Data]
        let projectRoot: URL
        let requestedRuleIds: Set<String>
        let moduleName: String
    }
}

private struct SharedMutableStateDeclarationIndex {
    let sourceFile: SourceFile
    private let bindings: [Binding]

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        let collector = SharedMutableStateBindingCollector()
        collector.walk(sourceFile.tree)
        bindings = collector.bindings
    }

    func scope(at offset: Int) -> SharedMutableStateScope? {
        bindings.first { $0.range.contains(offset) }?.scope
    }

    fileprivate struct Binding {
        let range: Swift.Range<Int>
        let scope: SharedMutableStateScope
    }
}

private enum SharedMutableStateScope {
    case file
    case type

    var ruleId: String {
        switch self {
        case .file: "global-state"
        case .type: "mutable-static"
        }
    }

    var contextValue: String {
        switch self {
        case .file: "file"
        case .type: "type"
        }
    }
}

private final class SharedMutableStateBindingCollector: SyntaxVisitor {
    var bindings: [SharedMutableStateDeclarationIndex.Binding] = []

    init() {
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard node.bindingSpecifier.tokenKind == .keyword(.var),
              let scope = declarationScope(of: node) else {
            return .skipChildren
        }
        for binding in node.bindings {
            let start = binding.pattern.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = binding.pattern.endPositionBeforeTrailingTrivia.utf8Offset
            guard start < end else { continue }
            bindings.append(.init(range: start..<end, scope: scope))
        }
        return .skipChildren
    }

    private func declarationScope(of node: VariableDeclSyntax) -> SharedMutableStateScope? {
        let isStatic = node.modifiers.contains {
            $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
        }
        var ancestor = Syntax(node).parent
        while let current = ancestor {
            if current.is(MemberBlockSyntax.self) {
                return isStatic ? .type : nil
            }
            if current.is(SourceFileSyntax.self) {
                return isStatic ? nil : .file
            }
            if current.is(CodeBlockSyntax.self) || current.is(ClosureExprSyntax.self) {
                return nil
            }
            ancestor = current.parent
        }
        return nil
    }
}
