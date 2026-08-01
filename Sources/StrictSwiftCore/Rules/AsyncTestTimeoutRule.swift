import Foundation
import SwiftSyntax

/// Detects excessive timeouts and sleep calls in test code
public final class AsyncTestTimeoutRule: Rule {
    public var id: String { "async-test-timeout" }
    public var name: String { "Async Test Timeout" }
    public var description: String { "Detects excessive timeouts and sleep calls in test code that slow down test suites" }
    public var category: RuleCategory { .testing }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        var violations: [Violation] = []
        let tree = sourceFile.tree

        let ruleConfiguration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let visitor = AsyncTestTimeoutVisitor(
            sourceFile: sourceFile,
            maxSleepSeconds: ruleConfiguration.parameter("maxSleepSeconds", defaultValue: 5.0),
            maxTimeoutSeconds: ruleConfiguration.parameter("maxTimeoutSeconds", defaultValue: 30.0)
        )
        visitor.walk(tree)
        violations = visitor.violations

        return violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift" && sourceFile.sourceRole == .test
    }
}

/// Syntax visitor that finds timeout and sleep issues in tests
private final class AsyncTestTimeoutVisitor: SyntaxVisitor {
    let sourceFile: SourceFile
    var violations: [Violation] = []
    
    private let maxSleepSeconds: Double
    private let maxTimeoutSeconds: Double

    init(sourceFile: SourceFile, maxSleepSeconds: Double, maxTimeoutSeconds: Double) {
        self.sourceFile = sourceFile
        self.maxSleepSeconds = maxSleepSeconds
        self.maxTimeoutSeconds = maxTimeoutSeconds
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Check for sleep calls
        if isQualifiedMemberCall(node.calledExpression, baseNames: ["Task", "Thread"], memberName: "sleep") {
            if let duration = extractSleepDuration(from: node) {
                if duration > maxSleepSeconds {
                    let location = sourceFile.location(of: node)
                    violations.append(
                        ViolationBuilder(
                            ruleId: "async-test-timeout",
                            category: .testing,
                            location: location
                        )
                        .message("Literal sleep of \(duration)s exceeds configured maximum \(maxSleepSeconds)s")
                        .suggestFix("Use expectations/waiters or reduce sleep duration")
                        .severity(.warning)
                        .matchedConstruct(node.trimmedDescription)
                        .build()
                    )
                }
            }
        }
        
        // Check for XCTestExpectation timeout
        if isQualifiedMemberCall(
            node.calledExpression,
            baseNames: ["XCTestCase", "XCTWaiter"],
            memberName: "wait"
        ) {
            if let timeout = extractWaitTimeout(from: node) {
                if timeout > maxTimeoutSeconds {
                    let location = sourceFile.location(of: node)
                    violations.append(
                        ViolationBuilder(
                            ruleId: "async-test-timeout",
                            category: .testing,
                            location: location
                        )
                        .message("Literal expectation timeout of \(timeout)s exceeds configured maximum \(maxTimeoutSeconds)s")
                        .suggestFix("Reduce timeout or investigate why test needs such long waits")
                        .severity(.warning)
                        .matchedConstruct(node.trimmedDescription)
                        .build()
                    )
                }
            }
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
    
    private func isQualifiedMemberCall(
        _ expression: ExprSyntax,
        baseNames: Set<String>,
        memberName: String
    ) -> Bool {
        guard let memberAccess = expression.as(MemberAccessExprSyntax.self),
              memberAccess.declName.baseName.text == memberName,
              let base = memberAccess.base?.as(DeclReferenceExprSyntax.self) else {
            return false
        }
        return baseNames.contains(base.baseName.text)
    }
    
    private func extractSleepDuration(from node: FunctionCallExprSyntax) -> Double? {
        for argument in node.arguments {
            // Look for the duration argument
            let label = argument.label?.text ?? ""
            let expr = argument.expression
            
            // Task.sleep(nanoseconds:)
            if label == "nanoseconds" {
                if let value = extractNumericValue(from: expr) {
                    return value / 1_000_000_000.0
                }
            }
            
            // Task.sleep(for:) with Duration
            if label == "for" {
                if let value = extractDurationValue(from: expr) {
                    return value
                }
            }
            
            // Thread.sleep(forTimeInterval:)
            if label == "forTimeInterval" {
                if let value = extractNumericValue(from: expr) {
                    return value
                }
            }
            
        }
        
        return nil
    }
    
    private func extractWaitTimeout(from node: FunctionCallExprSyntax) -> Double? {
        for argument in node.arguments {
            let label = argument.label?.text ?? ""
            
            if label == "timeout" {
                if let value = extractNumericValue(from: argument.expression) {
                    return value
                }
            }
        }
        return nil
    }
    
    private func extractNumericValue(from expr: ExprSyntax) -> Double? {
        // Integer literal (strip underscores first for literals like 1_000_000)
        if let intLiteral = expr.as(IntegerLiteralExprSyntax.self) {
            let text = intLiteral.literal.text.replacingOccurrences(of: "_", with: "")
            return Double(text)
        }
        
        // Float literal (strip underscores for literals like 1_000.5)
        if let floatLiteral = expr.as(FloatLiteralExprSyntax.self) {
            let text = floatLiteral.literal.text.replacingOccurrences(of: "_", with: "")
            return Double(text)
        }
        
        return nil
    }
    
    private func extractDurationValue(from expr: ExprSyntax) -> Double? {
        // Handle .seconds(X), .milliseconds(X), etc.
        if let memberAccess = expr.as(MemberAccessExprSyntax.self) {
            // Check if it's a Duration call
            if let funcCall = memberAccess.base?.as(FunctionCallExprSyntax.self) {
                return extractDurationValue(from: ExprSyntax(funcCall))
            }
        }
        
        if let funcCall = expr.as(FunctionCallExprSyntax.self) {
            let functionName = extractFunctionName(from: funcCall.calledExpression)
            
            for argument in funcCall.arguments {
                if let value = extractNumericValue(from: argument.expression) {
                    switch functionName {
                    case "seconds":
                        return value
                    case "milliseconds":
                        return value / 1000.0
                    case "microseconds":
                        return value / 1_000_000.0
                    case "nanoseconds":
                        return value / 1_000_000_000.0
                    default:
                        break
                    }
                }
            }
        }
        
        return nil
    }
}
