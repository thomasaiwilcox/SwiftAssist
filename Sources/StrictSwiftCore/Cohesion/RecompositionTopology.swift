import Foundation
import SwiftParser
import SwiftSyntax

struct RecompositionResolvedTopology: Sendable, Hashable {
    let target: String
    let role: SourceRole
    let provenance: RecompositionTopologyProvenance

    var isAuthoritative: Bool { provenance.isAuthoritative }
}

/// Resolves the target boundary independently of filename-family inference.
/// Conventional paths may produce useful advisory plans, but never authorize
/// automatic application.
struct RecompositionTopologyResolver: Sendable {
    private let projectRoot: URL
    private let configuration: RecompositionConfiguration
    private let swiftPackageTargets: [SwiftPackageTargetMembership]
    private let projectEvidenceTargets: [String: String]

    init(
        projectRoot: URL,
        configuration: RecompositionConfiguration,
        projectEvidenceTargets: [String: String] = [:]
    ) {
        self.projectRoot = projectRoot.standardizedFileURL
        self.configuration = configuration
        self.projectEvidenceTargets = projectEvidenceTargets
        self.swiftPackageTargets = SwiftPackageTopologyLoader.load(
            projectRoot: projectRoot.standardizedFileURL
        )
    }

    func resolve(_ inventory: SourceDocumentInventory) -> RecompositionResolvedTopology {
        let sourceFile = inventory.sourceFile
        if let target = sourceFile.targetName, !target.isEmpty {
            let provenance: RecompositionTopologyProvenance
            switch sourceFile.classification.source {
            case .configuredMapping: provenance = .configured
            case .swiftPackage: provenance = .swiftPM
            default: provenance = .explicitTarget
            }
            return RecompositionResolvedTopology(
                target: target,
                role: sourceFile.sourceRole,
                provenance: provenance
            )
        }

        if let target = projectEvidenceTargets[inventory.relativePath] {
            return RecompositionResolvedTopology(
                target: target,
                role: sourceFile.sourceRole,
                provenance: .projectEvidence
            )
        }

        let packageMatches = swiftPackageTargets.filter {
            $0.contains(inventory.relativePath)
        }
        if packageMatches.count == 1, let membership = packageMatches.first {
            return RecompositionResolvedTopology(
                target: membership.target,
                role: membership.role,
                provenance: .swiftPM
            )
        }

        if sourceFile.moduleName != "Unknown", !sourceFile.moduleName.isEmpty {
            return RecompositionResolvedTopology(
                target: sourceFile.moduleName,
                role: sourceFile.sourceRole,
                provenance: .explicitTarget
            )
        }

        let configuredTargets = Set(configuration.families.compactMap { family -> String? in
            guard Self.matchesAny(inventory.relativePath, patterns: family.include),
                  !Self.matchesAny(inventory.relativePath, patterns: family.exclude) else {
                return nil
            }
            return family.target
        })
        if configuredTargets.count == 1, let target = configuredTargets.first {
            return RecompositionResolvedTopology(
                target: target,
                role: sourceFile.sourceRole,
                provenance: .configured
            )
        }

        let components = inventory.relativePath.split(separator: "/").map(String.init)
        let conventionalTarget = components.firstIndex(where: {
            $0 == "Sources" || $0 == "Tests"
        }).flatMap { index -> String? in
            components.indices.contains(index + 1) ? components[index + 1] : nil
        } ?? "Unknown"
        return RecompositionResolvedTopology(
            target: conventionalTarget,
            role: sourceFile.sourceRole,
            provenance: .conventional
        )
    }

    /// Resolves membership for a path that does not exist yet. Only evidence
    /// that describes project-system source roots can authorize creation.
    func authoritativeTopology(forNewPath relativePath: String) -> RecompositionResolvedTopology? {
        if let target = projectEvidenceTargets[relativePath] {
            return RecompositionResolvedTopology(
                target: target,
                role: .production,
                provenance: .projectEvidence
            )
        }
        let packageMatches = swiftPackageTargets.filter {
            $0.contains(relativePath)
        }
        guard packageMatches.count == 1, let membership = packageMatches.first else {
            return nil
        }
        return RecompositionResolvedTopology(
            target: membership.target,
            role: membership.role,
            provenance: .swiftPM
        )
    }

    static func matchesAny(_ path: String, patterns: [String]) -> Bool {
        patterns.contains { ConfiguredDependencyPolicy.matches(pattern: $0, candidate: path) }
    }

