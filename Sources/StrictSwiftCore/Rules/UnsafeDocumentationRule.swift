import Foundation
import SwiftSyntax

/// Requires documentation for unsafe operations explaining why they are safe
/// 
/// This rule detects various unsafe Swift operations and requires a `// SAFETY:` comment
/// immediately before the operation explaining why it is safe. Covered operations include:
/// - Force unwrap (!)  on Optional types
/// - Force try (try!) on throwing operations
/// - Force cast (as!) operations
/// - unsafelyUnwrapped property access
/// - Unsafe pointer operations (UnsafePointer, UnsafeMutablePointer, etc.)
/// - unsafeBitCast() function calls
///
public final class UnsafeDocumentationRule: Rule {
    public var id: String { "unsafe-documentation" }
    public var name: String { "Unsafe Documentation" }
    public var description: String { "Requires documentation for unsafe operations explaining why they are safe" }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let operations = Set(
            configuration.parameter(
                "operations",
                defaultValue: UnsafeDocumentationVisitor.supportedOperations.sorted()
            )
        )

        let visitor = UnsafeDocumentationVisitor(sourceFile: sourceFile, operations: operations)
        visitor.walk(sourceFile.tree)

        return visitor.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Syntax visitor that finds unsafe operations without SAFETY comments
private final class UnsafeDocumentationVisitor: SyntaxVisitor {
    static let supportedOperations: Set<String> = [
        "force-unwrap", "force-try", "force-cast", "unsafely-unwrapped",
        "unsafe-bit-cast", "unsafe-pointer"
    ]

    let sourceFile: SourceFile
    let operations: Set<String>
    let sourceLines: [Substring]
    var violations: [Violation] = []

    init(sourceFile: SourceFile, operations: Set<String>) {
        self.sourceFile = sourceFile
        self.operations = operations
        self.sourceLines = sourceFile.source().split(separator: "\n", omittingEmptySubsequences: false)
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: ForceUnwrapExprSyntax) -> SyntaxVisitorContinueKind {
        guard operations.contains("force-unwrap") else { return .visitChildren }
        // Check for force unwrap (!)
        if !hasSafetyComment(node) {
            let location = sourceFile.location(of: node)
            let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
            
            let violation = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
            .severity(.warning)
            .matchedConstruct(operation)
            .addContext(key: "operation", value: "force-unwrap")
            .addContext(key: "expression", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        guard operations.contains("force-try") else { return .visitChildren }
        // Check if this is a force try (try!)
        guard let mark = node.questionOrExclamationMark,
              mark.tokenKind == .exclamationMark else {
            return .visitChildren
        }
        
        if !hasSafetyComment(node) {
            let location = sourceFile.location(of: node)
            let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
            
            let violation = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
            .severity(.warning)
            .matchedConstruct(operation)
            .addContext(key: "operation", value: "force-try")
            .addContext(key: "expression", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    override func visit(_ node: UnresolvedAsExprSyntax) -> SyntaxVisitorContinueKind {
        guard operations.contains("force-cast") else { return .visitChildren }
        if node.questionOrExclamationMark?.tokenKind == .exclamationMark {
            if !hasSafetyComment(node) {
                let location = sourceFile.location(of: node)
                let operation = enclosingExpression(for: node)
                
                let violation = ViolationBuilder(
                    ruleId: "unsafe-documentation",
                    category: .safety,
                    location: location
                )
                .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
                .severity(.warning)
                .matchedConstruct(operation)
                .addContext(key: "operation", value: "force_cast")
                .addContext(key: "expression", value: operation)
                .build()
                
                violations.append(violation)
            }
        }
        
        return .visitChildren
    }

    private func enclosingExpression(for node: UnresolvedAsExprSyntax) -> String {
        var current = Syntax(node)
        while let parent = current.parent {
            if parent.is(SequenceExprSyntax.self) {
                return parent.description.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            current = parent
        }
        return node.description.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        guard operations.contains("force-cast") else { return .visitChildren }
        // Check if this is a force cast (as!)
        guard node.asKeyword.tokenKind == .keyword(.as),
              let mark = node.questionOrExclamationMark,
              mark.tokenKind == .exclamationMark else {
            return .visitChildren
        }
        
        if !hasSafetyComment(node) {
            let location = sourceFile.location(of: node)
            let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
            
            let violation = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
            .severity(.warning)
            .matchedConstruct(operation)
            .addContext(key: "operation", value: "force_cast")
            .addContext(key: "expression", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let callText = node.calledExpression.trimmedDescription
        let unsafePointerSpellings = [
            "UnsafePointer", "UnsafeMutablePointer", "UnsafeRawPointer",
            "UnsafeMutableRawPointer", "UnsafeBufferPointer", "UnsafeMutableBufferPointer"
        ]
        let isUnsafeBitCast = callText == "unsafeBitCast" || callText == "Swift.unsafeBitCast"
        let isUnsafePointerSpelling = unsafePointerSpellings.contains { spelling in
            callText == spelling || callText.hasPrefix("\(spelling)<") || callText.hasPrefix("\(spelling).")
        }
        let isUnsafeOperation = (operations.contains("unsafe-bit-cast") && isUnsafeBitCast) ||
            (operations.contains("unsafe-pointer") && isUnsafePointerSpelling)
        
        if isUnsafeOperation && !hasSafetyComment(node) {
            let location = sourceFile.location(of: node)
            let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
            
            let violation = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
            .severity(.warning)
            .matchedConstruct(operation)
            .addContext(key: "operation", value: "unsafe_pointer_or_function")
            .addContext(key: "expression", value: operation)
            .build()
            
            violations.append(violation)
        }
        
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        guard operations.contains("unsafely-unwrapped") else { return .visitChildren }
        // Check for .unsafelyUnwrapped
        if node.declName.baseName.text == "unsafelyUnwrapped" {
            if !hasSafetyComment(node) {
                let location = sourceFile.location(of: node)
                let operation = node.description.trimmingCharacters(in: .whitespacesAndNewlines)
                
                let violation = ViolationBuilder(
                    ruleId: "unsafe-documentation",
                    category: .safety,
                    location: location
                )
                .message("Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe")
                .severity(.warning)
                .matchedConstruct(operation)
                .addContext(key: "operation", value: "unsafely_unwrapped")
                .addContext(key: "expression", value: operation)
                .build()
                
                violations.append(violation)
            }
        }
        
        return .visitChildren
    }

    /// Checks for an exact `// SAFETY: explanation` on the immediately
    /// preceding physical line. Blank lines and same-line comments do not count.
    private func hasSafetyComment<T: SyntaxProtocol>(_ node: T) -> Bool {
        let operationLine = sourceFile.location(of: node).line
        guard operationLine > 1, operationLine - 2 < sourceLines.count else { return false }
        var comment = sourceLines[operationLine - 2].trimmingCharacters(in: .whitespaces)
        guard comment.hasPrefix("//") else { return false }
        comment.removeFirst(2)
        comment = comment.trimmingCharacters(in: .whitespaces)
        guard comment.uppercased().hasPrefix("SAFETY:") else { return false }
        return !comment.dropFirst("SAFETY:".count)
            .trimmingCharacters(in: .whitespaces)
            .isEmpty
    }
}
