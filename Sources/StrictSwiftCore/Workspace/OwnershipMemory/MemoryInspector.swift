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
    public let limitation: String?
}

public struct MemoryInspectionPolicyScope: Codable, Sendable {
    public let hotPaths: [MemoryHotPathPolicy]
    public let lifecycles: [MemoryLifecyclePolicy]
    public let uniqueResources: [MemoryUniqueResourcePolicy]
    public let caches: [MemoryCachePolicy]

    public init(subject: String, policy: MemoryPolicy?) {
        hotPaths = policy?.hotPaths.filter {
            $0.symbols.contains { Self.matches(subject, value: $0) }
        } ?? []
        lifecycles = policy?.lifecycles.filter {
            Self.matches(subject, value: $0.owner) || Self.matches(subject, value: $0.member)
        } ?? []
        uniqueResources = policy?.uniqueResources.filter {
            Self.matches(subject, value: $0.type)
        } ?? []
        caches = policy?.caches.filter {
            Self.matches(subject, value: $0.symbol)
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
    public let runtime: RuntimeMemoryInspectionSummary
    public let policyScope: MemoryInspectionPolicyScope
    public let performanceClaim: String

    public init(
        subject: String,
        ownership: OwnershipMemoryInspectionPacket,
        compiled: CompilerOwnershipInspectionSummary,
        runtime: RuntimeMemoryInspectionSummary,
        policyScope: MemoryInspectionPolicyScope
    ) {
        schemaVersion = 1
        format = "swiftassist-memory-inspection"
        self.subject = subject
        self.ownership = ownership
        self.compiled = compiled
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
                sha256: $0.sourceSHA256
            )
        }
        let ownership = try OwnershipMemoryInspector().inspect(
            subject: subject,
            kind: .retention,
            in: ownershipSnapshot,
            maximumItems: maximumItems,
            maximumDepth: maximumDepth,
            policy: policyReference
        )
        let compiled = compilerSummary(
            subject: subject,
            node: ownership.matchedNode,
            store: compilerOwnership,
            maximumItems: maximumItems
        )
        let runtime = runtimeSummary(store: runtimeMemory, maximumItems: maximumItems)
        return MemoryInspectionPacket(
            subject: subject,
            ownership: ownership,
            compiled: compiled,
            runtime: runtime,
            policyScope: MemoryInspectionPolicyScope(subject: subject, policy: policy?.policy)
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
                limitation: "No runtime-memory evidence was supplied."
            )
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
            limitation: "Runtime observations apply only to the recorded build, fixture, environment, and scenario."
        )
    }
}