    func containedURL(for relativePath: String, allowMissingLeaf: Bool = false) throws -> URL {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else {
            throw RecompositionError.unsafePath(relativePath)
        }
        let lexical = projectRoot.appendingPathComponent(relativePath).standardizedFileURL
        guard lexical.path.hasPrefix(projectRoot.path + "/") else {
            throw RecompositionError.unsafePath(relativePath)
        }

        let parent = lexical.deletingLastPathComponent().resolvingSymlinksInPath()
        let resolvedRoot = projectRoot.resolvingSymlinksInPath()
        guard parent.path == resolvedRoot.path ||
                parent.path.hasPrefix(resolvedRoot.path + "/") else {
            throw RecompositionError.unsafePath(relativePath)
        }
        if !allowMissingLeaf {
            if (try? lexical.resourceValues(forKeys: [.isSymbolicLinkKey]))?
                .isSymbolicLink == true {
                throw RecompositionError.unsafePath(relativePath)
            }
            let resolved = lexical.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(resolvedRoot.path + "/") else {
                throw RecompositionError.unsafePath(relativePath)
            }
        }
        return lexical
    }
}

struct SwiftPackageTargetMembership: Sendable {
    let target: String
    let role: SourceRole
    let sourceRoots: [String]
    let excludedRoots: [String]

    func contains(_ path: String) -> Bool {
        sourceRoots.contains { Self.contains(path, root: $0) } &&
            !excludedRoots.contains { Self.contains(path, root: $0) }
    }

    private static func contains(_ path: String, root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }
}

enum SwiftPackageTopologyLoader {
    static func load(projectRoot: URL) -> [SwiftPackageTargetMembership] {
        let manifestURL = projectRoot.appendingPathComponent("Package.swift")
        guard let source = try? String(contentsOf: manifestURL, encoding: .utf8) else {
            return []
        }
        let collector = SwiftPackageTargetCollector(viewMode: .sourceAccurate)
        collector.walk(Parser.parse(source: source))
        return collector.targets
    }
}

private final class SwiftPackageTargetCollector: SyntaxVisitor {
    var targets: [SwiftPackageTargetMembership] = []

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard Self.isDirectPackageTargetsEntry(node),
              let member = node.calledExpression.as(MemberAccessExprSyntax.self) else {
            return .visitChildren
        }
        let kind = member.declName.baseName.text
        let role: SourceRole
        switch kind {
        case "target", "executableTarget", "macro":
            role = .production
        case "testTarget":
            role = .test
        default:
            return .visitChildren
        }

        var name: String?
        var configuredPath: String?
        var sources: [String]?
        var excludes: [String] = []
        for argument in node.arguments {
            switch argument.label?.text {
            case "name":
                name = Self.stringLiteral(argument.expression)
            case "path":
                configuredPath = Self.stringLiteral(argument.expression)
            case "sources":
                sources = Self.stringArray(argument.expression)
            case "exclude":
                excludes = Self.stringArray(argument.expression) ?? []
            default:
                continue
            }
        }
        guard let name,
              let root = Self.normalizedRelativePath(
                  configuredPath ?? (role == .test ? "Tests/\(name)" : "Sources/\(name)")
              ) else {
            return .visitChildren
        }
        let sourceRoots: [String]
        if let sources {
            sourceRoots = sources.compactMap {
                Self.normalizedRelativePath(root + "/" + $0)
            }
            guard sourceRoots.count == sources.count else {
                return .visitChildren
            }
        } else {
            sourceRoots = [root]
        }
        let excludedRoots = excludes.compactMap {
            Self.normalizedRelativePath(root + "/" + $0)
        }
        guard excludedRoots.count == excludes.count else {
            return .visitChildren
        }
        targets.append(
            SwiftPackageTargetMembership(
                target: name,
                role: role,
                sourceRoots: sourceRoots,
                excludedRoots: excludedRoots
            )
        )
        return .skipChildren
    }

    private static func isDirectPackageTargetsEntry(
        _ node: FunctionCallExprSyntax
    ) -> Bool {
        var cursor = Syntax(node).parent
        var crossedArray = false
        while let current = cursor {
            if current.is(ArrayExprSyntax.self) {
                crossedArray = true
            }
            if crossedArray, let labeled = current.as(LabeledExprSyntax.self) {
                return labeled.label?.text == "targets"
            }
            if current.is(FunctionCallExprSyntax.self) {
                return false
            }
            cursor = current.parent
        }
        return false
    }

    private static func stringLiteral(_ expression: ExprSyntax) -> String? {
        guard let literal = expression.as(StringLiteralExprSyntax.self),
              literal.segments.count == 1,
              let segment = literal.segments.first?.as(StringSegmentSyntax.self) else {
            return nil
        }
        return segment.content.text
    }

    private static func stringArray(_ expression: ExprSyntax) -> [String]? {
        guard let array = expression.as(ArrayExprSyntax.self) else { return nil }
        var values: [String] = []
        for element in array.elements {
            guard let value = stringLiteral(element.expression) else { return nil }
            values.append(value)
        }
        return values
    }

    private static func normalizedRelativePath(_ path: String) -> String? {
        guard !path.hasPrefix("/") else { return nil }
        var components: [String] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            guard component != ".." else { return nil }
            components.append(String(component))
        }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }
}
