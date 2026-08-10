import Foundation
import SwiftSyntax

/// Detects test methods that have no assertions
public final class AssertionCoverageRule: Rule {
    public var id: String { "assertion-coverage" }
    public var name: String { "Test Assertion Coverage" }
    public var description: String { "Detects test methods without any assertions, which may indicate incomplete tests" }
    public var category: RuleCategory { .testing }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let configured = Set(configuration.parameter(
            "assertionFunctionNames",
            defaultValue: [String]()
        ))
        let helperNames = context.assertionHelperNames(for: sourceFile).union(configured)
        let visitor = AssertionCoverageVisitor(
            sourceFile: sourceFile,
            assertionHelperNames: helperNames
        )
        visitor.walk(sourceFile.tree)
        return visitor.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift" && sourceFile.isTestSource
    }
}

/// Syntax visitor that checks test methods for assertions
private final class AssertionCoverageVisitor: SyntaxVisitor {
    let sourceFile: SourceFile
    let assertionHelperNames: Set<String>
    var violations: [Violation] = []
    
    /// Track if we're in a test class
    private var inTestClass = false
    private var testClassStack: [Bool] = []

    init(sourceFile: SourceFile, assertionHelperNames: Set<String>) {
        self.sourceFile = sourceFile
        self.assertionHelperNames = assertionHelperNames
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check if this is a test class (inherits from XCTestCase)
        let isTestClass = isXCTestCaseSubclass(node.inheritanceClause)
        testClassStack.append(inTestClass)
        inTestClass = isTestClass
        return .visitChildren
    }
    
    override func visitPost(_ node: ClassDeclSyntax) {
        inTestClass = testClassStack.popLast() ?? false
    }
    
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        // Check for XCTest test methods (func test...)
        let functionName = node.name.text
        let hasXCTestSignature = node.signature.parameterClause.parameters.isEmpty
            && node.signature.returnClause == nil
        let isXCTestMethod = inTestClass
            && functionName.hasPrefix("test")
            && hasXCTestSignature
        
        // Check for Swift Testing @Test attribute
        let hasTestAttribute = node.attributes.contains { attr in
            if case .attribute(let attribute) = attr {
                let attrName = attribute.attributeName.description.trimmingCharacters(in: .whitespaces)
                return attrName == "Test"
            }
            return false
        }
        
        guard isXCTestMethod || hasTestAttribute else {
            return .visitChildren
        }
        
        // Check if the function body contains assertions
        guard let body = node.body else {
            return .visitChildren
        }
        
        let assertionChecker = AssertionChecker(assertionHelperNames: assertionHelperNames)
        assertionChecker.walk(body)
        
        if !assertionChecker.hasAssertion && !assertionChecker.hasThrow {
            let location = sourceFile.location(of: node)
            
            violations.append(
                ViolationBuilder(
                    ruleId: "assertion-coverage",
                    category: .testing,
                    location: location
                )
                .message("Test method '\(functionName)' has no assertions")
                .suggestFix("Add XCTAssert*, #expect, or throw to verify expected behavior")
                .severity(.warning)
                .build()
            )
        }
        
        return .skipChildren // Don't need to visit nested functions
    }
    
    private func isXCTestCaseSubclass(_ inheritanceClause: InheritanceClauseSyntax?) -> Bool {
        guard let inheritance = inheritanceClause else {
            return false
        }
        
        for inheritedType in inheritance.inheritedTypes {
            let typeName = inheritedType.type.description.trimmingCharacters(in: .whitespaces)
            if typeName == "XCTestCase" || typeName.hasSuffix("TestCase") {
                return true
            }
        }
        
        return false
    }
}

/// Helper visitor to check for assertions in a function body
private final class AssertionChecker: SyntaxVisitor {
    var hasAssertion = false
    var hasThrow = false
    
    /// XCTest assertion functions
    private let assertionHelperNames: Set<String>

    static let xctestAssertions: Set<String> = [
        "XCTAssert", "XCTAssertTrue", "XCTAssertFalse",
        "XCTAssertNil", "XCTAssertNotNil",
        "XCTAssertEqual", "XCTAssertNotEqual",
        "XCTAssertIdentical", "XCTAssertNotIdentical",
        "XCTAssertGreaterThan", "XCTAssertGreaterThanOrEqual",
        "XCTAssertLessThan", "XCTAssertLessThanOrEqual",
        "XCTAssertThrowsError", "XCTAssertNoThrow",
        "XCTFail", "XCTSkip", "XCTSkipIf", "XCTSkipUnless",
        "XCTUnwrap", "XCTExpectFailure"
    ]

    /// Swift Testing APIs whose successful completion verifies test behavior
    /// without using a macro. `confirmation` fails when its expected count is
    /// not satisfied, so it is assertion evidence rather than a helper-name
    /// heuristic.
    static let swiftTestingAssertions: Set<String> = ["confirmation"]
    
