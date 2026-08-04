import Foundation

/// Exact source-edge leads over the shared immutable ownership snapshot.
/// These rules deliberately remain advisory: the source graph does not prove
/// runtime roots, release paths, or product lifecycle intent.
public final class StoredTaskRetentionChainRule: Rule {
    public let id = "stored-task-retention-chain"
    public let name = "Stored Task Retention Chain"
    public let description = "Reports a closed static owner-to-stored-task-to-closure-to-owner retaining path"
    public let category = RuleCategory.memory
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        guard sourceFile.url == context.canonicalSourceFile?.url else { return [] }
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard configuration.enabled else { return [] }
        let snapshot = context.ownershipMemorySnapshot()
        return OwnershipLifecycleRuleSupport.cycleFindings(
            snapshot: snapshot,
            ruleID: id,
            severity: configuration.severity,
            requiredNodeKind: .task,
            message: { owner, path in
                "Static retaining path '\(OwnershipLifecycleRuleSupport.pathText(path))' closes on '\(owner.qualifiedName)'; runtime roots and task completion are unknown"
            },
            suggestion: "Declare the task owner, cancellation, clearing, result/error, replacement, and actor-inheritance policy before changing capture strength"
        )
    }
}

public final class TaskLifecycleUndeclaredRule: Rule {
    public let id = "task-lifecycle-undeclared"
    public let name = "Task Lifecycle Undeclared"
    public let description = "Reports stored task handles with no source-visible cancellation or clearing path"
    public let category = RuleCategory.memory
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        guard sourceFile.url == context.canonicalSourceFile?.url else { return [] }
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard configuration.enabled else { return [] }
        let snapshot = context.ownershipMemorySnapshot()
        return snapshot.nodes.filter { $0.kind == .task }.compactMap { task in
            let edges = snapshot.outgoingEdges(from: task.id)
            guard !edges.contains(where: {
                $0.kind == .taskCancelledBy || $0.kind == .taskClearedBy
            }) else { return nil }
            return ViolationBuilder(ruleId: id, category: .memory, location: task.location)
                .message("Stored task '\(task.qualifiedName)' has no source-visible cancellation or clearing path; result consumption and intended lifetime are also unproven")
                .suggestFix("Declare its lifecycle contract; cancellation is not assumed to be required")
                .severity(configuration.severity)
                .addContext(key: "task", value: task.qualifiedName)
                .addContext(key: "lifecycle_completeness", value: "unavailable")
                .stableIdentityKey(task.identity.value)
                .build()
        }
    }
}

public final class SubscriptionOwnerCycleRule: Rule {
    public let id = "subscription-owner-cycle"
    public let name = "Subscription Owner Cycle"
    public let description = "Reports a closed static owner-to-subscription-to-callback-to-owner retaining path"
    public let category = RuleCategory.memory
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        guard sourceFile.url == context.canonicalSourceFile?.url else { return [] }
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard configuration.enabled else { return [] }
        return OwnershipLifecycleRuleSupport.cycleFindings(
            snapshot: context.ownershipMemorySnapshot(),
            ruleID: id,
            severity: configuration.severity,
            requiredNodeKind: .subscription,
            message: { owner, path in
                "Static subscription retention path '\(OwnershipLifecycleRuleSupport.pathText(path))' closes on '\(owner.qualifiedName)'; framework roots and cancellation remain incomplete"
            },
            suggestion: "Review the subscription owner, cancellation/clearing lifecycle, and capture choice"
        )
    }
}

public final class StoredClosureOwnerCycleRule: Rule {
    public let id = "stored-closure-owner-cycle"
    public let name = "Stored Closure Owner Cycle"
    public let description = "Reports a closed static owner-to-stored-closure-to-owner retaining path"
    public let category = RuleCategory.memory
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        guard sourceFile.url == context.canonicalSourceFile?.url else { return [] }
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard configuration.enabled else { return [] }
        return OwnershipLifecycleRuleSupport.cycleFindings(
            snapshot: context.ownershipMemorySnapshot(),
            ruleID: id,
            severity: configuration.severity,
            requiredNodeKind: .closureContext,
            excludingNodeKinds: [.task, .subscription],
            message: { owner, path in
                "Static stored-closure retention path '\(OwnershipLifecycleRuleSupport.pathText(path))' closes on '\(owner.qualifiedName)'; a runtime leak is not established"
            },
            suggestion: "Review storage lifetime and choose capture or explicit clearing from the declared owner relationship"
        )
    }
}

