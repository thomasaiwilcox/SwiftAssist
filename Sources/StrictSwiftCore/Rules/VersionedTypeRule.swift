import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects unversioned types that should implement versioning for API evolution
public final class VersionedTypeRule: Rule, @unchecked Sendable {
    public var id: String { "versioned-type" }
    public var name: String { "Versioned Type" }
    public var description: String { "Detects public types that should implement versioning for API evolution and backward compatibility" }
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
        
        let analyzer = VersionedTypeAnalyzer(sourceFile: sourceFile)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes types for versioning requirements
private class VersionedTypeAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTypeForVersioning(
            name: node.name.text,
            modifiers: node.modifiers,
            members: node.memberBlock.members,
            kind: "struct",
            location: node
        )
        return .visitChildren
    }
    
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTypeForVersioning(
            name: node.name.text,
            modifiers: node.modifiers,
            members: node.memberBlock.members,
            kind: "class",
            location: node
        )
        return .visitChildren
    }
    
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTypeForVersioning(
            name: node.name.text,
            modifiers: node.modifiers,
            members: node.memberBlock.members,
            kind: "enum",
            location: node
        )
        return .visitChildren
    }
    
    private func checkTypeForVersioning<T: SyntaxProtocol>(
        name: String,
        modifiers: DeclModifierListSyntax,
        members: MemberBlockItemListSyntax,
        kind: String,
        location: T
    ) {
        // Only check public types
        guard isPublic(modifiers) else { return }
        
        // Check if it's a data/model type that should be versioned
        guard shouldBeVersioned(name: name, members: members) else { return }
        
        // Check if already has versioning
        guard !hasVersioning(members: members) else { return }
        
        let loc = sourceFile.location(of: location)
        
        let violation = ViolationBuilder(
            ruleId: "versioned-type",
            category: .architecture,
            location: loc
        )
        .message("Public \(kind) '\(name)' should implement versioning for API evolution; consider adding version property or Codable keys")
        .severity(.info)
        .addContext(key: "type_name", value: name)
        .addContext(key: "type_kind", value: kind)
        .build()
        
        violations.append(violation)
    }
    
    private func isPublic(_ modifiers: DeclModifierListSyntax) -> Bool {
        return modifiers.contains { modifier in
            modifier.name.tokenKind == .keyword(.public) ||
            modifier.name.tokenKind == .keyword(.open)
        }
    }
    
    private func shouldBeVersioned(name: String, members: MemberBlockItemListSyntax) -> Bool {
        // Check for common data/model type patterns
        let dataTypePatterns = ["Model", "Data", "Request", "Response", "Config", "Settings", "DTO"]
        for pattern in dataTypePatterns {
            if name.contains(pattern) {
                return true
            }
        }
        
        // Check if it has multiple stored properties (likely a data type)
        var propertyCount = 0
        for member in members {
            if let _ = member.decl.as(VariableDeclSyntax.self) {
                propertyCount += 1
                if propertyCount >= 3 {
                    return true
                }
            }
        }
        
        return false
    }
    
    private func hasVersioning(members: MemberBlockItemListSyntax) -> Bool {
        // Check for version property
        for member in members {
            if let varDecl = member.decl.as(VariableDeclSyntax.self) {
                for binding in varDecl.bindings {
                    if let identifier = binding.pattern.as(IdentifierPatternSyntax.self) {
                        let name = identifier.identifier.text.lowercased()
                        if name.contains("version") || name == "v" {
                            return true
                        }
                    }
                }
            }
            
            // Check for CodingKeys enum (indicates versioned Codable)
            if let enumDecl = member.decl.as(EnumDeclSyntax.self) {
                if enumDecl.name.text == "CodingKeys" {
                    return true
                }
            }
        }
        
        return false
    }
}
