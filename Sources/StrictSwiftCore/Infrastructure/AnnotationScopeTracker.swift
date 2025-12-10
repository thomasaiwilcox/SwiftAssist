import Foundation
import SwiftSyntax
import SwiftParser

/// Tracks custom annotations and their scopes throughout the codebase
public final class AnnotationScopeTracker: Sendable {
    /// Annotation types that can be tracked
    public enum AnnotationType: String, Sendable {
        case performanceCritical = "@PerformanceCritical"
        case testOnly = "@TestOnly"
        case hotPath = "@HotPath"
        case threadSafe = "@ThreadSafe"
        case mainActorIsolated = "@MainActor"
        case unsafeAllowed = "@UnsafeAllowed"
        
        var attributeName: String {
            String(rawValue.dropFirst()) // Remove @ prefix
        }
    }
    
    /// Represents a scope where an annotation applies
    public struct AnnotationScope: Sendable {
        public static let version = "1.0.0"
        public let annotation: AnnotationType
        public let file: URL
        public let startLine: Int
        public let endLine: Int
        public let scopeType: ScopeType
        public let targetName: String?
        
        public enum ScopeType: Sendable {
            case function
            case type
            case property
            case closure
        }
    }
    
    private let scopes: [AnnotationScope]
    
    public init(scopes: [AnnotationScope] = []) {
        self.scopes = scopes
    }
    
    /// Check if a location is within a specific annotation scope
    public func isInScope(
        annotation: AnnotationType,
        file: URL,
        line: Int
    ) -> Bool {
        return scopes.contains { scope in
            scope.annotation == annotation &&
            scope.file == file &&
            line >= scope.startLine &&
            line <= scope.endLine
        }
    }
    
    /// Get all annotations that apply to a specific location
    public func annotationsAt(file: URL, line: Int) -> [AnnotationType] {
        return scopes
            .filter { scope in
                scope.file == file &&
                line >= scope.startLine &&
                line <= scope.endLine
            }
            .map { $0.annotation }
    }
    
    /// Get all scopes for a specific annotation type
    public func scopes(for annotation: AnnotationType) -> [AnnotationScope] {
        return scopes.filter { $0.annotation == annotation }
    }
    
    /// Create a tracker by analyzing a source file
    public static func analyze(_ sourceFile: SourceFile) -> AnnotationScopeTracker {
        let source = sourceFile.source()
        let tree = Parser.parse(source: source)
        
        let analyzer = AnnotationAnalyzer(sourceFile: sourceFile)
        analyzer.walk(tree)
        
        return AnnotationScopeTracker(scopes: analyzer.scopes)
    }
    
    /// Create a tracker by analyzing multiple source files
    public static func analyze(_ sourceFiles: [SourceFile]) -> AnnotationScopeTracker {
        let allScopes = sourceFiles.flatMap { sourceFile -> [AnnotationScope] in
            let tracker = analyze(sourceFile)
            return tracker.scopes
        }
        
        return AnnotationScopeTracker(scopes: allScopes)
    }
}

/// Analyzes source files to extract annotation scopes
private class AnnotationAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    var scopes: [AnnotationScopeTracker.AnnotationScope] = []
    
    init(sourceFile: SourceFile) {
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        checkAnnotations(node.attributes, scope: .function, name: node.name.text, node: node)
        return .visitChildren
    }
    
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        checkAnnotations(node.attributes, scope: .type, name: node.name.text, node: node)
        return .visitChildren
    }
    
    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        checkAnnotations(node.attributes, scope: .type, name: node.name.text, node: node)
        return .visitChildren
    }
    
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        checkAnnotations(node.attributes, scope: .type, name: node.name.text, node: node)
        return .visitChildren
    }
    
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        if let binding = node.bindings.first,
           let identifier = binding.pattern.as(IdentifierPatternSyntax.self) {
            checkAnnotations(node.attributes, scope: .property, name: identifier.identifier.text, node: node)
        }
        return .visitChildren
    }
    
    private func checkAnnotations(
        _ attributes: AttributeListSyntax,
        scope: AnnotationScopeTracker.AnnotationScope.ScopeType,
        name: String,
        node: some SyntaxProtocol
    ) {
        // Pre-allocate annotation types array outside loop for performance
        let annotationTypes: [AnnotationScopeTracker.AnnotationType] = [
            .performanceCritical,
            .testOnly,
            .hotPath,
            .threadSafe,
            .mainActorIsolated,
            .unsafeAllowed
        ]
        
        for attribute in attributes {
            guard let attributeSyntax = attribute.as(AttributeSyntax.self),
                  let attributeName = attributeSyntax.attributeName.as(IdentifierTypeSyntax.self)?.name.text else {
                continue
            }
            
            // Check if this is one of our tracked annotations
            for annotationType in annotationTypes {
                if attributeName == annotationType.attributeName {
                    let location = sourceFile.location(of: node)
                    
                    // Calculate end line by counting newlines in the node
                    let nodeText = node.description
                    let newlineCount = nodeText.components(separatedBy: "\n").count - 1
                    let endLine = location.line + newlineCount
                    
                    let annotationScope = AnnotationScopeTracker.AnnotationScope(
                        annotation: annotationType,
                        file: sourceFile.url,
                        startLine: location.line,
                        endLine: endLine,
                        scopeType: scope,
                        targetName: name
                    )
                    
                    scopes.append(annotationScope)
                }
            }
        }
    }
}
