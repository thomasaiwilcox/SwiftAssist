import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects dynamic type casts that can fail at runtime
public final class DynamicCastRule: Rule, @unchecked Sendable {
    public var id: String { "dynamic-cast" }
    public var name: String { "Dynamic Cast" }
    public var description: String { "Detects dynamic type casts (as?, as!) that may indicate design issues; suggests using generics or protocols instead" }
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
        
        let analyzer = DynamicCastAnalyzer(sourceFile: sourceFile)
        analyzer.walk(tree)
        
        // Check if there's a pattern and generate violations
        let totalCasts = analyzer.casts.count + analyzer.typeChecks.count
        if totalCasts >= 3 {
            var violations: [Violation] = []
            for cast in analyzer.casts {
                // Determine cast type from the text
                let castText = cast.description
                let castType = castText.contains("as!") ? "as!" : "as?"
                let location = sourceFile.location(of: cast)
                
                let violation = ViolationBuilder(
                    ruleId: id,
                    category: category,
                    location: location
                )
                .message("Frequent dynamic casts (\(castType)) may indicate design issues; consider using generics, protocols, or enums with associated values for type-safe alternatives")
                .severity(ruleConfig.severity)
                .addContext(key: "cast_type", value: castType)
                .addContext(key: "total_casts", value: String(totalCasts))
                .build()
                
                violations.append(violation)
            }
            return violations
        }
        
        return []
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes dynamic cast usage
private class DynamicCastAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var casts: [SyntaxProtocol] = []  // Store any syntax node for location tracking
    var typeChecks: [IsExprSyntax] = []
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for as? or as! in sequence expressions
        let exprText = node.description
        if exprText.contains("as?") || exprText.contains("as!") {
            // Found a cast - add it to our list
            casts.append(node)
        }
        return .visitChildren
    }
    
    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        // Check if this is a runtime cast (as? or as!)
        guard node.asKeyword.tokenKind == .keyword(.as),
              let mark = node.questionOrExclamationMark else {
            return .visitChildren
        }
        
        // Track both as? and as!
        let isForceCast = mark.tokenKind == .exclamationMark
        let isOptionalCast = mark.tokenKind == .postfixQuestionMark
        
        if isForceCast || isOptionalCast {
            casts.append(node)
        }
        
        return .visitChildren
    }
    
    // Also check for 'is' type checks which often accompany casts
    override func visit(_ node: IsExprSyntax) -> SyntaxVisitorContinueKind {
        typeChecks.append(node)
        return .visitChildren
    }
}
