import Foundation
import SwiftSyntax

/// Reports an exact lexical owner -> stored cancellable -> sink closure ->
/// owner chain. Runtime roots and cancellation behaviour remain unknown, so
/// the finding is advisory and deliberately supplies no blanket weak-self fix.
public final class CombineRetainCycleRule: Rule, @unchecked Sendable {
    public var id: String { "combine-retain-cycle" }
    public var name: String { "Combine Retain Cycle" }
    public var description: String { "Reports owner-stored Combine subscription chains whose sink closure strongly captures that owner" }
    public var category: RuleCategory { .memory }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }
    
    public init() {}
    
    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfig = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile) else { return [] }
        guard ruleConfig.enabled else { return [] }
        
        // Check if file uses Combine (via import or AnyCancellable usage)
        let combineDetector = CombineUsageDetector()
        combineDetector.walk(sourceFile.tree)
        
        // If no Combine usage detected, skip this file
        guard combineDetector.usesCombine else { return [] }
        
        // Analyze for retain cycles
        let analyzer = CombineRetainCycleAnalyzer(
            sourceFile: sourceFile,
            severity: ruleConfig.severity
        )
        analyzer.walk(sourceFile.tree)
        
        return analyzer.violations
    }
    
    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        return sourceFile.url.pathExtension == "swift"
    }
}

/// Detects if a file uses Combine framework
private class CombineUsageDetector: SyntaxAnyVisitor {
    var usesCombine = false
    
    init() {
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        let moduleName = node.path.first?.name.text ?? ""
        if moduleName == "Combine" || moduleName == "SwiftUI" {
            usesCombine = true
        }
        return .skipChildren
    }
    
    // Also detect AnyCancellable usage (covers transitive imports)
    override func visit(_ node: TypeAnnotationSyntax) -> SyntaxVisitorContinueKind {
        let typeText = node.type.trimmedDescription
        if typeText.contains("AnyCancellable") || typeText.contains("Cancellable") ||
           typeText.contains("AnyPublisher") || typeText.contains("Published") {
            usesCombine = true
        }
        return .skipChildren
    }
    
    // Detect Set<AnyCancellable> or [AnyCancellable] patterns
    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        let declText = node.trimmedDescription
        if declText.contains("AnyCancellable") || declText.contains("cancellables") {
            usesCombine = true
        }
        return .visitChildren
    }
}

/// Analyzes Combine chains for retain cycle patterns
private class CombineRetainCycleAnalyzer: SyntaxAnyVisitor {
    private struct ReferenceTypeContext {
        let name: String
        let storedProperties: Set<String>
    }

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    var violations: [Violation] = []

    private var referenceTypes: [ReferenceTypeContext] = []

    init(sourceFile: SourceFile, severity: DiagnosticSeverity) {
        self.sourceFile = sourceFile
        self.severity = severity
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        referenceTypes.append(ReferenceTypeContext(
            name: node.name.text,
            storedProperties: ClosureStorageInspector.instanceStoredPropertyNames(
                in: node.memberBlock.members
            )
        ))
        return .visitChildren
    }

    override func visitPost(_ node: ClassDeclSyntax) {
        _ = referenceTypes.popLast()
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        referenceTypes.append(ReferenceTypeContext(
            name: node.name.text,
            storedProperties: ClosureStorageInspector.instanceStoredPropertyNames(
                in: node.memberBlock.members
            )
        ))
        return .visitChildren
    }

    override func visitPost(_ node: ActorDeclSyntax) {
        _ = referenceTypes.popLast()
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let owner = referenceTypes.last,
              extractMethodName(from: node) == "sink",
              let storage = enclosingStoredCancellable(
                  for: node,
                  storedProperties: owner.storedProperties
              ) else {
            return .visitChildren
        }

        for argument in node.arguments {
            if let closure = argument.expression.as(ClosureExprSyntax.self) {
                checkClosureForRetainCycle(
                    closure,
                    owner: owner.name,
                    storage: storage
                )
            }
        }
        if let trailingClosure = node.trailingClosure {
            checkClosureForRetainCycle(
                trailingClosure,
                owner: owner.name,
                storage: storage
            )
        }
        return .visitChildren
    }

    private func extractMethodName(from node: FunctionCallExprSyntax) -> String {
        // Handle chained method calls like publisher.sink { }
        if let memberAccess = node.calledExpression.as(MemberAccessExprSyntax.self) {
            return memberAccess.declName.baseName.text
        }
        return ""
    }
    
    private func enclosingStoredCancellable(
        for sink: FunctionCallExprSyntax,
        storedProperties: Set<String>
    ) -> String? {
        var current: Syntax? = Syntax(sink)
        while let parent = current?.parent {
            if let call = parent.as(FunctionCallExprSyntax.self),
               extractMethodName(from: call) == "store",
               let expression = call.arguments.first(where: {
                   $0.label?.text == "in"
               })?.expression.trimmedDescription {
                let normalized = expression
                    .replacingOccurrences(of: "&", with: "")
                    .replacingOccurrences(of: "self.", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return storedProperties.contains(normalized) ? normalized : nil
            }
            if parent.is(CodeBlockItemSyntax.self) { return nil }
            current = parent
        }
        return nil
    }

    private func checkClosureForRetainCycle(
        _ closure: ClosureExprSyntax,
        owner: String,
        storage: String
    ) {
        // Check if closure has capture list with weak/unowned self
        var hasWeakSelf = false
        var hasUnownedSelf = false
        
        if let captureClause = closure.signature?.capture {
            for item in captureClause.items {
                let specifier = item.specifier?.specifier.text.lowercased() ?? ""
                let capturedName = item.expression.trimmedDescription
                
                if capturedName == "self" || capturedName.hasPrefix("self.") {
                    if specifier == "weak" {
                        hasWeakSelf = true
                    } else if specifier == "unowned" {
                        hasUnownedSelf = true
                    }
                }
            }
        }
        
        // If already has weak/unowned self, no issue
        if hasWeakSelf || hasUnownedSelf {
            return
        }
        
        // Check if closure body references self
        let selfChecker = SelfReferenceChecker()
        selfChecker.walk(closure)
        
        if selfChecker.referencesSelf {
            let location = sourceFile.location(for: closure.position)
            let violation = ViolationBuilder(
                ruleId: "combine-retain-cycle",
                category: .memory,
                location: location
            )
            .message("Static retention chain '\(owner) -> \(storage) -> sink closure -> \(owner)' strongly captures self; runtime roots and cancellation coverage are unknown")
            .suggestFix("Declare the subscription lifecycle, then choose weak capture, cancellation/clearing, or intentional strong ownership from that contract")
            .severity(severity)
            .addContext(key: "owner", value: owner)
            .addContext(key: "subscription_storage", value: storage)
            .addContext(key: "runtime_root", value: "unknown")
            .build()
            
            violations.append(violation)
        }
    }
}

/// Checks if a closure body references self
private class SelfReferenceChecker: SyntaxAnyVisitor {
    var referencesSelf = false
    
    init() {
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        if node.baseName.text == "self" {
            referencesSelf = true
        }
        return .visitChildren
    }
    
    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for implicit self (e.g., `property` instead of `self.property`)
        // This is harder to detect without semantic analysis, so we focus on explicit self
        if let base = node.base?.as(DeclReferenceExprSyntax.self) {
            if base.baseName.text == "self" {
                referencesSelf = true
            }
        }
        return .visitChildren
    }
}
