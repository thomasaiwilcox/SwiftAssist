import Foundation
import SwiftSyntax

/// Enforces explicitly configured framework restrictions in selected paths.
public final class FoundationInCoreRule: Rule, @unchecked Sendable {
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
        
        let forbiddenModules = ruleConfig.parameter("forbiddenModules", defaultValue: [String]())
        let restrictedPathComponents = ruleConfig.parameter("restrictedPathComponents", defaultValue: [String]())
        guard !forbiddenModules.isEmpty, !restrictedPathComponents.isEmpty else { return [] }

        let analyzer = FoundationInCoreAnalyzer(
            sourceFile: sourceFile,
            forbiddenModules: Set(forbiddenModules),
            restrictedPathComponents: Set(restrictedPathComponents.map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "/\\")).lowercased()
            }),
            severity: ruleConfig.severity
        )
        analyzer.walk(sourceFile.tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes Foundation imports in Core/Domain modules
private class FoundationInCoreAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let forbiddenModules: Set<String>
    private let restrictedPathComponents: Set<String>
    private let severity: DiagnosticSeverity
    var violations: [Violation] = []
    
    init(
        sourceFile: SourceFile,
        forbiddenModules: Set<String>,
        restrictedPathComponents: Set<String>,
        severity: DiagnosticSeverity
    ) {
        self.sourceFile = sourceFile
        self.forbiddenModules = forbiddenModules
        self.restrictedPathComponents = restrictedPathComponents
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
        
        let filePath = sourceFile.url.path
        if let restrictedComponent = restrictedPathComponent(in: filePath) {
            let location = sourceFile.location(of: node)
            
            let violation = ViolationBuilder(
                ruleId: "foundation-in-core",
                category: .architecture,
                location: location
            )
            .message("Path component '\(restrictedComponent)' imports configured forbidden module '\(moduleName)'")
            .severity(severity)
            .matchedConstruct(node.trimmedDescription)
            .addSupportingContext(key: "importedModule", value: moduleName)
            .addSupportingContext(key: "restrictedPathComponent", value: restrictedComponent)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    
    // MARK: - Helper Methods
    
    private func restrictedPathComponent(in path: String) -> String? {
        let components = URL(fileURLWithPath: path).pathComponents.map { $0.lowercased() }
        return components.first { restrictedPathComponents.contains($0) }
    }
}
