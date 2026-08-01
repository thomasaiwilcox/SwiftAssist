import Foundation
import SwiftSyntax

/// Reports unusually large classes using only directly measurable syntax.
///
/// These metrics are architectural advice, not proof that a type has too many
/// responsibilities. The rule deliberately does not duplicate the exact
/// function-length, nesting, complexity, or project-cycle rules.
public final class EnhancedGodClassRule: Rule {
    public var id: String { "god-class" }
    public var name: String { "God Object Metrics" }
    public var description: String {
        "Advises on classes with unusually many methods, stored properties, dependency type spellings, or source lines"
    }
    public var category: RuleCategory { .architecture }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              configuration.enabled else {
            return []
        }

        let collector = GodObjectMetricCollector(
            sourceFile: sourceFile,
            severity: configuration.severity,
            maximumMethods: configuration.parameter("maxMethods", defaultValue: 15),
            maximumProperties: configuration.parameter("maxProperties", defaultValue: 15),
            maximumDependencies: configuration.parameter("maxDependencies", defaultValue: 10),
            maximumLines: configuration.parameter("maxLines", defaultValue: 200)
        )
        collector.walk(sourceFile.tree)
        return collector.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private final class GodObjectMetricCollector: SyntaxVisitor {
    private static let commonValueTypes: Set<String> = [
        "Any", "AnyObject", "Array", "Bool", "Character", "Data", "Date",
        "Decimal", "Dictionary", "Double", "Float", "Int", "Int8", "Int16",
        "Int32", "Int64", "Never", "Optional", "Result", "Set", "String",
        "Substring", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "URL", "UUID", "Void"
    ]

    private let sourceFile: SourceFile
    private let severity: DiagnosticSeverity
    private let maximumMethods: Int
    private let maximumProperties: Int
    private let maximumDependencies: Int
    private let maximumLines: Int
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        maximumMethods: Int,
        maximumProperties: Int,
        maximumDependencies: Int,
        maximumLines: Int
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.maximumMethods = maximumMethods
        self.maximumProperties = maximumProperties
        self.maximumDependencies = maximumDependencies
        self.maximumLines = maximumLines
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        let metrics = metrics(for: node)
        let className = node.name.text
        let construct = "class \(className)"
        let location = sourceFile.location(of: node)

        if metrics.methodCount > maximumMethods {
            violations.append(
                finding(
                    at: location,
                    construct: construct,
                    message: "Class '\(className)' has too many methods (\(metrics.methodCount); advisory limit: \(maximumMethods))",
                    fix: "Consider extracting cohesive behavior into focused types",
                    metric: "methodCount",
                    value: metrics.methodCount,
                    maximum: maximumMethods
                )
            )
        }

        if metrics.propertyCount > maximumProperties {
            violations.append(
                finding(
                    at: location,
                    construct: construct,
                    message: "Class '\(className)' has too many stored properties (\(metrics.propertyCount); advisory limit: \(maximumProperties))",
                    fix: "Consider grouping cohesive state into focused value or reference types",
                    metric: "storedPropertyCount",
                    value: metrics.propertyCount,
                    maximum: maximumProperties
                )
            )
        }

        if metrics.dependencies.count > maximumDependencies {
            let names = metrics.dependencies.sorted().joined(separator: ", ")
            violations.append(
                finding(
                    at: location,
                    construct: construct,
                    message: "Class '\(className)' declares too many distinct stored-property dependency types (\(metrics.dependencies.count); advisory limit: \(maximumDependencies))",
                    fix: "Review whether the class is coordinating unrelated collaborators",
                    metric: "dependencyTypeCount",
                    value: metrics.dependencies.count,
                    maximum: maximumDependencies,
                    additionalContext: ["dependencyTypeSpellings": names]
                )
            )
        }

        if metrics.lineCount > maximumLines {
            violations.append(
                finding(
                    at: location,
                    construct: construct,
                    message: "Class '\(className)' spans \(metrics.lineCount) source lines (advisory limit: \(maximumLines))",
                    fix: "Review whether the class contains separable responsibilities",
                    metric: "sourceLineCount",
                    value: metrics.lineCount,
                    maximum: maximumLines
                )
            )
        }

        return .visitChildren
    }

    private func metrics(for node: ClassDeclSyntax) -> ClassMetrics {
        var methodCount = 0
        var propertyCount = 0
        var dependencies = Set<String>()

        for member in node.memberBlock.members {
            if member.decl.is(FunctionDeclSyntax.self) {
                methodCount += 1
                continue
            }
            guard let declaration = member.decl.as(VariableDeclSyntax.self),
                  !declaration.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class) }) else {
                continue
            }

            for binding in declaration.bindings where binding.accessorBlock == nil {
                propertyCount += 1
                guard let spelling = binding.typeAnnotation?.type.trimmedDescription,
                      let dependency = dependencyTypeName(from: spelling),
                      !Self.commonValueTypes.contains(dependency) else {
                    continue
                }
                dependencies.insert(dependency)
            }
        }

        let start = sourceFile.location(for: node.positionAfterSkippingLeadingTrivia).line
        let end = sourceFile.location(for: node.endPositionBeforeTrailingTrivia).line
        return ClassMetrics(
            methodCount: methodCount,
            propertyCount: propertyCount,
            dependencies: dependencies,
            lineCount: max(1, end - start + 1)
        )
    }

    /// Reduces wrappers and module qualification to one stable type spelling.
    /// This remains intentionally advisory because syntax alone cannot prove
    /// whether a stored property is a runtime dependency.
    private func dependencyTypeName(from spelling: String) -> String? {
        let identifiers = spelling.split { !$0.isLetter && !$0.isNumber && $0 != "_" }
        guard let candidate = identifiers.last(where: { token in
            token.first?.isUppercase == true && !Self.commonValueTypes.contains(String(token))
        }) else {
            return nil
        }
        return String(candidate)
    }

    private func finding(
        at location: Location,
        construct: String,
        message: String,
        fix: String,
        metric: String,
        value: Int,
        maximum: Int,
        additionalContext: [String: String] = [:]
    ) -> Violation {
        var builder = ViolationBuilder(ruleId: "god-class", category: .architecture, location: location)
            .message(message)
            .suggestFix(fix)
            .severity(severity)
            .matchedConstruct(construct)
            .addSupportingContext(key: "metric", value: metric)
            .addSupportingContext(key: "measuredValue", value: String(value))
            .addSupportingContext(key: "advisoryMaximum", value: String(maximum))
        for (key, contextValue) in additionalContext.sorted(by: { $0.key < $1.key }) {
            builder = builder.addSupportingContext(key: key, value: contextValue)
        }
        return builder.build()
    }
}

private struct ClassMetrics {
    let methodCount: Int
    let propertyCount: Int
    let dependencies: Set<String>
    let lineCount: Int
}
