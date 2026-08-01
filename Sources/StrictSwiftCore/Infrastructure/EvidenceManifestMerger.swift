import Foundation

/// Deterministically combines independently generated evidence without
/// weakening target/invocation identity or completeness attestations.
public enum EvidenceManifestMerger {
    public static func mergeProject(
        _ manifests: [ProjectEvidenceManifest]
    ) throws -> ProjectEvidenceManifest {
        guard !manifests.isEmpty else {
            throw EvidenceProductionError.invalidSpec("at least one project evidence manifest is required")
        }
        var targetsById: [String: ProjectTargetEvidence] = [:]
        var targetIdsByRule: [String: Set<String>] = [:]
        var findings: [ProjectDiagnosticEvidence] = []
        for manifest in manifests {
            guard manifest.schema == ProjectEvidenceManifest.currentSchemaVersion else {
                throw EvidenceProductionError.unsupportedSchema(manifest.schema)
            }
            guard manifest.format == ProjectEvidenceManifest.formatIdentifier else {
                throw EvidenceProductionError.invalidFormat(manifest.format)
            }
            for target in manifest.targets {
                guard targetsById[target.id] == nil else {
                    throw EvidenceProductionError.invalidSpec(
                        "duplicate project evidence target ID '\(target.id)'"
                    )
                }
                targetsById[target.id] = target
            }
            for coverage in manifest.coverage {
                targetIdsByRule[coverage.ruleId, default: []].formUnion(coverage.targetIds)
            }
            findings.append(contentsOf: manifest.findings)
        }
        let coverage = targetIdsByRule.keys.sorted().map {
            ProjectRuleCoverage(ruleId: $0, targetIds: targetIdsByRule[$0, default: []].sorted())
        }
        findings = deduplicatedProjectFindings(findings)
        return ProjectEvidenceManifest(
            producer: "strictswift-evidence-merge/2",
            targets: targetsById.values.sorted { $0.id < $1.id },
            coverage: coverage,
            findings: findings
        )
    }

    public static func mergeCompiler(
        _ manifests: [CompilerEvidenceManifest]
    ) throws -> CompilerEvidenceManifest {
        guard !manifests.isEmpty else {
            throw EvidenceProductionError.invalidSpec("at least one compiler evidence manifest is required")
        }
        var invocationsById: [String: CompilerInvocationEvidence] = [:]
        var invocationIdsByRule: [String: Set<String>] = [:]
        var findings: [CompilerDiagnosticEvidence] = []
        for manifest in manifests {
            guard manifest.schema == CompilerEvidenceManifest.currentSchemaVersion else {
                throw EvidenceProductionError.unsupportedSchema(manifest.schema)
            }
            guard manifest.format == CompilerEvidenceManifest.formatIdentifier else {
                throw EvidenceProductionError.invalidFormat(manifest.format)
            }
            for invocation in manifest.invocations {
                guard invocationsById[invocation.id] == nil else {
                    throw EvidenceProductionError.invalidSpec(
                        "duplicate compiler evidence invocation ID '\(invocation.id)'"
                    )
                }
                invocationsById[invocation.id] = invocation
            }
            for coverage in manifest.coverage {
                invocationIdsByRule[coverage.ruleId, default: []].formUnion(coverage.invocationIds)
            }
            findings.append(contentsOf: manifest.findings)
        }
        let coverage = invocationIdsByRule.keys.sorted().map {
            CompilerRuleCoverage(
                ruleId: $0,
                invocationIds: invocationIdsByRule[$0, default: []].sorted()
            )
        }
        findings = deduplicatedCompilerFindings(findings)
        return CompilerEvidenceManifest(
            producer: "strictswift-evidence-merge/2",
            invocations: invocationsById.values.sorted { $0.id < $1.id },
            coverage: coverage,
            findings: findings
        )
    }

    private static func deduplicatedProjectFindings(
        _ findings: [ProjectDiagnosticEvidence]
    ) -> [ProjectDiagnosticEvidence] {
        var seen: Set<String> = []
        return findings.sorted(by: projectOrder).filter { finding in
            seen.insert(canonicalKey(finding)).inserted
        }
    }

    private static func deduplicatedCompilerFindings(
        _ findings: [CompilerDiagnosticEvidence]
    ) -> [CompilerDiagnosticEvidence] {
        var seen: Set<String> = []
        return findings.sorted(by: compilerOrder).filter { finding in
            seen.insert(canonicalKey(finding)).inserted
        }
    }

    private static func projectOrder(
        _ lhs: ProjectDiagnosticEvidence,
        _ rhs: ProjectDiagnosticEvidence
    ) -> Bool {
        if lhs.file != rhs.file { return lhs.file < rhs.file }
        if lhs.line != rhs.line { return lhs.line < rhs.line }
        if lhs.column != rhs.column { return lhs.column < rhs.column }
        if lhs.ruleId != rhs.ruleId { return lhs.ruleId < rhs.ruleId }
        if lhs.targetId != rhs.targetId { return lhs.targetId < rhs.targetId }
        if lhs.checkIdentifier != rhs.checkIdentifier {
            return lhs.checkIdentifier < rhs.checkIdentifier
        }
        if lhs.message != rhs.message { return lhs.message < rhs.message }
        return canonicalKey(lhs) < canonicalKey(rhs)
    }

    private static func compilerOrder(
        _ lhs: CompilerDiagnosticEvidence,
        _ rhs: CompilerDiagnosticEvidence
    ) -> Bool {
        if lhs.file != rhs.file { return lhs.file < rhs.file }
        if lhs.line != rhs.line { return lhs.line < rhs.line }
        if lhs.column != rhs.column { return lhs.column < rhs.column }
        if lhs.ruleId != rhs.ruleId { return lhs.ruleId < rhs.ruleId }
        if lhs.invocationId != rhs.invocationId { return lhs.invocationId < rhs.invocationId }
        if lhs.diagnosticId != rhs.diagnosticId {
            return (lhs.diagnosticId ?? "") < (rhs.diagnosticId ?? "")
        }
        if lhs.message != rhs.message { return lhs.message < rhs.message }
        return canonicalKey(lhs) < canonicalKey(rhs)
    }

    private static func canonicalKey<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }
}
