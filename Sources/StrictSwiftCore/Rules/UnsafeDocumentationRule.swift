import Foundation
import SwiftSyntax

enum UnsafeDocumentedOperation {
    static let uncheckedSendable = "unchecked-sendable"
    static let supported: Set<String> = [
        "force-unwrap", "force-try", "force-cast", "unsafely-unwrapped",
        "unsafe-bit-cast", "unsafe-pointer", uncheckedSendable
    ]
    static let defaults = supported.sorted()
}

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
/// - @unchecked Sendable conformances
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
                defaultValue: UnsafeDocumentedOperation.defaults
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
    let sourceFile: SourceFile
    let operations: Set<String>
    var violations: [Violation] = []

    init(sourceFile: SourceFile, operations: Set<String>) {
        self.sourceFile = sourceFile
        self.operations = operations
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

            var builder = ViolationBuilder(
                ruleId: "unsafe-documentation",
                category: .safety,
                location: location
            )
            .severity(.warning)
            .matchedConstruct(operation)
            .addContext(key: "operation", value: "unsafe_pointer_or_function")
            .addContext(key: "expression", value: operation)
            if isUnsafeBitCast {
                builder = builder.message(
                    "Unsafe operation '\(operation)' requires a preceding '// SAFETY:' comment explaining why it is safe"
                )
            } else {
                builder = builder
                    .message("Pointer API '\(operation)' has no adjacent lifetime or memory invariant rationale")
                    .suggestFix("Review ownership, bounds, binding, and deallocation; add an adjacent rationale when the invariant is not self-evident")
                    .advisory(reason: "A pointer constructor spelling does not prove that its use violates memory safety.")
            }

            violations.append(builder.build())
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

    override func visit(_ node: InheritedTypeSyntax) -> SyntaxVisitorContinueKind {
        guard operations.contains(UnsafeDocumentedOperation.uncheckedSendable),
              node.type.trimmedDescription.contains("@unchecked"),
              node.type.trimmedDescription.contains("Sendable"),
              let declaration = enclosingTypeDeclaration(for: node) else {
            return .visitChildren
        }

        let location = sourceFile.location(of: node)
        guard let explanation = safetyExplanation(for: node, declaration: declaration) else {
            violations.append(
                ViolationBuilder(
                    ruleId: "unsafe-documentation",
                    category: .safety,
                    location: location
                )
                .message("@unchecked Sendable conformance requires a visible 'SAFETY:' explanation of its synchronization or immutability invariant")
                .severity(.warning)
                .matchedConstruct(node.type.trimmedDescription)
                .addContext(key: "operation", value: UnsafeDocumentedOperation.uncheckedSendable)
                .build()
            )
            return .visitChildren
        }

        if hasDetachedSafetyDocumentation(in: declaration.leadingTrivia.description) {
            violations.append(
                ViolationBuilder(
                    ruleId: "unsafe-documentation",
                    category: .safety,
                    location: location
                )
                .message("@unchecked Sendable safety documentation is detached from the declaration by intervening trivia")
                .severity(.warning)
                .matchedConstruct(node.type.trimmedDescription)
                .addContext(key: "operation", value: UnsafeDocumentedOperation.uncheckedSendable)
                .addContext(key: "detached_safety_documentation", value: "true")
                .build()
            )
        }

        let staleIdentifiers = privateIdentifiers(in: explanation)
            .subtracting(memberNames(in: declaration))
            .sorted()
        if !staleIdentifiers.isEmpty {
            violations.append(
                ViolationBuilder(
                    ruleId: "unsafe-documentation",
                    category: .safety,
                    location: location
                )
                .message("@unchecked Sendable safety documentation references private state that is absent from the declaration: \(staleIdentifiers.joined(separator: ", "))")
                .severity(.warning)
                .matchedConstruct(node.type.trimmedDescription)
                .addContext(key: "operation", value: UnsafeDocumentedOperation.uncheckedSendable)
                .addContext(
                    key: "stale_private_identifiers",
                    value: staleIdentifiers.joined(separator: ",")
                )
                .build()
            )
        }

        return .visitChildren
    }

    private func enclosingTypeDeclaration(for node: InheritedTypeSyntax) -> Syntax? {
        var current = Syntax(node).parent
        while let candidate = current {
            if candidate.is(ClassDeclSyntax.self) ||
                candidate.is(StructDeclSyntax.self) ||
                candidate.is(EnumDeclSyntax.self) ||
                candidate.is(ActorDeclSyntax.self) ||
                candidate.is(ExtensionDeclSyntax.self) {
                return candidate
            }
            current = candidate.parent
        }
        return nil
    }

    private func safetyExplanation(
        for node: InheritedTypeSyntax,
        declaration: Syntax
    ) -> String? {
        let trivia = [
            node.leadingTrivia.description,
            declaration.leadingTrivia.description,
            firstMemberTrivia(in: declaration),
        ]
        for candidate in trivia {
            if let marker = candidate.uppercased().range(of: "SAFETY:") {
                let explanation = candidate[marker.upperBound...]
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(
                        CharacterSet(charactersIn: "/*!"))
                    )
                if !explanation.isEmpty {
                    return String(candidate[marker.upperBound...])
                }
            }
            if let explanation = naturalSafetyExplanation(in: candidate) {
                return explanation
            }
        }
        return nil
    }

    private func naturalSafetyExplanation(in trivia: String) -> String? {
        let signals = [
            "safe because", "safely sendable because", "guarded by",
            "protected by", "serialized by", "access is serialized",
            "immutable after", "no mutable stored state",
            "confined to copy-on-write", "may only be mutated in",
            "only ever mutated during initialization",
            "only contains other sendable types",
            "assumed that the subclass is sendable",
            "safe to use from multiple threads", "is thread safe",
            "is thread-safe", "only used on one thread",
            "safely sent across concurrency boundaries",
        ]
        for line in trivia.components(separatedBy: .newlines).reversed() {
            let explanation = line.trimmingCharacters(
                in: CharacterSet.whitespacesAndNewlines.union(
                    CharacterSet(charactersIn: "/*!"))
            )
            let normalized = explanation.lowercased()
            let negatesThreadSafety = normalized.contains("not thread safe") ||
                normalized.contains("not thread-safe") ||
                normalized.contains("isn't thread safe") ||
                normalized.contains("is not safe to use from multiple threads")
            if !explanation.isEmpty,
               !negatesThreadSafety,
               signals.contains(where: normalized.contains) {
                return explanation
            }
        }
        return nil
    }

    private func firstMemberTrivia(in declaration: Syntax) -> String {
        guard let memberBlock = memberBlock(in: declaration) else { return "" }
        return memberBlock.leftBrace.trailingTrivia.description +
            (memberBlock.members.first?.decl.leadingTrivia.description ?? "")
    }

    /// A documentation comment is attached only when the remaining trivia up
    /// to the declaration contains documentation-comment lines. An ordinary
    /// suppression comment or a blank line makes the SAFETY rationale invisible
    /// to generated API documentation even though it remains nearby in source.
    private func hasDetachedSafetyDocumentation(in trivia: String) -> Bool {
        let lines = trivia.components(separatedBy: .newlines)
        guard let safetyLine = lines.lastIndex(where: { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("///") && trimmed.uppercased().contains("SAFETY:")
        }) else {
            return false
        }

        let meaningfulEnd = lines.last?.isEmpty == true ? lines.index(before: lines.endIndex) : lines.endIndex
        guard safetyLine + 1 < meaningfulEnd else { return false }
        return lines[(safetyLine + 1)..<meaningfulEnd].contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || !trimmed.hasPrefix("///")
        }
    }

    private func memberNames(in declaration: Syntax) -> Set<String> {
        guard let memberBlock = memberBlock(in: declaration) else { return [] }
        return Set(memberBlock.members.flatMap { member in
            guard let variable = member.decl.as(VariableDeclSyntax.self) else { return [String]() }
            return variable.bindings.compactMap { binding in
                binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
            }
        })
    }

    private func memberBlock(in declaration: Syntax) -> MemberBlockSyntax? {
        if let value = declaration.as(ClassDeclSyntax.self) { return value.memberBlock }
        if let value = declaration.as(StructDeclSyntax.self) { return value.memberBlock }
        if let value = declaration.as(EnumDeclSyntax.self) { return value.memberBlock }
        if let value = declaration.as(ActorDeclSyntax.self) { return value.memberBlock }
        return declaration.as(ExtensionDeclSyntax.self)?.memberBlock
    }

    private func privateIdentifiers(in text: String) -> Set<String> {
        let characters = Array(text)
        var identifiers: Set<String> = []
        var index = 0
        while index < characters.count {
            guard characters[index] == "_",
                  index + 1 < characters.count,
                  (index == 0 || (!characters[index - 1].isLetter &&
                      !characters[index - 1].isNumber && characters[index - 1] != "_")),
                  characters[index + 1].isLowercase else {
                index += 1
                continue
            }
            var end = index + 2
            while end < characters.count,
                  characters[end].isLetter || characters[end].isNumber || characters[end] == "_" {
                end += 1
            }
            identifiers.insert(String(characters[index..<end]))
            index = end
        }
        return identifiers
    }

    /// Checks for an exact `// SAFETY: explanation` on the immediately
    /// preceding physical line. Blank lines and same-line comments do not count.
    private func hasSafetyComment<T: SyntaxProtocol>(_ node: T) -> Bool {
        SafetyRationaleDetector.rationale(before: node, in: sourceFile) != nil
    }
}
