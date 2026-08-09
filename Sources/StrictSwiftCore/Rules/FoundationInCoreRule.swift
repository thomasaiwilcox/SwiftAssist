import Foundation
import SwiftSyntax

/// Enforces explicitly configured framework restrictions in selected paths.
public final class FoundationInCoreRule: Rule {
    public var id: String { "foundation-in-core" }
    public var name: String { "Foundation in Core" }
    public var description: String { "Enforces configured forbidden modules in configured path components" }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { false }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }

        let forbiddenModules = Set(
            ruleConfig.parameter("forbiddenModules", defaultValue: [String]())
        )
        let restrictedPathComponents = Set(
            ruleConfig
                .parameter("restrictedPathComponents", defaultValue: [String]())
                .map {
                    $0.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
                        .lowercased()
                }
                .filter { !$0.isEmpty }
        )
        guard !forbiddenModules.isEmpty, !restrictedPathComponents.isEmpty else { return [] }

        let rootComponents = context.projectRoot.standardizedFileURL.pathComponents
        let fileComponents = sourceFile.url.standardizedFileURL.pathComponents
        let scopedPathComponents = fileComponents.starts(with: rootComponents)
            ? fileComponents.dropFirst(rootComponents.count)
            : fileComponents[...]
        guard let restrictedPathComponent = scopedPathComponents
                .map({ $0.lowercased() })
                .first(where: restrictedPathComponents.contains) else {
            return []
        }

        let analyzer = FoundationInCoreAnalyzer(
            sourceFile: sourceFile,
            forbiddenModules: forbiddenModules,
            restrictedPathComponent: restrictedPathComponent,
            severity: ruleConfig.severity
        )
        analyzer.walk(sourceFile.tree)

        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Finds configured forbidden imports after the caller proves the source path is restricted.
private final class FoundationInCoreAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let forbiddenModules: Set<String>
    private let restrictedPathComponent: String
    private let severity: DiagnosticSeverity
    var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        forbiddenModules: Set<String>,
        restrictedPathComponent: String,
        severity: DiagnosticSeverity
    ) {
        self.sourceFile = sourceFile
        self.forbiddenModules = forbiddenModules
        self.restrictedPathComponent = restrictedPathComponent
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check if importing Foundation
        guard let moduleName = node.path.first?.name.text else {
            return .visitChildren
        }

        guard forbiddenModules.contains(moduleName) else {
            return .visitChildren
        }

        let location = sourceFile.location(of: node)
        let violation = ViolationBuilder(
            ruleId: "foundation-in-core",
            category: .architecture,
            location: location
        )
        .message(
            "Path component '\(restrictedPathComponent)' imports "
                + "configured forbidden module '\(moduleName)'"
        )
        .severity(severity)
        .matchedConstruct(node.trimmedDescription)
        .addSupportingContext(key: "importedModule", value: moduleName)
        .addSupportingContext(key: "restrictedPathComponent", value: restrictedPathComponent)
        .build()

        violations.append(violation)

        return .skipChildren
    }
}
