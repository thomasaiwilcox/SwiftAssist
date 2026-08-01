import Foundation
import SwiftSyntax

/// Rule that identifies mutation of value types containing several COW buffers.
public final class CopyOnWriteRule: Rule, @unchecked Sendable {
    public var id: String { "copy-on-write" }
    public var name: String { "Copy-on-Write Optimization" }
    public var description: String { "Identifies value types whose mutations may detach several copy-on-write buffers" }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .info }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        
        let analyzer = CopyOnWriteAnalyzer(sourceFile: sourceFile, source: source)
        analyzer.walk(sourceFile.tree)
        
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
            .message("Value type '\(structName)' mutates \(analysis.cowBackedPropertyCount) copy-on-write collections; profile for buffer detachment after copies")
            .severity(.info)
            .addContext(key: "struct_name", value: structName)
            .addContext(key: "property_count", value: String(analysis.propertyCount))
            .addContext(key: "mutating_method_count", value: String(analysis.mutatingMethodCount))
            .addContext(key: "cow_backed_property_count", value: String(analysis.cowBackedPropertyCount))
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }
    
    // MARK: - Analysis
    
    private struct StructAnalysis {
        let propertyCount: Int
        let mutatingMethodCount: Int
        let cowBackedPropertyCount: Int
        let hasExistingCOW: Bool
        
        var shouldSuggestCOW: Bool {
            return propertyCount >= 3 &&
                   mutatingMethodCount > 0 &&
                   cowBackedPropertyCount >= 2 &&
                   !hasExistingCOW
        }
    }
    
    private func analyzeStruct(_ node: StructDeclSyntax) -> StructAnalysis {
        var propertyCount = 0
        var mutatingMethodCount = 0
        var cowBackedPropertyCount = 0
        
        // Check if struct already implements COW
        let hasExistingCOW = source.contains("isKnownUniquelyReferenced")
        
        // Analyze members
        for member in node.memberBlock.members {
            // Count stored properties
            if let varDecl = member.decl.as(VariableDeclSyntax.self),
               !varDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) {
                propertyCount += 1
                
                // Standard-library collections already implement COW. Several
                // such buffers in one mutating aggregate can detach together
                // after a copy; one buffer alone is not useful advice.
                if let type = varDecl.bindings.first?.typeAnnotation?.type {
                    if isCopyOnWriteCollection(type) {
                        cowBackedPropertyCount += 1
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
            cowBackedPropertyCount: cowBackedPropertyCount,
            hasExistingCOW: hasExistingCOW
        )
    }
    
    private func isCopyOnWriteCollection(_ type: TypeSyntax) -> Bool {
        let typeString = type.description.trimmingCharacters(in: .whitespacesAndNewlines)
        
        return typeString.starts(with: "Array") ||
               typeString.starts(with: "[") ||
               typeString.starts(with: "Dictionary") ||
               typeString.starts(with: "Set") ||
               typeString == "String"
    }
}
