import Foundation
import SwiftSyntax
import SwiftParser

/// Rule that detects unimplemented code markers (fatalError, TODO, FIXME)
///
/// These markers should not exist in production code. Use them during
/// development but remove before shipping, or annotate with @TestOnly.
public final class UnimplementedCodeRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "unimplemented-code" }
    public var name: String { "Unimplemented Code" }
    public var description: String { "Detects unimplemented code markers (fatalError, TODO, FIXME) that should not exist in production" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, file: sourceFile.url.path)
        guard context.configuration.shouldAnalyze(ruleId: id, file: sourceFile.url.path) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        // Skip test files
        let path = sourceFile.url.path
        if path.contains("/Tests/") || path.contains("/Test/") {
            return []
        }
        
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let annotationTracker = context.annotationTracker()
        let analyzer = UnimplementedCodeAnalyzer(sourceFile: sourceFile, annotationTracker: annotationTracker)
        analyzer.walk(tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes unimplemented code markers
private class UnimplementedCodeAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let annotationTracker: AnnotationScopeTracker
    var violations: [Violation] = []
    
    init(sourceFile: SourceFile, annotationTracker: AnnotationScopeTracker) {
        self.sourceFile = sourceFile
        self.annotationTracker = annotationTracker
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for fatalError calls
        let calleeText = node.calledExpression.description.trimmingCharacters(in: .whitespaces)
        
        if calleeText == "fatalError" {
            // Check the full call description for unimplemented markers
            let fullCall = node.description.lowercased().replacingOccurrences(of: " ", with: "")
            if fullCall.contains("notimplemented") || fullCall.contains("todo") || fullCall.contains("fixme") {
                reportViolation(at: node, message: "fatalError with unimplemented marker should be removed or implemented")
            }
        }
        
        return .visitChildren
    }
    
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTriviaForMarkers(node)
        return .visitChildren
    }
    
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTriviaForMarkers(node)
        return .visitChildren
    }
    
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTriviaForMarkers(node)
        return .visitChildren
    }
    
    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTriviaForMarkers(node)
        return .visitChildren
    }
    
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        checkTriviaForMarkers(node)
        return .visitChildren
    }
    
    private func checkTriviaForMarkers(_ node: SyntaxProtocol) {
        // Skip if in @TestOnly scope
        let location = sourceFile.location(of: node)
        if annotationTracker.isInScope(
            annotation: .testOnly,
            file: sourceFile.url,
            line: location.line
        ) {
            return
        }
        
        let triviaText = node.leadingTrivia.description
        let lines = triviaText.components(separatedBy: .newlines)
        
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            
            // Check for TODO: or FIXME: markers
            if trimmed.hasPrefix("// TODO:") || trimmed.hasPrefix("// FIXME:") ||
               trimmed.hasPrefix("//TODO:") || trimmed.hasPrefix("//FIXME:") {
                // Calculate the line number for this comment
                let commentLine = location.line - (lines.count - index - 1)
                let commentLocation = Location(
                    file: sourceFile.url,
                    line: commentLine,
                    column: 1
                )
                
                let markerType = trimmed.contains("TODO") ? "TODO" : "FIXME"
                let violation = ViolationBuilder(
                    ruleId: "unimplemented-code",
                    category: .safety,
                    location: commentLocation
                )
                .message("\(markerType) marker should be resolved before production")
                .suggestFix("Implement the required functionality or remove the marker")
                .severity(.warning)
                .build()
                
                violations.append(violation)
            }
        }
    }
    
    private func reportViolation(at node: SyntaxProtocol, message: String) {
        // Skip if in @TestOnly scope
        let location = sourceFile.location(of: node)
        if annotationTracker.isInScope(
            annotation: .testOnly,
            file: sourceFile.url,
            line: location.line
        ) {
            return
        }
        
        let violation = ViolationBuilder(
            ruleId: "unimplemented-code",
            category: .safety,
            location: location
        )
        .message(message)
        .suggestFix("Implement the functionality or remove the placeholder")
        .severity(.warning)
        .build()
        
        violations.append(violation)
    }
}
