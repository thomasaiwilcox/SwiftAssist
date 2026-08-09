import Foundation

public enum ImpactCompleteness: String, Codable, Hashable, Sendable {
    case authoritative
    case conservative
    case notProvenComplete = "not-proven-complete"
    case unavailable
}

public struct ImpactGroup: Codable, Sendable {
    public let name: String
    public let count: Int
    public let completeness: ImpactCompleteness
    public let provenance: FindingProvenance
    public let items: [String]
}

public struct ImpactSkippedDimension: Codable, Sendable {
    public let dimension: String
    public let reason: String
}

public struct ImpactPacket: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let subject: String
    public let snapshotSHA256: String
    public let canonicalDeclaration: IndexedDeclaration?
    public let ambiguousDeclarations: [IndexedDeclaration]
    public let capabilities: [WorkspaceCapabilityStatus]
    public let groups: [ImpactGroup]
    public let skipped: [ImpactSkippedDimension]
    public let truncated: Bool
    public let continuationArtifact: String?
}

public struct ImpactAnalyzer: Sendable {
    public init() {}

    /// Builds an impact packet while preserving complete group counts.
    /// Nonpositive limits omit group items and mark nonempty groups as truncated.
    public func inspect(
        subject: String,
        in snapshot: WorkspaceSnapshot,
        maximumItemsPerGroup: Int = 20
    ) -> ImpactPacket {
        let itemLimit = max(0, maximumItemsPerGroup)
        let declarations = snapshot.index.declarations(matching: subject)
        let canonical = declarations.count == 1 ? declarations[0] : nil
        let references = snapshot.index.references(to: subject)
        let constructionSites = snapshot.index.constructionSites(of: subject)
        let conformers = snapshot.index.conformers(of: subject)
        let tests = snapshot.index.tests(relatedTo: subject)
        let switches = snapshot.index.switches.filter {
            $0.subject == subject || $0.caseLabels.contains(where: { $0.contains(subject) })
        }
        let representationCandidates = snapshot.index.declarations.filter {
            $0.name != subject && ($0.name.hasSuffix(subject) || $0.name.hasPrefix(subject))
        }

        let groups = [
            ImpactGroup(
                name: "references",
                count: references.count,
                completeness: .conservative,
                provenance: .syntax,
                items: references.prefix(itemLimit).map(Self.referenceSummary)
            ),
            ImpactGroup(
                name: "construction-sites",
                count: constructionSites.count,
                completeness: .notProvenComplete,
                provenance: .syntax,
                items: constructionSites.prefix(itemLimit).map(Self.referenceSummary)
            ),
            ImpactGroup(
                name: "conformers",
                count: conformers.count,
                completeness: .conservative,
                provenance: .syntax,
                items: conformers.prefix(itemLimit).map {
                    "\($0.typeName) — \($0.path):\($0.line)"
                }
            ),
            ImpactGroup(
                name: "switches",
                count: switches.count,
                completeness: .notProvenComplete,
                provenance: .syntax,
                items: switches.prefix(itemLimit).map {
                    "\($0.subject) — \($0.path):\($0.line) default=\($0.hasDefault)"
                }
            ),
            ImpactGroup(
                name: "related-tests",
                count: tests.count,
                completeness: .conservative,
                provenance: .syntax,
                items: tests.prefix(itemLimit).map(Self.declarationSummary)
            ),
            ImpactGroup(
                name: "representation-candidates",
                count: representationCandidates.count,
                completeness: .conservative,
                provenance: .syntax,
                items: representationCandidates.prefix(itemLimit).map(Self.declarationSummary)
            )
        ]
        let isTruncated = groups.contains { $0.count > $0.items.count }
        let skipped = snapshot.capabilities.compactMap { capability -> ImpactSkippedDimension? in
            guard capability.availability == .unavailable else { return nil }
            return ImpactSkippedDimension(
                dimension: capability.capability.rawValue,
                reason: capability.detail
            )
        }
        return ImpactPacket(
            schemaVersion: 1,
            format: "agent-impact",
            subject: subject,
            snapshotSHA256: snapshot.sourceSnapshotSHA256,
            canonicalDeclaration: canonical,
            ambiguousDeclarations: canonical == nil ? declarations : [],
            capabilities: snapshot.capabilities.sorted {
                $0.capability.rawValue < $1.capability.rawValue
            },
            groups: groups,
            skipped: skipped,
            truncated: isTruncated,
            continuationArtifact: nil
        )
    }

    private static func referenceSummary(_ reference: IndexedReference) -> String {
        "\(reference.expression) — \(reference.path):\(reference.line):\(reference.column)"
    }

    private static func declarationSummary(_ declaration: IndexedDeclaration) -> String {
        "\(declaration.qualifiedName) — \(declaration.path):\(declaration.line)"
    }
}
