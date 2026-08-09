import Foundation

public struct CompilerOwnershipInspectionSummary: Codable, Sendable {
    public let supplied: Bool
    public let manifestSHA256: String?
    public let coverage: OwnershipEvidenceCompleteness
    public let matchedFunctionIdentities: [String]
    public let factCounts: [String: Int]
    public let facts: [CompilerOwnershipFact]
    public let limitation: String?
}

public struct CompilerOwnershipSignatureJoin: Codable, Sendable {
    public let signatureID: String
    public let matchedFunctionIdentities: [String]
    public let factCounts: [String: Int]
    public let evidence: OwnershipSignatureEvidence
}

public struct RuntimeMemoryMetricObservation: Codable, Hashable, Sendable {
    public let id: String
    public let unit: String
    public let sampleCount: Int
    public let statistic: RuntimeMemoryStatistic
    public let value: Double
    public let signpostInterval: String?
}

public struct RuntimeMemoryInspectionSummary: Codable, Sendable {
    public let supplied: Bool
    public let manifestSHA256: String?
    public let scenario: RuntimeMemoryScenarioIdentity?
    public let metrics: [RuntimeMemoryMetricObservation]
    public let outcome: RuntimeMemoryOutcome?
    public let retainedRoots: [RuntimeRetainedRootObservation]
    public let linkedRetainedRoots: [RuntimeRetainedRootObservation]
    public let unlinkedRetainedRootCount: Int
    public let limitation: String?
}

public struct MemoryInspectionPolicyScope: Codable, Sendable {
    public let hotPaths: [MemoryHotPathPolicy]
    public let lifecycles: [MemoryLifecyclePolicy]
    public let uniqueResources: [MemoryUniqueResourcePolicy]
    public let caches: [MemoryCachePolicy]
    public let ownershipContracts: [NormalizedOwnershipContract]
    public let ownershipZones: [OwnershipZone]

    public init(subject: String, subjectPath: String?, policy: LoadedMemoryPolicy?) {
        let sourcePolicy = policy?.policy
        hotPaths = sourcePolicy?.hotPaths.filter {
            $0.symbols.contains { Self.matches(subject, value: $0) }
        } ?? []
        lifecycles = sourcePolicy?.lifecycles.filter {
            Self.matches(subject, value: $0.owner) || Self.matches(subject, value: $0.member)
        } ?? []
        uniqueResources = sourcePolicy?.uniqueResources.filter {
            Self.matches(subject, value: $0.type)
        } ?? []
        caches = sourcePolicy?.caches.filter {
            Self.matches(subject, value: $0.symbol)
        } ?? []
        ownershipContracts = policy?.normalizedPolicy.contractRegistry.contracts.filter {
            Self.matches(subject, value: $0.subject.qualifiedSymbol)
        } ?? []
        ownershipZones = subjectPath.map {
            policy?.normalizedPolicy.contractRegistry.zones(containingRepositoryRelativePath: $0) ?? []
        } ?? []
    }

    private static func matches(_ subject: String, value: String) -> Bool {
        value == subject || value.hasSuffix("." + subject) || subject.hasSuffix("." + value)
    }
}

public struct MemoryInspectionPacket: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let subject: String
    public let ownership: OwnershipMemoryInspectionPacket
    public let compiled: CompilerOwnershipInspectionSummary
    public let compilerSignatureJoin: CompilerOwnershipSignatureJoin?
    public let runtime: RuntimeMemoryInspectionSummary
    public let policyScope: MemoryInspectionPolicyScope
    public let performanceClaim: String

    public init(
        subject: String,
        ownership: OwnershipMemoryInspectionPacket,
        compiled: CompilerOwnershipInspectionSummary,
        compilerSignatureJoin: CompilerOwnershipSignatureJoin?,
        runtime: RuntimeMemoryInspectionSummary,
        policyScope: MemoryInspectionPolicyScope
    ) {
        schemaVersion = 2
        format = "swiftassist-memory-inspection"
        self.subject = subject
        self.ownership = ownership
        self.compiled = compiled
        self.compilerSignatureJoin = compilerSignatureJoin
        self.runtime = runtime
        self.policyScope = policyScope
        performanceClaim = "No performance benefit is established by an unpaired inspection. Use matched review evidence and explicit repository budgets."
    }
}

public struct MemoryInspector: Sendable {
    public init() {}

    public func inspect(
        subject: String,
        ownershipSnapshot: OwnershipMemorySnapshot,
        compilerOwnership: CompilerOwnershipEvidenceStore?,
        runtimeMemory: RuntimeMemoryEvidenceStore?,
        policy: LoadedMemoryPolicy?,
        maximumItems: Int = 20,
        maximumDepth: Int = 12
    ) throws -> MemoryInspectionPacket {
        let policyReference = policy.map {
            OwnershipMemoryPolicyReference(
                path: $0.sourceURL.lastPathComponent,
                sha256: $0.sourceSHA256,
                normalizedSHA256: $0.normalizedSHA256,
                schemaVersion: $0.sourceSchemaVersion
            )
        }
        let ownership = try OwnershipMemoryInspector().inspect(
            subject: subject,
            kind: .retention,
            in: ownershipSnapshot,
            maximumItems: maximumItems,
            maximumDepth: maximumDepth,
            policy: policyReference,
            includeSignature: true
        )
        let compiled = compilerSummary(
            subject: subject,
            node: ownership.matchedNode,
            store: compilerOwnership,
            maximumItems: maximumItems
        )
        let runtime = runtimeSummary(
            store: runtimeMemory,
            ownership: ownership,
            maximumItems: maximumItems
        )
        return MemoryInspectionPacket(
            subject: subject,
            ownership: ownership,
            compiled: compiled,
            compilerSignatureJoin: compilerSignatureJoin(
                signature: ownership.signature,
                summary: compiled,
                store: compilerOwnership
            ),
            runtime: runtime,
            policyScope: MemoryInspectionPolicyScope(
                subject: subject,
                subjectPath: ownership.matchedNode.identity.path,
                policy: policy
            )
        )
    }

