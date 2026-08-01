import Foundation
import SwiftSyntax

/// Enforces explicit import policy. It does not infer architectural layers from names.
public final class ImportDirectionRule: Rule {
    public var id: String { "import-direction" }
    public var name: String { "Import Direction" }
    public var description: String {
        "Enforces configured forbidden modules, anchored module globs, test imports, and import-count limits"
    }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { false }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let forbiddenImports = Set(configuration.parameter("forbiddenImports", defaultValue: [String]()))
        let forbiddenPatterns = configuration.parameter("forbiddenImportPatterns", defaultValue: [String]())
        let allowTestImports = configuration.parameter("allowTestImports", defaultValue: true)
        let maxImports: Int? = {
            guard case .integerValue(let value) = configuration.parameters["maxImportsPerFile"] else { return nil }
            return value
        }()

        let collector = ImportPolicyCollector(sourceFile: sourceFile)
        collector.walk(sourceFile.tree)

        var findings: [Violation] = []
        for importedModule in collector.imports {
            let forbiddenByName = forbiddenImports.contains(importedModule.name)
            let forbiddenByPattern = forbiddenPatterns.contains {
                ConfiguredDependencyPolicy.matches(pattern: $0, candidate: importedModule.name)
            }
            let forbiddenTestModule = !allowTestImports && ["Testing", "XCTest"].contains(importedModule.name)
            guard forbiddenByName || forbiddenByPattern || forbiddenTestModule else { continue }

            let reason = forbiddenTestModule ? "test module" : "configured import policy"
            findings.append(
                ViolationBuilder(ruleId: id, category: category, location: importedModule.location)
                    .message("Import '\(importedModule.name)' is prohibited by \(reason)")
                    .suggestFix("Remove the import or change the configured dependency boundary")
                    .severity(configuration.severity)
                    .matchedConstruct(importedModule.construct)
                    .addSupportingContext(key: "module", value: importedModule.name)
                    .build()
            )
        }

        if let maxImports, collector.imports.count > maxImports, let first = collector.imports.first {
            findings.append(
                ViolationBuilder(ruleId: id, category: category, location: first.location)
                    .message("File imports \(collector.imports.count) modules (configured limit: \(maxImports))")
                    .suggestFix("Reduce imports or split the file along explicit module boundaries")
                    .severity(configuration.severity)
                    .matchedConstruct(first.construct)
                    .addSupportingContext(key: "importCount", value: String(collector.imports.count))
                    .addSupportingContext(key: "configuredLimit", value: String(maxImports))
                    .build()
            )
        }

        return findings
    }
}

private struct ImportedModule: Sendable {
    let name: String
    let location: Location
    let construct: String
}

private final class ImportPolicyCollector: SyntaxVisitor {
    private let sourceFile: SourceFile
    private(set) var imports: [ImportedModule] = []

    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        // Policy is module-based. Selective imports such as
        // `import struct Foundation.Date` still import Foundation.
        guard let module = node.path.first?.name.text else {
            return .skipChildren
        }
        imports.append(
            ImportedModule(
                name: module,
                location: sourceFile.location(of: node),
                construct: node.trimmedDescription
            )
        )
        return .skipChildren
    }
}
