import Foundation
import SwiftSyntax

/// Reports calls/references that SourceKit resolves to explicitly configured prohibited crypto APIs.
/// The rule never falls back to name matching when semantic evidence is absent or ambiguous.
public final class InsecureCryptoRule: Rule {
    public var id: String { "insecure-crypto" }
    public var name: String { "Prohibited Cryptographic API" }
    public var description: String {
        "Reports semantically resolved references to explicitly prohibited cryptographic APIs"
    }
    public var category: RuleCategory { .security }
    public var defaultSeverity: DiagnosticSeverity { .error }
    public var enabledByDefault: Bool { false }

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        let ruleConfiguration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        let configuredAPIs = ruleConfiguration.parameter("prohibitedCryptoAPIs", defaultValue: [String]())
        let prohibitedAPIs = configuredAPIs.compactMap(ProhibitedAPI.init)
        guard !prohibitedAPIs.isEmpty, let resolver = context.semanticResolver else { return [] }

        let symbols = Set(prohibitedAPIs.map(\.symbol))
        let collector = CryptoReferenceCollector(sourceFile: sourceFile, candidateSymbols: symbols)
        collector.walk(sourceFile.tree)
        guard !collector.candidates.isEmpty else { return [] }

        let referenceLocations = collector.candidates.map(\.referenceLocation)
        let resolvedTypes = await resolver.resolveTypes(at: referenceLocations)
        var findings: [Violation] = []

        for candidate in collector.candidates {
            guard let resolved = resolvedTypes[candidate.referenceLocation],
                  resolved.source == .sourceKit,
                  resolved.confidence == 1.0,
                  resolved.declarationUSR?.isEmpty == false,
                  !resolved.isInternal else {
                continue
            }

            let matchingAPI = prohibitedAPIs.first { prohibited in
                prohibited.matches(identifier: candidate.identifier, resolved: resolved)
            }
            guard let matchingAPI else { continue }

            let finding = ViolationBuilder(
                ruleId: id,
                category: category,
                location: candidate.location
            )
            .message("Reference resolves to prohibited cryptographic API '\(matchingAPI.qualifiedName)'")
            .suggestFix("Replace it with an approved, semantically equivalent cryptographic primitive")
            .severity(ruleConfiguration.severity)
            .matchedConstruct(candidate.construct)
            .addSupportingContext(key: "resolvedModule", value: resolved.moduleName ?? "")
            .addSupportingContext(key: "resolvedDeclaration", value: resolved.fullyQualifiedName)
            .addSupportingContext(key: "declarationUSR", value: resolved.declarationUSR ?? "")
            .addSupportingContext(key: "declarationName", value: resolved.declarationName ?? "")
            .build()
            findings.append(finding)
        }

        return findings
    }
}

private struct ProhibitedAPI: Sendable {
    let qualifiedName: String
    let module: String
    let symbol: String
    let requiresQualifiedDeclaration: Bool

    init?(_ configuredName: String) {
        let components = configuredName.split(separator: ".").map(String.init)
        guard components.count >= 2,
              let module = components.first,
              let symbol = components.last,
              !module.isEmpty,
              !symbol.isEmpty else {
            return nil
        }
        self.qualifiedName = configuredName
        self.module = module
        self.symbol = symbol
        self.requiresQualifiedDeclaration = components.count > 2
    }

    func matches(
        identifier: String,
        resolved: SemanticTypeResolver.ResolvedType
    ) -> Bool {
        guard identifier == symbol,
              resolved.declarationUSR?.isEmpty == false else {
            return false
        }
        let resolvedModule = resolved.moduleName ??
            resolved.fullyQualifiedName.split(separator: ".").first.map(String.init)
        guard resolvedModule == module else { return false }

        // A module-level API is uniquely constrained by module, declaration
        // spelling, and SourceKit USR. Nested API names additionally require
        // SourceKit's qualified type to prove the containing declaration.
        guard requiresQualifiedDeclaration else { return true }
        return resolved.fullyQualifiedName == qualifiedName ||
            resolved.fullyQualifiedName.hasPrefix(qualifiedName + ".") ||
            resolved.fullyQualifiedName.hasPrefix(qualifiedName + "<")
    }
}

private struct CryptoReferenceCandidate: Sendable {
    let referenceLocation: SemanticTypeResolver.ReferenceLocation
    let location: Location
    let identifier: String
    let construct: String
}

private final class CryptoReferenceCollector: SyntaxVisitor {
    private let sourceFile: SourceFile
    private let candidateSymbols: Set<String>
    private var seenLocations = Set<SemanticTypeResolver.ReferenceLocation>()
    private(set) var candidates: [CryptoReferenceCandidate] = []

    init(sourceFile: SourceFile, candidateSymbols: Set<String>) {
        self.sourceFile = sourceFile
        self.candidateSymbols = candidateSymbols
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        record(identifier: node.baseName.text, syntax: Syntax(node))
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        record(identifier: node.declName.baseName.text, syntax: Syntax(node))
        return .visitChildren
    }

    private func record(identifier: String, syntax: Syntax) {
        guard candidateSymbols.contains(identifier) else { return }
        let location = sourceFile.location(for: syntax.positionAfterSkippingLeadingTrivia)
        let referenceLocation = SemanticTypeResolver.ReferenceLocation(
            file: sourceFile.url.path,
            line: location.line,
            column: location.column,
            identifier: identifier
        )
        guard seenLocations.insert(referenceLocation).inserted else { return }
        candidates.append(
            CryptoReferenceCandidate(
                referenceLocation: referenceLocation,
                location: location,
                identifier: identifier,
                construct: syntax.description.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        )
    }
}
