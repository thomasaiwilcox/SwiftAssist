import Foundation
import SwiftSyntax

/// Rule that detects large value types passed by value
public final class LargeValueTypeRule: Rule, @unchecked Sendable {
    public var id: String { "large-value-type" }
    public var name: String { "Large Value Type" }
    public var description: String { "Estimates stored value-type layout and identifies large values passed or returned by value for measurement" }
    public var category: RuleCategory { .performance }
    public var defaultSeverity: DiagnosticSeverity { .info }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let sizeThreshold = ruleConfig.parameter("maxStructSize", defaultValue: 256)
        let analyzer = LargeValueTypeAnalyzer(sourceFile: sourceFile, sizeThreshold: sizeThreshold)
        analyzer.walk(sourceFile.tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes large value type usage
private class LargeValueTypeAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []
    private var structSizes: [String: Int] = [:]
    private let sizeThreshold: Int
    
    init(sourceFile: SourceFile, sizeThreshold: Int) {
        self.sourceFile = sourceFile
        self.sizeThreshold = sizeThreshold
        super.init(viewMode: .sourceAccurate)
    }
    
    // MARK: - Struct Size Calculation
    
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        let structName = node.name.text
        let estimatedSize = calculateStructSize(node)
        
        structSizes[structName] = estimatedSize
        
        return .visitChildren
    }
    
    private func calculateStructSize(_ node: StructDeclSyntax) -> Int {
        var totalSize = 0
        
        for member in node.memberBlock.members {
            if let varDecl = member.decl.as(VariableDeclSyntax.self),
               !varDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }) {
                
                if let type = varDecl.bindings.first?.typeAnnotation?.type {
                    totalSize += estimateTypeSize(type)
                }
            }
        }
        
        return totalSize
    }
    
    private func estimateTypeSize(_ type: TypeSyntax) -> Int {
        let typeString = type.description.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Large collection types
        if typeString.starts(with: "Array") || typeString.starts(with: "[") ||
           typeString.starts(with: "Dictionary") ||
           typeString.starts(with: "Set") {
            return 8 // Conservative one-word buffer reference estimate.
        }
        if typeString == "String" {
            return 16 // Current 64-bit ABI-sized estimate; still advisory.
        }
        
        // Check if it's a struct we've seen
        if let knownSize = structSizes[typeString] {
            return knownSize
        }
        
        // Default size for unknown types (pointer/word size)
        return 8
    }
    
    // MARK: - Parameter Checking
    
    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        // Skip inout parameters (already optimized)
        let typeString = node.type.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if typeString.starts(with: "inout ") {
            return .visitChildren
        }
        
        // Check parameter type
        if let type = node.type.as(IdentifierTypeSyntax.self) {
            let typeName = type.name.text
            
            if let size = structSizes[typeName], size >= sizeThreshold {
                let paramName = node.firstName.text
                let location = sourceFile.location(of: node)
                
                let violation = ViolationBuilder(
                    ruleId: "large-value-type",
                    category: .performance,
                    location: location
                )
                .message("Value type '\(typeName)' has an estimated stored layout of \(size) bytes and is passed by value; measure copy costs in a hot path before redesigning it")
                .severity(.info)
                .addContext(key: "type_name", value: typeName)
                .addContext(key: "parameter_name", value: paramName)
                .addContext(key: "estimated_size", value: String(size))
                .build()
                
                violations.append(violation)
            }
        }
        
        return .visitChildren
    }
    
    // MARK: - Return Type Checking
    
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check return type
        if let returnClause = node.signature.returnClause,
           let returnType = returnClause.type.as(IdentifierTypeSyntax.self) {
            let typeName = returnType.name.text
            
            if let size = structSizes[typeName], size >= sizeThreshold {
                let funcName = node.name.text
                let location = sourceFile.location(of: returnClause)
                
                let violation = ViolationBuilder(
                    ruleId: "large-value-type",
                    category: .performance,
                    location: location
                )
                .message("Value type '\(typeName)' has an estimated stored layout of \(size) bytes and is returned by value; measure copy costs in a hot path before redesigning it")
                .severity(.info)
                .addContext(key: "type_name", value: typeName)
                .addContext(key: "function_name", value: funcName)
                .addContext(key: "estimated_size", value: String(size))
                .build()
                
                violations.append(violation)
            }
        }
        
        return .visitChildren
    }
}
