import Foundation

/// Advisory project finding for inferred physical source fragmentation.
public final class FileFragmentationRule: Rule {
    public let id = "file-fragmentation"
    public let name = "File Fragmentation"
    public let description =
        "Reports cohesive source families whose physical split increases navigation cost"
    public let category: RuleCategory = .architecture
    public let defaultSeverity: DiagnosticSeverity = .warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(
        _ sourceFile: SourceFile,
        in context: AnalysisContext
    ) async -> [Violation] {
        guard sourceFile.url == context.canonicalSourceFile?.url,
              let plan = context.recompositionPlan() else {
            return []
        }
        let explicitIDs = Set(context.configuration.recomposition.families.map(\.id))
        return plan.families.compactMap { family in
            guard !explicitIDs.contains(family.id),
                  family.assessment == .automatic || family.assessment == .review else {
                return nil
            }
            return Self.violation(
                for: family,
                ruleID: id,
                severity: defaultSeverity,
                evidence: .advisory,
                gateable: false,
                projectRoot: context.projectRoot
            )
        }
    }

    static func violation(
        for family: RecompositionFamily,
        ruleID: String,
        severity: DiagnosticSeverity,
        evidence: EvidenceTier,
        gateable: Bool,
        projectRoot: URL
    ) -> Violation {
        let destination = projectRoot.appendingPathComponent(family.destination)
        let related = family.members
            .filter { $0.path != family.destination }
            .map {
                Location(
                    file: projectRoot.appendingPathComponent($0.path),
                    line: max(1, $0.ranges.first?.startLine ?? 1),
                    column: 1
                )
            }
        let treatment: String
        switch family.assessment {
        case .automatic: treatment = "mechanically eligible"
        case .review: treatment = "requires a cohesion review"
        case .protected: treatment = "is protected from mechanical recomposition"
        case .blocked: treatment = "is blocked by a mechanical safety gate"
        }
        return Violation(
            ruleId: ruleID,
            category: .architecture,
            severity: severity,
            message: "'\(family.owner)' spans \(family.members.count) files and \(treatment); recomposition would reduce traversal by \(family.metrics.traversalReduction) files.",
            location: Location(file: destination, line: 1, column: 1),
            relatedLocations: related,
            suggestedFixes: [
                "Inspect with 'strictswift recompose plan' and 'strictswift recompose explain \(family.id)'.",
            ],
            evidence: evidence,
            provenance: .projectGraph,
            gateable: gateable,
            matchedConstruct: family.owner,
            supportingContext: [
                "familyID": family.id,
                "assessment": family.assessment.rawValue,
                "destination": family.destination,
                "memberCount": String(family.members.count),
                "topologyProvenance": family.topologyProvenance.rawValue,
                "traversalReduction": String(family.metrics.traversalReduction),
            ],
            recomposition: family.decisionPacket,
            stableIdentityKey: family.id,
            sourceRole: family.sourceRole,
            targetName: family.target
        )
    }
}

/// Deterministic drift gate only for project-authored `enforce` families.
public final class FileFamilyDriftRule: Rule {
    public let id = "file-family-drift"
    public let name = "File Family Drift"
    public let description =
        "Enforces explicitly configured source-family layout without inferring architecture"
    public let category: RuleCategory = .architecture
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = true

    public init() {}

    public func analyze(
        _ sourceFile: SourceFile,
        in context: AnalysisContext
    ) async -> [Violation] {
        guard sourceFile.url == context.canonicalSourceFile?.url,
              let plan = context.recompositionPlan() else {
            return []
        }
        let enforcedIDs = Set(
            context.configuration.recomposition.families
                .filter { $0.policy == .enforce }
                .map(\.id)
        )
        return plan.families.compactMap { family in
            guard enforcedIDs.contains(family.id),
                  family.members.count > 1 else {
                return nil
            }
            return FileFragmentationRule.violation(
                for: family,
                ruleID: id,
                severity: defaultSeverity,
                evidence: .deterministic,
                gateable: true,
                projectRoot: context.projectRoot
            )
        }
    }
}
