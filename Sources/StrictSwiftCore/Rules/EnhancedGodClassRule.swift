import Foundation
import SwiftSyntax

/// Reports classes with corroborating architectural indicators using only directly measurable syntax.
///
/// These metrics are architectural advice, not proof that a type has too many
/// responsibilities. Correlated metrics such as method and line counts belong
/// to one evidence dimension and do not corroborate each other by themselves.
/// The rule deliberately does not duplicate the exact function-length, nesting,
/// complexity, or project-cycle rules.
public final class EnhancedGodClassRule: Rule {
    public static let version = "1.1.0"

    public var id: String { "god-class" }
    public var name: String { "God Object Metrics" }
    public var description: String {
        "Advises when class metrics from multiple evidence dimensions corroborate an architectural review lead"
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
            maximumLines: configuration.parameter("maxLines", defaultValue: 200),
            minimumExceededMetrics: configuration.parameter("minimumExceededMetrics", defaultValue: 2)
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
    private let minimumExceededMetrics: Int
    private(set) var violations: [Violation] = []

    init(
        sourceFile: SourceFile,
        severity: DiagnosticSeverity,
        maximumMethods: Int,
        maximumProperties: Int,
        maximumDependencies: Int,
        maximumLines: Int,
        minimumExceededMetrics: Int
    ) {
        self.sourceFile = sourceFile
        self.severity = severity
        self.maximumMethods = maximumMethods
        self.maximumProperties = maximumProperties
        self.maximumDependencies = maximumDependencies
        self.maximumLines = maximumLines
        self.minimumExceededMetrics = min(max(minimumExceededMetrics, 1), 4)
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        guard !hasCohesionRationale(node) else { return .visitChildren }

        let metrics = metrics(for: node)
        let className = node.name.text
        let construct = "class \(className)"
        let location = sourceFile.location(of: node)

        let exceededMetrics = [
            ExceededMetric(
                name: "methodCount",
                dimension: .implementationScale,
                value: metrics.methodCount,
                maximum: maximumMethods
            ),
            ExceededMetric(
                name: "storedPropertyCount",
                dimension: .stateBreadth,
                value: metrics.propertyCount,
                maximum: maximumProperties
            ),
            ExceededMetric(
                name: "dependencyTypeCount",
                dimension: .collaboratorBreadth,
                value: metrics.dependencies.count,
                maximum: maximumDependencies
            ),
            ExceededMetric(
                name: "sourceLineCount",
                dimension: .implementationScale,
                value: metrics.lineCount,
                maximum: maximumLines
            )
        ].filter(\.isExceeded)

        let evidenceDimensions = Set(exceededMetrics.map(\.dimension))
        let requiredDimensionCount = min(minimumExceededMetrics, 2)
        guard exceededMetrics.count >= minimumExceededMetrics,
              evidenceDimensions.count >= requiredDimensionCount else {
            return .visitChildren
        }

        violations.append(
            finding(
                at: location,
                construct: construct,
                className: className,
                exceededMetrics: exceededMetrics,
                evidenceDimensions: evidenceDimensions,
                dependencyTypeSpellings: metrics.dependencies.sorted()
            )
        )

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
        className: String,
        exceededMetrics: [ExceededMetric],
        evidenceDimensions: Set<MetricEvidenceDimension>,
        dependencyTypeSpellings: [String]
    ) -> Violation {
        let summary = exceededMetrics
            .map { "\($0.name)=\($0.value) (advisory maximum: \($0.maximum))" }
            .joined(separator: ", ")
        var builder = ViolationBuilder(ruleId: "god-class", category: .architecture, location: location)
            .message(
                "Class '\(className)' exceeds \(exceededMetrics.count) metrics across "
                    + "\(evidenceDimensions.count) evidence dimensions: \(summary)"
            )
            .suggestFix(
                "Review whether the evidence dimensions arise from unrelated responsibilities; "
                    + "extract only a cohesive boundary, or document an invariant-bound type with "
                    + "'cohesive-type: <reason>'"
            )
            .severity(severity)
            .matchedConstruct(construct)
            .addSupportingContext(key: "exceededMetricCount", value: String(exceededMetrics.count))
            .addSupportingContext(
                key: "exceededMetrics",
                value: exceededMetrics.map(\.name).joined(separator: ",")
            )
            .addSupportingContext(key: "evidenceDimensionCount", value: String(evidenceDimensions.count))
            .addSupportingContext(
                key: "evidenceDimensions",
                value: evidenceDimensions.map(\.rawValue).sorted().joined(separator: ",")
            )
            .addSupportingContext(key: "responsibilityCohesionEvidence", value: "unproven")
            .addSupportingContext(
                key: "transformationAuthority",
                value: "responsibility-boundary-review"
            )
        for metric in exceededMetrics {
            builder = builder
                .addSupportingContext(key: metric.name, value: String(metric.value))
                .addSupportingContext(key: "\(metric.name)AdvisoryMaximum", value: String(metric.maximum))
        }
        if exceededMetrics.contains(where: { $0.name == "dependencyTypeCount" }) {
            builder = builder.addSupportingContext(
                key: "dependencyTypeSpellings",
                value: dependencyTypeSpellings.joined(separator: ", ")
            )
        }
        return builder.build()
    }

    private func hasCohesionRationale(_ node: ClassDeclSyntax) -> Bool {
        for piece in node.leadingTrivia {
            let comment: String
            switch piece {
            case .lineComment(let text),
                 .docLineComment(let text),
                 .blockComment(let text),
                 .docBlockComment(let text):
                comment = text.lowercased()
            default:
                continue
            }

            guard let marker = comment.range(of: "cohesive-type:"),
                  !comment[marker.upperBound...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "*/"))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty else {
                continue
            }
            return true
        }
        return false
    }
}

private enum MetricEvidenceDimension: String, Hashable {
    case implementationScale
    case stateBreadth
    case collaboratorBreadth
}

private struct ExceededMetric {
    let name: String
    let dimension: MetricEvidenceDimension
    let value: Int
    let maximum: Int

    var isExceeded: Bool { value > maximum }
}

private struct ClassMetrics {
    let methodCount: Int
    let propertyCount: Int
    let dependencies: Set<String>
    let lineCount: Int
}
