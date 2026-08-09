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
        let schemas = Set(manifests.map(\.schema))
        guard schemas.count == 1, let schema = schemas.first else {
            throw EvidenceProductionError.invalidSpec(
                "compiler evidence manifests must use the same schema; mixed schema-2/schema-3 merges are not allowed"
            )
        }
        guard CompilerEvidenceManifest.supportedSchemaVersions.contains(schema) else {
            throw EvidenceProductionError.unsupportedSchema(schema)
        }
        var invocationsById: [String: CompilerInvocationEvidence] = [:]
        var invocationIdsByRule: [String: Set<String>] = [:]
        var findings: [CompilerDiagnosticEvidence] = []
        for manifest in manifests {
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
            schema: schema,
            producer: "strictswift-evidence-merge/\(schema)",
            invocations: invocationsById.values.sorted { $0.id < $1.id },
            coverage: coverage,
            findings: findings
        )
    }

    /// Creates a self-contained compiler evidence bundle without converting
    /// resolved-call authority into a synthetic compiler invocation.
    public static func bundleCompiler(
        manifests: [CompilerEvidenceManifest],
        resolvedCallArtifacts: [CompilerResolvedCallArtifact]
    ) throws -> CompilerEvidenceBundle {
        let componentCount = manifests.count + resolvedCallArtifacts.count
        guard !resolvedCallArtifacts.isEmpty,
              (2...CompilerEvidenceBundle.maximumComponentCount).contains(componentCount) else {
            throw EvidenceProductionError.invalidSpec(
                "compiler evidence bundles require " +
                    "2...\(CompilerEvidenceBundle.maximumComponentCount) components, " +
                    "including a resolved-call artifact"
            )
        }
        for manifest in manifests {
            guard CompilerEvidenceManifest.supportedSchemaVersions.contains(manifest.schema) else {
                throw EvidenceProductionError.unsupportedSchema(manifest.schema)
            }
            guard manifest.format == CompilerEvidenceManifest.formatIdentifier else {
                throw EvidenceProductionError.invalidFormat(manifest.format)
            }
        }
        for artifact in resolvedCallArtifacts {
            guard [2, CompilerResolvedCallArtifact.currentSchemaVersion].contains(artifact.schema) else {
                throw EvidenceProductionError.unsupportedSchema(artifact.schema)
            }
            guard artifact.format == CompilerResolvedCallArtifact.formatIdentifier else {
                throw EvidenceProductionError.invalidFormat(artifact.format)
            }
        }

        let sortedManifests = try sortedUniqueComponents(manifests)
        let sortedArtifacts = try sortedUniqueComponents(resolvedCallArtifacts)
        let manifestHashes = try sortedManifests.map { try canonicalDigest($0) }
        let artifactHashes = try sortedArtifacts.map { try canonicalDigest($0) }
        let componentHashes = manifestHashes + artifactHashes
        guard Set(componentHashes).count == componentCount else {
            throw EvidenceProductionError.invalidSpec(
                "compiler evidence bundle components must be unique"
            )
        }
        return CompilerEvidenceBundle(
            producer: "swiftassist-evidence-merge/1",
            manifests: sortedManifests,
            resolvedCallArtifacts: sortedArtifacts
        )
    }

    public static func mergeCompilerOwnership(
        _ manifests: [CompilerOwnershipEvidenceManifest]
    ) throws -> CompilerOwnershipEvidenceManifest {
        guard !manifests.isEmpty else {
            throw EvidenceProductionError.invalidSpec(
                "at least one compiler-ownership evidence manifest is required"
            )
        }
        var invocationsByID: [String: CompilerOwnershipInvocation] = [:]
        var coverageByInvocationID: [String: CompilerOwnershipInvocationCoverage] = [:]
        var facts: [CompilerOwnershipFact] = []
        for manifest in manifests {
            guard manifest.schema == CompilerOwnershipEvidenceManifest.currentSchemaVersion else {
                throw EvidenceProductionError.unsupportedSchema(manifest.schema)
            }
            guard manifest.format == CompilerOwnershipEvidenceManifest.formatIdentifier else {
                throw EvidenceProductionError.invalidFormat(manifest.format)
            }
            for invocation in manifest.invocations {
                guard invocationsByID[invocation.id] == nil else {
                    throw EvidenceProductionError.invalidSpec(
                        "duplicate compiler-ownership invocation ID '\(invocation.id)'"
                    )
                }
                invocationsByID[invocation.id] = invocation
            }
            for coverage in manifest.coverage {
                guard coverageByInvocationID[coverage.invocationId] == nil else {
                    throw EvidenceProductionError.invalidSpec(
                        "duplicate compiler-ownership coverage for invocation '\(coverage.invocationId)'"
                    )
                }
                coverageByInvocationID[coverage.invocationId] = coverage
            }
            facts.append(contentsOf: manifest.facts)
        }
        var seenFacts: Set<String> = []
        facts = facts.sorted(by: compilerOwnershipFactOrder).filter { fact in
            seenFacts.insert(canonicalKey(fact)).inserted
        }
        return CompilerOwnershipEvidenceManifest(
            producer: "swiftassist-evidence-merge/1",
            invocations: invocationsByID.values.sorted { $0.id < $1.id },
            coverage: coverageByInvocationID.values.sorted { $0.invocationId < $1.invocationId },
            facts: facts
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
        return findings.sorted(by: CompilerDiagnosticEvidence.canonicalOrder).filter { finding in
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

    private static func compilerOwnershipFactOrder(
        _ lhs: CompilerOwnershipFact,
        _ rhs: CompilerOwnershipFact
    ) -> Bool {
        if lhs.invocationId != rhs.invocationId { return lhs.invocationId < rhs.invocationId }
        if lhs.functionIdentity != rhs.functionIdentity {
            return lhs.functionIdentity < rhs.functionIdentity
        }
        if lhs.factKind != rhs.factKind { return lhs.factKind.rawValue < rhs.factKind.rawValue }
        if lhs.siteIdentity != rhs.siteIdentity { return lhs.siteIdentity < rhs.siteIdentity }
        if lhs.file != rhs.file { return (lhs.file ?? "") < (rhs.file ?? "") }
        if lhs.line != rhs.line { return (lhs.line ?? 0) < (rhs.line ?? 0) }
        return (lhs.column ?? 0) < (rhs.column ?? 0)
    }

    private static func canonicalKey<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }

    private static func sortedUniqueComponents<T: Encodable>(_ values: [T]) throws -> [T] {
        let keyed = try values.map { value in
            (digest: try canonicalDigest(value), value: value)
        }.sorted { $0.digest < $1.digest }
        guard Set(keyed.map(\.digest)).count == keyed.count else {
            throw EvidenceProductionError.invalidSpec(
                "compiler evidence bundle components must be unique"
            )
        }
        return keyed.map(\.value)
    }

    private static func canonicalDigest<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256Digest.hexDigest(try encoder.encode(value))
    }
}
