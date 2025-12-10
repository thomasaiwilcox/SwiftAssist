import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects large value types passed by value
public final class LargeValueTypeRule: Rule, @unchecked Sendable {
    public var id: String { "large-value-type" }
    public var name: String { "Large Value Type" }
    public var description: String { "Detects large value types passed by value that may benefit from inout parameters or reference semantics" }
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
        
        let analyzer = LargeValueTypeAnalyzer(sourceFile: sourceFile)
        analyzer.walk(tree)
        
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
    private let sizeThreshold = 64 // bytes
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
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
           typeString.starts(with: "Set") ||
           typeString == "String" {
            return 24 // 3-word struct (pointer, count, capacity)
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
                .message("Large value type '\(typeName)' (estimated \(size) bytes) passed by value; consider using inout parameter or reference semantics for better performance")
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
                .message("Large value type '\(typeName)' (estimated \(size) bytes) returned by value; consider using inout parameter or reference semantics for better performance")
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
