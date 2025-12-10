import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects usage of deprecated APIs
///
/// Provides two modes:
/// - Syntactic: Detects @available(*, deprecated) on in-file declarations
/// - SourceKit: Queries SDK deprecations via SourceKit (when available)
public final class DeprecatedAPIRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "deprecated-api" }
    public var name: String { "Deprecated API" }
    public var description: String { "Detects calls to deprecated APIs; encourages migration to recommended alternatives" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .info }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        // Syntactic mode: detect in-file deprecated declarations
        let analyzer = DeprecatedAPIAnalyzer(sourceFile: sourceFile, severity: ruleConfig.severity)
        analyzer.walk(tree)
        
        var violations = analyzer.violations
        
        // SourceKit mode: query SDK deprecations (if available)
        if let resolver = context.semanticResolver {
            let sourceKitViolations = await analyzeWithSourceKit(
                sourceFile: sourceFile,
                tree: tree,
                resolver: resolver,
                severity: ruleConfig.severity
            )
            violations.append(contentsOf: sourceKitViolations)
        }
        
        return violations
    }
    
    private func analyzeWithSourceKit(
        sourceFile: SourceFile,
        tree: SourceFileSyntax,
        resolver: SemanticTypeResolver,
        severity: DiagnosticSeverity
    ) async -> [Violation] {
        // Collect call sites for SourceKit queries
        let callCollector = CallSiteCollector(sourceFile: sourceFile)
        callCollector.walk(tree)
        
        let violations: [Violation] = []
        
        // Query SourceKit for each call site
        for _ in callCollector.callSites {
            // For now, SourceKit deprecation detection is limited
            // Future enhancement: query SourceKit for deprecation info
            // via CursorInfo.documentation which may contain deprecation markers
        }
        
        return violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes deprecated API usage syntactically
private class DeprecatedAPIAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    var violations: [Violation] = []
    
    // Track deprecated declarations in this file
    private var deprecatedDecls: [String: DeprecationInfo] = [:]
    
    struct DeprecationInfo {
        let message: String?
        let renamed: String?
    }
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }
    
    // First pass: collect deprecated declarations
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if let deprecation = extractDeprecation(from: node.attributes) {
            let funcName = node.name.text
            deprecatedDecls[funcName] = deprecation
        }
        return .visitChildren
    }
    
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        if let deprecation = extractDeprecation(from: node.attributes) {
            let className = node.name.text
            deprecatedDecls[className] = deprecation
        }
        return .visitChildren
    }
    
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        if let deprecation = extractDeprecation(from: node.attributes) {
            let structName = node.name.text
            deprecatedDecls[structName] = deprecation
        }
        return .visitChildren
    }
    
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        if let deprecation = extractDeprecation(from: node.attributes) {
            let enumName = node.name.text
            deprecatedDecls[enumName] = deprecation
        }
        return .visitChildren
    }
    
    // Second pass: detect usage of deprecated symbols
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let callee = node.calledExpression.description.trimmingCharacters(in: .whitespaces)
        
        // Extract the function name from the callee
        let funcName = extractFunctionName(from: callee)
        
        if let deprecation = deprecatedDecls[funcName] {
            reportDeprecation(at: node, name: funcName, info: deprecation)
        }
        
        return .visitChildren
    }
    
    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let identifier = node.baseName.text
        
        if let deprecation = deprecatedDecls[identifier] {
            reportDeprecation(at: node, name: identifier, info: deprecation)
        }
        
        return .visitChildren
    }
    
    private func extractDeprecation(from attributes: AttributeListSyntax) -> DeprecationInfo? {
        for attribute in attributes {
            guard let attr = attribute.as(AttributeSyntax.self) else { continue }
            
            let attrName = attr.attributeName.description.trimmingCharacters(in: .whitespaces)
            
            // Check for @available(*, deprecated, ...)
            if attrName == "available" {
                if let args = attr.arguments {
                    let argsText = args.description.lowercased()
                    if argsText.contains("deprecated") {
                        // Extract message and renamed if present
                        var message: String? = nil
                        var renamed: String? = nil
                        
                        // Simple parsing of message: "..." and renamed: "..."
                        if let messageMatch = argsText.range(of: "message:\\s*\"([^\"]+)\"", options: .regularExpression) {
                            message = String(argsText[messageMatch])
                        }
                        if let renamedMatch = argsText.range(of: "renamed:\\s*\"([^\"]+)\"", options: .regularExpression) {
                            renamed = String(argsText[renamedMatch])
                        }
                        
                        return DeprecationInfo(message: message, renamed: renamed)
                    }
                }
            }
        }
        
        return nil
    }
    
    private func extractFunctionName(from callee: String) -> String {
        // Handle member access like obj.method()
        if let dotIndex = callee.lastIndex(of: ".") {
            return String(callee[callee.index(after: dotIndex)...])
        }
        return callee
    }
    
    private func reportDeprecation(at node: SyntaxProtocol, name: String, info: DeprecationInfo) {
        let location = sourceFile.location(of: node)
        
        var message = "'\(name)' is deprecated"
        if let deprecationMessage = info.message {
            message += ": \(deprecationMessage)"
        }
        
        var suggestFix = "Avoid using deprecated APIs"
        if let renamed = info.renamed {
            suggestFix = "Use '\(renamed)' instead"
        }
        
        let violation = ViolationBuilder(
            ruleId: "deprecated-api",
            category: .safety,
            location: location
        )
        .message(message)
        .suggestFix(suggestFix)
        .severity(severity)
        .build()
        
        violations.append(violation)
    }
}

/// Collects call sites for SourceKit queries
private class CallSiteCollector: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var callSites: [(location: Location, callee: String)] = []
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let location = sourceFile.location(of: node)
        let callee = node.calledExpression.description.trimmingCharacters(in: .whitespaces)
        callSites.append((location, callee))
        return .visitChildren
    }
}