public final class UnownedLifetimeUnprovenRule: Rule {
    public let id = "unowned-lifetime-unproven"
    public let name = "Unowned Lifetime Unproven"
    public let description = "Reports unowned ownership edges for which source syntax cannot establish lifetime dominance"
    public let category = RuleCategory.memory
    public let defaultSeverity = DiagnosticSeverity.warning
    public let enabledByDefault = true

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        guard sourceFile.url == context.canonicalSourceFile?.url else { return [] }
        let configuration = context.configuration.configuration(for: id, sourceFile: sourceFile)
        guard configuration.enabled else { return [] }
        let snapshot = context.ownershipMemorySnapshot()
        let edges = snapshot.edges.filter {
            $0.kind == .unownedReference ||
                $0.kind == .unownedUnsafeReference ||
                $0.kind == .capturesUnowned
        }
        return edges.map { edge in
            let source = snapshot.node(id: edge.source)?.qualifiedName ?? edge.source
            return ViolationBuilder(ruleId: id, category: .memory, location: edge.location)
                .message("Unowned edge from '\(source)' is exact syntax, but owner lifetime dominance is not established")
                .suggestFix("Document or prove the owner lifetime; do not replace it mechanically with weak or strong ownership")
                .severity(configuration.severity)
                .addContext(key: "edge_kind", value: edge.kind.rawValue)
                .addContext(key: "lifetime_completeness", value: "unavailable")
                .stableIdentityKey(edge.id)
                .build()
        }
    }
}

private enum OwnershipLifecycleRuleSupport {
    static func cycleFindings(
        snapshot: OwnershipMemorySnapshot,
        ruleID: String,
        severity: DiagnosticSeverity,
        requiredNodeKind: OwnershipNodeKind,
        excludingNodeKinds: Set<OwnershipNodeKind> = [],
        message: (OwnershipNode, OwnershipRetentionPath) -> String,
        suggestion: String
    ) -> [Violation] {
        var seen = Set<String>()
        var findings: [Violation] = []
        for owner in snapshot.nodes where owner.kind == .nominalType || owner.kind == .actor {
            for path in snapshot.retentionPaths(from: owner.id) where path.closesCycle {
                let kinds = Set(path.nodes.map(\.kind))
                guard kinds.contains(requiredNodeKind), kinds.isDisjoint(with: excludingNodeKinds) else {
                    continue
                }
                let identity = path.edges.map(\.id).sorted().joined(separator: "|")
                guard seen.insert(identity).inserted else { continue }
                var builder = ViolationBuilder(
                    ruleId: ruleID,
                    category: .memory,
                    location: path.edges.first?.location ?? owner.location
                )
                    .message(message(owner, path))
                    .suggestFix(suggestion)
                    .severity(severity)
                    .addContext(key: "owner", value: owner.qualifiedName)
                    .addContext(key: "identity_completeness", value: path.edges.allSatisfy {
                        $0.identityCompleteness == .exact
                    } ? "exact" : "partial")
                    .addContext(key: "lifecycle_completeness", value: path.lifecycleCompleteness.rawValue)
                    .addContext(key: "runtime_root", value: "unknown")
                    .stableIdentityKey(SHA256Digest.hexDigest(identity))
                for edge in path.edges.dropFirst() {
                    builder = builder.addRelatedLocation(edge.location)
                }
                findings.append(builder.build())
            }
        }
        return findings
    }

    static func pathText(_ path: OwnershipRetentionPath) -> String {
        path.nodes.map(\.qualifiedName).joined(separator: " -> ")
    }
}
