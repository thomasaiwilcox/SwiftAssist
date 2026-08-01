import Foundation
import SwiftSyntax

/// Rule that detects potential reentrancy issues in actor-isolated code
///
/// Flags patterns where mutable state is modified around suspension points,
/// which can lead to unexpected behavior if the actor is reentered.
public final class ActorReentrancyIssueRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state
    
    public static let version = "1.0.0"
    
    public var id: String { "actor-reentrancy-issue" }
    public var name: String { "Actor Reentrancy Issue" }
    public var description: String { "Detects reentrancy issues in actor-isolated code where mutable state is modified around suspension points" }
    public var category: RuleCategory { .concurrency }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        let analyzer = ActorReentrancyAnalyzer(sourceFile: sourceFile, severity: ruleConfig.severity, confidence: .reviewRequired)
        analyzer.walk(sourceFile.tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Analyzes actor reentrancy patterns
private class ActorReentrancyAnalyzer: SyntaxAnyVisitor {
    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let confidence: FixSafety
    var violations: [Violation] = []
    
    private var isInActor = false
    private var currentActorProperties: Set<String> = []
    
    init(sourceFile: SourceFile, severity: DiagnosticSeverity, confidence: FixSafety) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.confidence = confidence
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        isInActor = true
        // Collect actor properties
        currentActorProperties = collectActorProperties(node)
        return .visitChildren
    }
    
    override func visitPost(_ node: ActorDeclSyntax) {
        isInActor = false
        currentActorProperties.removeAll()
    }
    
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard isInActor else { return .visitChildren }
        
        // Check for reentrancy issues in async functions
        if node.signature.effectSpecifiers?.asyncSpecifier != nil {
            checkForReentrancyIssues(in: node)
        }
        
        return .visitChildren
    }
    
    private func collectActorProperties(_ actor: ActorDeclSyntax) -> Set<String> {
        var properties = Set<String>()
        
        for member in actor.memberBlock.members {
            if let varDecl = member.decl.as(VariableDeclSyntax.self) {
                for binding in varDecl.bindings {
                    if let pattern = binding.pattern.as(IdentifierPatternSyntax.self) {
                        properties.insert(pattern.identifier.text)
                    }
                }
            }
        }
        
        return properties
    }
    
    private func checkForReentrancyIssues(in function: FunctionDeclSyntax) {
        guard let body = function.body else { return }
        
        let statements = Array(body.statements)
        
        for (index, statement) in statements.enumerated() {
            // Check if this statement modifies actor state
            let modifiedProperties = getModifiedProperties(in: statement)
            
            guard !modifiedProperties.isEmpty else { continue }
            
            // Look for await in subsequent statements
            let hasSubsequentAwait = statements[(index + 1)...].contains { stmt in
                containsAwait(stmt)
            }
            
            if hasSubsequentAwait {
                // Check if the modified property is used after the await
                let usedAfterAwait = statements[(index + 1)...].contains { stmt in
                    usesAnyProperty(stmt, from: modifiedProperties)
                }
                
                if usedAfterAwait {
                    let location = sourceFile.location(of: statement)
                    
                    let orderedProperties = modifiedProperties.sorted()
                    let propertyList = orderedProperties.joined(separator: ", ")
                    
                    var builder = ViolationBuilder(
                        ruleId: "actor-reentrancy-issue",
                        category: .concurrency,
                        location: location
                    )
                    .message("Property '\(propertyList)' modified before await; actor may be reentered causing stale value usage")
                    .suggestFix("Load property into local variable before await, or use actor-isolated computed property")
                    .severity(severity)
                    .matchedConstruct(statement.trimmedDescription)
                    
                    // Add structured fix to extract property to local variable
                    // Note: This is a suggested fix as it requires manual verification
                    if let property = orderedProperties.first,
                       let fix = createLocalVariableFix(for: property, in: statement) {
                        builder = builder.addStructuredFix(fix)
                    }
                    
                    violations.append(builder.build())
                }
            }
        }
    }
    
    private func getModifiedProperties(in statement: CodeBlockItemSyntax) -> Set<String> {
        // Swift requires a guard's else body to leave the enclosing scope.
        // Mutations in that branch therefore cannot reach a later await.
        if statement.item.is(GuardStmtSyntax.self) {
            return []
        }

        var modified = Set<String>()
        let text = statement.description
        
        for property in currentActorProperties {
            // Look for assignment patterns: self.property = or property =
            // More robust patterns - need to check the actual operation
            let patterns = [
                "self.\(property) =",
                "self.\(property)=",
                "\(property) =",
                "\(property)=",
                " \(property) +=",
                " \(property) -=",
                " \(property) *=",
                " \(property) /=",
            ]
            
            for pattern in patterns {
                if text.contains(pattern) {
                    modified.insert(property)
                    break
                }
            }
        }
        
        return modified
    }
    
    private func containsAwait(_ statement: CodeBlockItemSyntax) -> Bool {
        // Check for await keyword more carefully
        let text = statement.description
        // Need to match "await " with space to avoid false positives like "awaiting"
        return text.contains("await ") || text.contains("await\n") || text.contains("await(")
    }
    
    private func usesAnyProperty(_ statement: CodeBlockItemSyntax, from properties: Set<String>) -> Bool {
        let text = statement.description
        
        for property in properties {
            // Check various usage patterns
            if text.contains("self.\(property)") ||      // self.property
               text.contains(" \(property).") ||          // property.method()
               text.contains(" \(property) ") ||          // property assignment or standalone
               text.contains("(\(property))") ||          // func(property)
               text.contains("(\(property),") ||          // func(property, ...)
               text.contains(", \(property))") ||         // func(..., property)
               text.contains(", \(property),") ||         // func(..., property, ...)
               text.contains("[\(property)]") ||          // array[property]
               text.contains("\n\(property).") ||         // property at line start
               text.contains("\n\(property) ") {          // property usage at line start
                return true
            }
        }
        
        return false
    }
    
    /// Create a structured fix to extract property to local variable
    private func createLocalVariableFix(for property: String, in statement: CodeBlockItemSyntax) -> StructuredFix? {
        // Insert "let local\(Property) = self.\(property)" before the statement
        let startLocation = sourceFile.location(for: statement.position)
        let endLocation = startLocation
        let range = SourceRange(start: startLocation, end: endLocation)
        
        let localVarName = "local" + property.prefix(1).uppercased() + property.dropFirst()
        let insertion = "let \(localVarName) = self.\(property)\n        "
        
        return StructuredFix(
            title: "Extract property to local variable",
            kind: .replace,  // Use replace with empty range for insertion
            edits: [TextEdit(range: range, newText: insertion)],
            isPreferred: false,
            safety: .reviewRequired,  // Always suggested since it requires manual verification
            description: "Extract property to local variable before await to prevent reentrancy issues",
            ruleId: "actor-reentrancy-issue"
        )
    }
}
