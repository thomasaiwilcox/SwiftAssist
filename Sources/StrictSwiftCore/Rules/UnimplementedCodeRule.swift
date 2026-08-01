import Foundation
import SwiftSyntax

/// Detects exact placeholder comments and exact static placeholder messages.
///
/// This rule deliberately does not search arbitrary source text. Comments are
/// read from SwiftSyntax trivia, and fatalError messages must be static string
/// literals that exactly match a known placeholder.
public final class UnimplementedCodeRule: Rule, @unchecked Sendable {
    // SAFETY: @unchecked Sendable is safe because this rule has no mutable state.

    public static let version = "2.0.0"

    public var id: String { "unimplemented-code" }
    public var name: String { "Unimplemented Code" }
    public var description: String {
        "Detects exact TODO:/FIXME: comment markers and exact fatalError placeholder messages"
    }
    public var category: RuleCategory { .safety }
    public var defaultSeverity: DiagnosticSeverity { .warning }
    public var enabledByDefault: Bool { true }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfiguration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard context.configuration.shouldAnalyze(ruleId: id, sourceFile: sourceFile),
              ruleConfiguration.enabled else {
            return []
        }

        let analyzer = UnimplementedCodeAnalyzer(
            sourceFile: sourceFile,
            annotationTracker: context.annotationTracker()
        )
        analyzer.walk(sourceFile.tree)
        return analyzer.violations
    }

    public func shouldAnalyze(_ sourceFile: SourceFile) -> Bool {
        sourceFile.url.pathExtension == "swift"
    }
}

private final class UnimplementedCodeAnalyzer: SyntaxAnyVisitor {
    private static let placeholderMessages: Set<String> = [
        "fixme",
        "not implemented",
        "not implemented yet",
        "placeholder",
        "todo",
        "unimplemented"
    ]

    private static let markerExpression = try? NSRegularExpression(
        pattern: #"(?m)^[\t ]*(?://[/!]?[\t ]*|/\*+[\t ]*|\*[\t ]*)(TODO|FIXME):"#
    )

    private let sourceFile: SourceFile
    private let annotationTracker: AnnotationScopeTracker
    private var reportedMarkerOffsets = Set<Int>()
    private(set) var violations: [Violation] = []

    init(sourceFile: SourceFile, annotationTracker: AnnotationScopeTracker) {
        self.sourceFile = sourceFile
        self.annotationTracker = annotationTracker
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard isFatalErrorSpelling(node.calledExpression),
              let firstArgument = node.arguments.first,
              let literal = firstArgument.expression.as(StringLiteralExprSyntax.self),
              literal.segments.count == 1,
              let segment = literal.segments.first?.as(StringSegmentSyntax.self) else {
            return .visitChildren
        }

        let message = segment.content.text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard Self.placeholderMessages.contains(message) else { return .visitChildren }

        reportViolation(
            at: node,
            message: "fatalError uses exact placeholder message '\(segment.content.text)'",
            matchedConstruct: node.trimmedDescription
        )
        return .visitChildren
    }

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        inspect(token.leadingTrivia, startingAt: token.position)
        inspect(token.trailingTrivia, startingAt: token.endPositionBeforeTrailingTrivia)
        return .visitChildren
    }

    private func inspect(_ trivia: Trivia, startingAt start: AbsolutePosition) {
        var pieceStart = start
        for piece in trivia {
            switch piece {
            case .lineComment(let text),
                 .docLineComment(let text),
                 .blockComment(let text),
                 .docBlockComment(let text):
                recordMarkers(in: text, startingAt: pieceStart)
            default:
                break
            }
            pieceStart = pieceStart.advanced(by: piece.sourceLength.utf8Length)
        }
    }

    private func recordMarkers(in comment: String, startingAt commentStart: AbsolutePosition) {
        guard let markerExpression = Self.markerExpression else { return }
        let fullRange = NSRange(comment.startIndex..<comment.endIndex, in: comment)
        for match in markerExpression.matches(in: comment, range: fullRange) {
            guard let markerRange = Swift.Range<String.Index>(match.range(at: 1), in: comment) else {
                continue
            }
            let markerOffset = comment[..<markerRange.lowerBound].utf8.count
            let position = commentStart.advanced(by: markerOffset)
            guard reportedMarkerOffsets.insert(position.utf8Offset).inserted else { continue }

            let location = sourceFile.location(for: position)
            guard !isTestOnly(location) else { continue }
            let marker = String(comment[markerRange])
            violations.append(
                ViolationBuilder(
                    ruleId: "unimplemented-code",
                    category: .safety,
                    location: location
                )
                .message("\(marker) marker should be resolved before production")
                .suggestFix("Implement the required functionality or remove the marker")
                .severity(.warning)
                .matchedConstruct("\(marker):")
                .build()
            )
        }
    }

    private func isFatalErrorSpelling(_ expression: ExprSyntax) -> Bool {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text == "fatalError"
        }
        if let member = expression.as(MemberAccessExprSyntax.self),
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" {
            return member.declName.baseName.text == "fatalError"
        }
        return false
    }

    private func isTestOnly(_ location: Location) -> Bool {
        annotationTracker.isInScope(
            annotation: .testOnly,
            file: sourceFile.url,
            line: location.line
        )
    }

    private func reportViolation(
        at node: SyntaxProtocol,
        message: String,
        matchedConstruct: String
    ) {
        let location = sourceFile.location(of: node)
        guard !isTestOnly(location) else { return }

        violations.append(
            ViolationBuilder(
                ruleId: "unimplemented-code",
                category: .safety,
                location: location
            )
            .message(message)
            .suggestFix("Implement the functionality or remove the placeholder")
            .severity(.warning)
            .matchedConstruct(matchedConstruct)
            .build()
        )
    }
}
