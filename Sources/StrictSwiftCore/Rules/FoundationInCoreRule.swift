import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects Foundation imports in Core/Domain modules
public final class FoundationInCoreRule: Rule, @unchecked Sendable {
    public var id: String { "foundation-in-core" }
    public var name: String { "Foundation in Core" }
    public var description: String { "Detects Foundation imports in Core/Domain modules; suggests keeping domain logic framework-independent" }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .info }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = FoundationInCoreAnalyzer(sourceFile: sourceFile)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes Foundation imports in Core/Domain modules
private class FoundationInCoreAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check if importing Foundation
        guard let moduleName = node.path.first?.name.text else {
            return .visitChildren
        }
        
        // Only flag Foundation (and CoreFoundation)
        let problematicImports = ["Foundation", "CoreFoundation"]
        guard problematicImports.contains(moduleName) else {
            return .visitChildren
        }
        
        // Check if we're in a Core/Domain module
        let filePath = sourceFile.url.path
        if isCoreOrDomainModule(filePath) {
            let location = sourceFile.location(of: node)
            let currentModule = inferModuleFromPath(filePath)
            
            let violation = ViolationBuilder(
                ruleId: "foundation-in-core",
                category: .architecture,
                location: location
            )
            .message("Core/Domain module '\(currentModule)' imports \(moduleName); consider keeping domain logic framework-independent using protocols or value types")
            .severity(.info)
            .addContext(key: "imported_module", value: moduleName)
            .addContext(key: "current_module", value: currentModule)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    // MARK: - Helper Methods
    
    private func isCoreOrDomainModule(_ path: String) -> Bool {
        let lowercasePath = path.lowercased()
        
        // Check for common Core/Domain naming patterns
        let corePatterns = ["core", "domain", "business", "entity", "entities", "model"]
        
        for pattern in corePatterns {
            if lowercasePath.contains("/\(pattern)/") || 
               lowercasePath.contains("/\(pattern)logic/") ||
               lowercasePath.hasSuffix("\(pattern).swift") {
                return true
            }
        }
        
        return false
    }
    
    private func inferModuleFromPath(_ path: String) -> String {
        let components = path.split(separator: "/")
        
        if let sourcesIndex = components.firstIndex(of: "Sources"),
           sourcesIndex + 1 < components.count {
            return String(components[sourcesIndex + 1])
        }
        
        // Try to extract from file name
        if let lastComponent = components.last {
            let fileName = String(lastComponent)
            if let dotIndex = fileName.firstIndex(of: ".") {
                return String(fileName[..<dotIndex])
            }
            return fileName
        }
        
        return "Unknown"
    }
}
