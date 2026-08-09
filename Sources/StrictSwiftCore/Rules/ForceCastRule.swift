import Foundation
import SwiftSyntax

/// Rule that detects force casts (as!) which can crash at runtime
///
/// Force casts should be avoided except in tests or when justified with comments.
/// Use conditional casting (as?) with proper error handling instead.
public final class ForceCastRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "force-cast" }
    public var name: String { "Force Cast" }
    public var description: String { "Detects force casts (as!) that can crash at runtime; use conditional casting (as?) or guard let instead" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let analyzer = ForceCastAnalyzer(sourceFile: sourceFile, confidence: .reviewRequired)
        analyzer.walk(sourceFile.tree)
        
        var violations: [Violation] = []
        for (cast, fix) in analyzer.forceCasts {
            let location = sourceFile.location(of: cast)
            
            var builder = ViolationBuilder(
                ruleId: id,
                category: category,
                location: location
            )
            .message("Force cast (as!) can crash at runtime")
            .suggestFix("Use conditional cast with `if let result = value as? Type` or `guard let result = value as? Type else { return }`")
            .severity(ruleConfig.severity)
            .matchedConstruct(Syntax(cast).trimmedDescription)
            
            if let structuredFix = fix {
                builder = builder.addStructuredFix(structuredFix)
            }
            builder = documentedDisposition(
                for: Syntax(cast),
                sourceFile: sourceFile,
                builder: builder
            )
            
            violations.append(builder.build())
        }
        
        return violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }

    private func documentedDisposition(
        for node: Syntax,
        sourceFile: SourceFile,
        builder: ViolationBuilder
    ) -> ViolationBuilder {
        guard let rationale = SafetyRationaleDetector.rationale(before: node, in: sourceFile) else {
            return builder
        }
        return builder
            .addContext(key: "documentationStatus", value: "documented")
            .addSupportingContext(key: "safetyRationale", value: rationale.text)
            .addSupportingContext(key: "safetyRationaleKind", value: rationale.kind)
            .advisory(reason: "An adjacent rationale documents the invariant behind this force cast.")
    }
}

/// Analyzes force cast usage
private class ForceCastAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let confidence: FixSafety
    var forceCasts: [(SyntaxProtocol, StructuredFix?)] = []
    
    init(sourceFile: SourceFile, confidence: FixSafety) {
        self.sourceFile = sourceFile
        self.confidence = confidence
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        // Check AsExprSyntax nodes for as! operator
        if let mark = node.questionOrExclamationMark,
           mark.tokenKind == .exclamationMark {
            
            // Extract expression and type for autofix
            let expression = node.expression.trimmedDescription
            let type = node.type.trimmedDescription
            
            // Calculate source range
            let startLocation = sourceFile.location(for: node.position)
            let endLocation = sourceFile.location(for: node.endPosition)
            let range = SourceRange(start: startLocation, end: endLocation)
            
            // Create structured fix: as! → as? ?? <#default#>
            let fix = StructuredFix(
                title: "Replace with conditional cast and nil-coalescing",
                kind: .replace,
                edits: [TextEdit(range: range, newText: "\(expression) as? \(type) ?? <#default#>")],
                isPreferred: true,
                safety: confidence,
                description: "Replace force cast with conditional cast using nil-coalescing operator",
                ruleId: "force-cast"
            )
            
            forceCasts.append((node, fix))
        }
        return .visitChildren
    }
    
    override func visit(_ node: UnresolvedAsExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.questionOrExclamationMark?.tokenKind == .exclamationMark else {
            return .visitChildren
        }
        // The parser represents `as!` as this operator node before operator
        // folding. Record the exact operator and do not fall back to text search.
        forceCasts.append((node, nil))
        return .visitChildren
    }
}
