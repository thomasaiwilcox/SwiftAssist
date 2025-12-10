import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that suggests copy-on-write optimization for value types with mutating methods
public final class CopyOnWriteRule: Rule, @unchecked Sendable {
    public var id: String { "copy-on-write" }
    public var name: String { "Copy-on-Write Optimization" }
    public var description: String { "Suggests copy-on-write optimization for value types with mutating methods to avoid unnecessary copies" }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .info }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = CopyOnWriteAnalyzer(sourceFile: sourceFile, source: source)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes structs for copy-on-write optimization opportunities
private class CopyOnWriteAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let source: String
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile, source: String) {
        self.sourceFile = sourceFile
        self.source = source
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        let structName = node.name.text
        
        // Analyze the struct for COW optimization opportunity
        let analysis = analyzeStruct(node)
        
        // Check if COW optimization should be suggested
        if analysis.shouldSuggestCOW {
            let location = sourceFile.location(of: node)
            
            let violation = ViolationBuilder(
                ruleId: "copy-on-write",
                category: .performance,
                location: location
            )
            .message("Consider implementing copy-on-write for value type '\(structName)' with mutating methods to optimize performance")
            .severity(.info)
            .addContext(key: "struct_name", value: structName)
            .addContext(key: "property_count", value: String(analysis.propertyCount))
            .addContext(key: "mutating_method_count", value: String(analysis.mutatingMethodCount))
            .addContext(key: "has_reference_types", value: String(analysis.hasReferenceTypes))
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    // MARK: - Analysis
    
    private struct StructAnalysis {
        let propertyCount: Int
        let mutatingMethodCount: Int
        let hasReferenceTypes: Bool
        let hasExistingCOW: Bool
        
        var shouldSuggestCOW: Bool {
            return propertyCount >= 2 &&
                   mutatingMethodCount > 0 &&
                   hasReferenceTypes &&
                   !hasExistingCOW
        }
    }
    
    private func analyzeStruct(_ node: StructDeclSyntax) -> StructAnalysis {
        var propertyCount = 0
        var mutatingMethodCount = 0
        var hasReferenceTypes = false
        
        // Check if struct already implements COW
        let hasExistingCOW = source.contains("isKnownUniquelyReferenced")
        
        // Analyze members
        for member in node.memberBlock.members {
            // Count stored properties
            if let varDecl = member.decl.as(VariableDeclSyntax.self),
               !varDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) {
                propertyCount += 1
                
                // Check if property is a reference type
                if let type = varDecl.bindings.first?.typeAnnotation?.type {
                    if isReferenceType(type) {
                        hasReferenceTypes = true
                    }
                }
            }
            
            // Count mutating methods
            if let funcDecl = member.decl.as(FunctionDeclSyntax.self) {
                if funcDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.mutating) }) {
                    mutatingMethodCount += 1
                }
            }
        }
        
        return StructAnalysis(
            propertyCount: propertyCount,
            mutatingMethodCount: mutatingMethodCount,
            hasReferenceTypes: hasReferenceTypes,
            hasExistingCOW: hasExistingCOW
        )
    }
    
    private func isReferenceType(_ type: TypeSyntax) -> Bool {
        let typeString = type.description.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Check for common reference types
        return typeString.starts(with: "Array") ||
               typeString.starts(with: "[") ||
               typeString.starts(with: "Dictionary") ||
               typeString.starts(with: "Set") ||
               typeString.hasSuffix("Storage") || // Common COW storage pattern
               typeString.contains("class") ||
               (typeString.first?.isUppercase == true && !isKnownValueType(typeString))
    }
    
    private func isKnownValueType(_ type: String) -> Bool {
        let valueTypes = ["Int", "Double", "Float", "Bool", "String", "Character", 
                         "UInt", "Int8", "Int16", "Int32", "Int64",
                         "UInt8", "UInt16", "UInt32", "UInt64",
                         "CGFloat", "CGPoint", "CGSize", "CGRect"]
        return valueTypes.contains(type)
    }
}