    init(assertionHelperNames: Set<String> = []) {
        self.assertionHelperNames = assertionHelperNames
        super.init(viewMode: .sourceAccurate)
    }
    
    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let functionName = extractFunctionName(from: node.calledExpression)
        
        // Check XCTest assertions
        if Self.xctestAssertions.contains(functionName) ||
            Self.swiftTestingAssertions.contains(functionName) ||
            assertionHelperNames.contains(functionName) {
            hasAssertion = true
        }
        
        // Check for Issue.record (Swift Testing)
        if functionName == "record" {
            let fullExpr = node.calledExpression.description.trimmingCharacters(in: .whitespaces)
            if fullExpr.contains("Issue") {
                hasAssertion = true
            }
        }
        
        return .visitChildren
    }
    
    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        // Check Swift Testing macros (#expect, #require)
        let macroName = node.macroName.text
        if macroName == "expect" || macroName == "require" {
            hasAssertion = true
        }
        return .visitChildren
    }
    
    override func visit(_ node: ThrowStmtSyntax) -> SyntaxVisitorContinueKind {
        // Throwing an error is a valid test assertion mechanism
        hasThrow = true
        return .visitChildren
    }
    
    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        // try expression without ? or ! can throw
        if node.questionOrExclamationMark == nil {
            // This is a plain `try` which propagates errors
            hasThrow = true
        }
        return .visitChildren
    }
    
    private func extractFunctionName(from expr: ExprSyntax) -> String {
        if let declRef = expr.as(DeclReferenceExprSyntax.self) {
            return declRef.baseName.text
        }
        if let memberAccess = expr.as(MemberAccessExprSyntax.self) {
            return memberAccess.declName.baseName.text
        }
        return ""
    }
}

enum AssertionFunctionIndex {
    struct Definition {
        let name: String
        let directlyAsserts: Bool
        let calledFunctions: Set<String>
    }

    static func targetKey(for sourceFile: SourceFile) -> String {
        sourceFile.targetName ?? sourceFile.moduleName
    }

    static func helperNamesByTarget(
        in sourceFiles: [SourceFile]
    ) -> [String: Set<String>] {
        let grouped = Dictionary(grouping: sourceFiles, by: targetKey)
        var namesByTarget = grouped.mapValues { files in
            let definitions = files.flatMap { file -> [Definition] in
                let collector = DefinitionCollector()
                collector.walk(file.tree)
                return collector.definitions
            }
            var known = Set(definitions.filter(\.directlyAsserts).map(\.name))
            var changed = true
            while changed {
                changed = false
                for definition in definitions
                where !known.contains(definition.name) &&
                    !definition.calledFunctions.isDisjoint(with: known) {
                    known.insert(definition.name)
                    changed = true
                }
            }
            return known
        }
        let importsByTarget = grouped.mapValues { files in
            Set(files.flatMap { $0.imports.map(\.moduleName) })
        }
        var changed = true
        while changed {
            changed = false
            for (target, imports) in importsByTarget {
                let importedNames = imports.reduce(into: Set<String>()) { result, module in
                    result.formUnion(namesByTarget[module] ?? [])
                }
                let previousCount = namesByTarget[target, default: []].count
                namesByTarget[target, default: []].formUnion(importedNames)
                changed = changed || namesByTarget[target, default: []].count != previousCount
            }
        }
        return namesByTarget
    }

    private final class DefinitionCollector: SyntaxVisitor {
        var definitions: [Definition] = []

        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            guard let body = node.body else { return .visitChildren }
            let signals = AssertionSignalCollector()
            signals.walk(body)
            definitions.append(Definition(
                name: node.name.text,
                directlyAsserts: signals.directlyAsserts,
                calledFunctions: signals.calledFunctions
            ))
            return .visitChildren
        }
    }

    private final class AssertionSignalCollector: SyntaxVisitor {
        var directlyAsserts = false
        var calledFunctions = Set<String>()

        init() { super.init(viewMode: .sourceAccurate) }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            let name = functionName(node.calledExpression)
            if !name.isEmpty { calledFunctions.insert(name) }
            if AssertionChecker.xctestAssertions.contains(name) ||
                AssertionChecker.swiftTestingAssertions.contains(name) ||
                (name == "record" && node.calledExpression.trimmedDescription.contains("Issue")) {
                directlyAsserts = true
            }
            return .visitChildren
        }

        override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
            if node.macroName.text == "expect" || node.macroName.text == "require" {
                directlyAsserts = true
            }
            return .visitChildren
        }

        private func functionName(_ expression: ExprSyntax) -> String {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                return reference.baseName.text
            }
            if let member = expression.as(MemberAccessExprSyntax.self) {
                return member.declName.baseName.text
            }
            return ""
        }
    }
}