    private func compilerSignatureJoin(
        signature: OwnershipSignature?,
        summary: CompilerOwnershipInspectionSummary,
        store: CompilerOwnershipEvidenceStore?
    ) -> CompilerOwnershipSignatureJoin? {
        guard let signature, let store, !summary.matchedFunctionIdentities.isEmpty else {
            return nil
        }
        return CompilerOwnershipSignatureJoin(
            signatureID: signature.id,
            matchedFunctionIdentities: summary.matchedFunctionIdentities,
            factCounts: summary.factCounts,
            evidence: OwnershipSignatureEvidence(
                provenance: .compilerOwnership,
                identityCompleteness: summary.coverage,
                effectCompleteness: summary.coverage,
                supportingArtifactSHA256: [store.manifestSHA256],
                limitation: "Compiler operations are exact for the recorded build; they do not establish execution frequency or source-level escape semantics."
            )
        )
    }

    private func compilerSummary(
        subject: String,
        node: OwnershipNode,
        store: CompilerOwnershipEvidenceStore?,
        maximumItems: Int
    ) -> CompilerOwnershipInspectionSummary {
        guard let store else {
            return CompilerOwnershipInspectionSummary(
                supplied: false,
                manifestSHA256: nil,
                coverage: .unavailable,
                matchedFunctionIdentities: [],
                factCounts: [:],
                facts: [],
                limitation: "No compiler-ownership evidence was supplied."
            )
        }
        let usr = node.identity.declarationUSR
        let coveredFunctions = store.manifest.coverage.flatMap(\.functions).filter { function in
            function.identity == subject || function.identity.hasSuffix("." + subject) ||
                function.declarationUSR == usr
        }
        let identities = Set(coveredFunctions.map(\.identity))
        let facts = store.manifest.facts.filter { identities.contains($0.functionIdentity) }
            .sorted {
                ($0.functionIdentity, $0.factKind.rawValue, $0.siteIdentity) <
                    ($1.functionIdentity, $1.factKind.rawValue, $1.siteIdentity)
            }
        let counts = Dictionary(grouping: facts, by: { $0.factKind.rawValue })
            .mapValues(\.count)
        return CompilerOwnershipInspectionSummary(
            supplied: true,
            manifestSHA256: store.manifestSHA256,
            coverage: coveredFunctions.isEmpty
                ? .unavailable
                : (store.availability == .available ? .exact : .partial),
            matchedFunctionIdentities: identities.sorted(),
            factCounts: counts,
            facts: Array(facts.prefix(maximumItems)),
            limitation: coveredFunctions.isEmpty
                ? "The supplied manifest does not map this subject to a covered compiler function."
                : "Compiler sites describe the exact recorded build; they are not runtime execution counts."
        )
    }

    private func runtimeSummary(
        store: RuntimeMemoryEvidenceStore?,
        ownership: OwnershipMemoryInspectionPacket,
        maximumItems: Int
    ) -> RuntimeMemoryInspectionSummary {
        guard let store else {
            return RuntimeMemoryInspectionSummary(
                supplied: false,
                manifestSHA256: nil,
                scenario: nil,
                metrics: [],
                outcome: nil,
                retainedRoots: [],
                linkedRetainedRoots: [],
                unlinkedRetainedRootCount: 0,
                limitation: "No runtime-memory evidence was supplied."
            )
        }
        let linkIdentities = Set(([ownership.matchedNode] + ownership.relatedNodes)
            .filter { $0.kind == .allocationSite || $0.id == ownership.matchedNode.id }
            .flatMap { node in
                [node.id, node.identity.value, node.identity.declarationUSR].compactMap { $0 }
            })
        let linked = store.manifest.retainedRoots.filter { root in
            root.allocationSiteIdentity.map(linkIdentities.contains) ?? false
        }
        return RuntimeMemoryInspectionSummary(
            supplied: true,
            manifestSHA256: store.manifestSHA256,
            scenario: store.manifest.scenario,
            metrics: store.manifest.metrics.prefix(maximumItems).map {
                RuntimeMemoryMetricObservation(
                    id: $0.id,
                    unit: $0.unit,
                    sampleCount: $0.samples.count,
                    statistic: $0.summary.statistic,
                    value: $0.summary.value,
                    signpostInterval: $0.signpostInterval
                )
            },
            outcome: store.manifest.outcome,
            retainedRoots: Array(store.manifest.retainedRoots.prefix(maximumItems)),
            linkedRetainedRoots: Array(linked.prefix(maximumItems)),
            unlinkedRetainedRootCount: store.manifest.retainedRoots.count - linked.count,
            limitation: "Runtime observations apply only to the recorded build, fixture, environment, and scenario."
        )
    }
}
