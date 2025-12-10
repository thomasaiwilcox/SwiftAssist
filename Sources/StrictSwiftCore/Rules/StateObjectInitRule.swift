import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects @StateObject properties initialized inline in View structs
///
/// In SwiftUI, `@StateObject` should be initialized properly to avoid recreation on each render.
/// Inline initialization like `@StateObject var vm = ViewModel()` can cause the object to be
/// recreated on every view update, leading to state loss and performance issues.
///
/// Valid patterns:
/// - Use `@StateObject private var vm = ViewModel()` (with explicit `private`)
/// - Initialize in an `init()` method
/// - Use `@ObservedObject` for objects owned externally
public final class StateObjectInitRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "swiftui-stateobject-init" }
    public var name: String { "SwiftUI StateObject Initialization" }
    public var description: String { "Detects @StateObject properties that may be recreated on view updates; requires explicit private or init-based initialization" }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = StateObjectInitAnalyzer(sourceFile: sourceFile, severity: ruleConfig.severity)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes @StateObject usage in SwiftUI Views
private class StateObjectInitAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    var violations: [Violation] = []
    
    private var isInViewStruct = false
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check if this struct conforms to View protocol
        isInViewStruct = conformsToView(node)
        return .visitChildren
    }
    
    override func visitPost(_ node: StructDeclSyntax) {
        isInViewStruct = false
    }
    
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard isInViewStruct else { return .skipChildren }
        
        // Check if this variable has @StateObject attribute
        guard hasStateObjectAttribute(node) else { return .skipChildren }
        
        // Check if it has inline initialization
        for binding in node.bindings {
            if binding.initializer != nil {
                // Check if it's marked as private (safe pattern)
                let isPrivate = node.modifiers.contains { modifier in
                    modifier.name.text == "private"
                }
                
                if !isPrivate {
                    let location = sourceFile.location(of: node)
                    
                    let violation = ViolationBuilder(
                        ruleId: "swiftui-stateobject-init",
                        category: .architecture,
                        location: location
                    )
                    .message("@StateObject with inline initialization should be marked private to prevent recreation on view updates")
                    .suggestFix("Add 'private' modifier: '@StateObject private var \(binding.pattern.trimmedDescription) = ...'")
                    .severity(severity)
                    .build()
                    
                    violations.append(violation)
                }
            }
        }
        
        return .skipChildren
    }
    
    private func conformsToView(_ structDecl: StructDeclSyntax) -> Bool {
        guard let inheritanceClause = structDecl.inheritanceClause else {
            return false
        }
        
        for inheritance in inheritanceClause.inheritedTypes {
            let typeName = inheritance.type.trimmedDescription
            if typeName == "View" || typeName.hasSuffix(".View") {
                return true
            }
        }
        
        return false
    }
    
    private func hasStateObjectAttribute(_ varDecl: VariableDeclSyntax) -> Bool {
        for attribute in varDecl.attributes {
            if let attr = attribute.as(AttributeSyntax.self) {
                let attrName = attr.attributeName.trimmedDescription
                if attrName == "StateObject" {
                    return true
                }
            }
        }
        return false
    }
}
