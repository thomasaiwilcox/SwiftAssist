import Foundation

/// Deterministic policy meaning shared by schema-1 and schema-2 documents.
/// Source byte identity remains separately available on `LoadedMemoryPolicy`.
public struct NormalizedMemoryPolicy: Codable, Sendable {
    public let format: String
    public let strictMemorySafety: StrictMemorySafetyPolicy?
    public let hotPaths: [MemoryHotPathPolicy]
    public let lifecycles: [MemoryLifecyclePolicy]
    public let uniqueResources: [MemoryUniqueResourcePolicy]
    public let caches: [MemoryCachePolicy]
    public let runtimeBudgets: [RuntimeMemoryBudget]
    public let contractRegistry: OwnershipContractRegistry

    public init(
        format: String = MemoryPolicy.formatIdentifier,
        strictMemorySafety: StrictMemorySafetyPolicy?,
        hotPaths: [MemoryHotPathPolicy],
        lifecycles: [MemoryLifecyclePolicy],
        uniqueResources: [MemoryUniqueResourcePolicy],
        caches: [MemoryCachePolicy],
        runtimeBudgets: [RuntimeMemoryBudget],
        contractRegistry: OwnershipContractRegistry
    ) {
        self.format = format
        self.strictMemorySafety = strictMemorySafety
        self.hotPaths = hotPaths
        self.lifecycles = lifecycles
        self.uniqueResources = uniqueResources
        self.caches = caches
        self.runtimeBudgets = runtimeBudgets
        self.contractRegistry = contractRegistry
    }
}

enum MemoryPolicyNormalizer {
    static func normalize(_ policy: MemoryPolicy) throws -> NormalizedMemoryPolicy {
        let strictMemorySafety = policy.strictMemorySafety.map { value in
            StrictMemorySafetyPolicy(
                requiredTargets: value.requiredTargets.sorted(),
                permittedUnsafeBoundaries: value.permittedUnsafeBoundaries.sorted {
                    $0.id < $1.id
                }
            )
        }
        let hotPaths = policy.hotPaths.map { value in
            MemoryHotPathPolicy(
                id: value.id,
                symbols: value.symbols.sorted(),
                requireCompilerOwnershipEvidenceOnChange: value.requireCompilerOwnershipEvidenceOnChange,
                compilerBudgets: value.compilerBudgets,
                runtimeScenarios: value.runtimeScenarios.sorted()
            )
        }.sorted { $0.id < $1.id }
        let lifecycles = policy.lifecycles.map { value in
            MemoryLifecyclePolicy(
                id: value.id,
                owner: value.owner,
                member: value.member,
                kind: value.kind,
                cancellation: value.cancellation.sorted(),
                clearing: value.clearing.sorted(),
                resultConsumer: value.resultConsumer,
                errorConsumer: value.errorConsumer,
                replacementPolicy: value.replacementPolicy
            )
        }.sorted { $0.id < $1.id }
        let resources = policy.uniqueResources.map { value in
            MemoryUniqueResourcePolicy(
                type: value.type,
                terminalOperations: value.terminalOperations.sorted(),
                destructionFallback: value.destructionFallback,
                transferable: value.transferable
            )
        }.sorted { $0.type < $1.type }
        let caches = policy.caches.sorted { $0.symbol < $1.symbol }
        let budgets = policy.runtimeBudgets.sorted {
            ($0.scenario, $0.metric) < ($1.scenario, $1.metric)
        }
        let registry = try normalizeRegistry(
            declarations: policy.ownershipContracts,
            zones: policy.ownershipZones,
            lifecycles: lifecycles,
            resources: resources,
            caches: caches,
            unsafeBoundaries: strictMemorySafety?.permittedUnsafeBoundaries ?? []
        )
        return NormalizedMemoryPolicy(
            strictMemorySafety: strictMemorySafety,
            hotPaths: hotPaths,
            lifecycles: lifecycles,
            uniqueResources: resources,
            caches: caches,
            runtimeBudgets: budgets,
            contractRegistry: registry
        )
    }

    private static func normalizeRegistry(
        declarations: [OwnershipContractDeclaration],
        zones: [OwnershipZone],
        lifecycles: [MemoryLifecyclePolicy],
        resources: [MemoryUniqueResourcePolicy],
        caches: [MemoryCachePolicy],
        unsafeBoundaries: [PermittedUnsafeBoundary]
    ) throws -> OwnershipContractRegistry {
        var candidates = declarations.map(generalContract)
        candidates.append(contentsOf: lifecycles.map(lifecycleContract))
        candidates.append(contentsOf: resources.map(resourceContract))
        candidates.append(contentsOf: caches.map(cacheContract))
        candidates.append(contentsOf: unsafeBoundaries.map(unsafeBoundaryContract))

        let grouped = Dictionary(grouping: candidates, by: { $0.subject.selectorKey })
        let contracts: [NormalizedOwnershipContract] = try grouped.keys.sorted().map { key in
            try merge(grouped[key] ?? [])
        }
        return OwnershipContractRegistry(contracts: contracts, zones: zones)
    }

    private static func generalContract(
        _ declaration: OwnershipContractDeclaration
    ) -> NormalizedOwnershipContract {
        NormalizedOwnershipContract(
            id: declaration.id,
            subject: declaration.subject,
            model: declaration.model,
            transfer: declaration.transfer,
            escape: declaration.escape,
            lifetime: declaration.lifetime,
            permittedOwners: declaration.permittedOwners,
            forbiddenOwners: declaration.forbiddenOwners,
            origins: [.general],
            contributingPolicyIDs: [declaration.id]
        )
    }

    private static func lifecycleContract(
        _ lifecycle: MemoryLifecyclePolicy
    ) -> NormalizedOwnershipContract {
        let qualified = lifecycle.owner + "." + lifecycle.member
        return NormalizedOwnershipContract(
            id: lifecycle.id,
            subject: subject(qualified, kind: .task),
            model: .lifecycleOwned,
            lifetime: .owner,
            lifecycleRequirements: OwnershipLifecycleRequirements(
                owner: lifecycle.owner,
                member: lifecycle.member,
                kind: lifecycle.kind,
                cancellation: lifecycle.cancellation.sorted(),
                clearing: lifecycle.clearing.sorted(),
                resultConsumer: lifecycle.resultConsumer,
                errorConsumer: lifecycle.errorConsumer,
                replacementPolicy: lifecycle.replacementPolicy
            ),
            origins: [.lifecycle],
            contributingPolicyIDs: [lifecycle.id]
        )
    }

    private static func resourceContract(
        _ resource: MemoryUniqueResourcePolicy
    ) -> NormalizedOwnershipContract {
        let id = "unique-resource-" + slug(resource.type)
        return NormalizedOwnershipContract(
            id: id,
            subject: subject(resource.type, kind: .type),
            model: .unique,
            transfer: OwnershipTransferPolicy(
                mode: resource.transferable ? .permitted : .forbidden
            ),
            lifetime: .explicitTerminalOperation,
            resourceRequirements: OwnershipResourceRequirements(
                terminalOperations: resource.terminalOperations.sorted(),
                destructionFallback: resource.destructionFallback,
                transferable: resource.transferable
            ),
            origins: [.uniqueResource],
            contributingPolicyIDs: [id]
        )
    }

    private static func cacheContract(_ cache: MemoryCachePolicy) -> NormalizedOwnershipContract {
        let id = "cache-" + slug(cache.symbol)
        return NormalizedOwnershipContract(
            id: id,
            subject: subject(cache.symbol, kind: .service),
            model: .shared,
            escape: OwnershipEscapePolicy(cache: .permitted),
            cacheRequirements: OwnershipCacheRequirements(
                maximumCount: cache.maximumCount,
                maximumCostBytes: cache.maximumCostBytes,
                eviction: cache.eviction,
                memoryPressureAction: cache.memoryPressureAction
            ),
            origins: [.cache],
            contributingPolicyIDs: [id]
        )
    }

    private static func unsafeBoundaryContract(
        _ boundary: PermittedUnsafeBoundary
    ) -> NormalizedOwnershipContract {
        NormalizedOwnershipContract(
            id: boundary.id,
            subject: subject(boundary.symbol, kind: .service),
            model: .external,
            transfer: OwnershipTransferPolicy(mode: .external),
            escape: OwnershipEscapePolicy(unsafeBoundary: .external),
            lifetime: .external,
            origins: [.unsafeBoundary],
            contributingPolicyIDs: [boundary.id]
        )
    }

    private static func merge(
        _ contracts: [NormalizedOwnershipContract]
    ) throws -> NormalizedOwnershipContract {
        precondition(!contracts.isEmpty)
        let sorted = contracts.sorted {
            let leftGeneral = $0.origins.contains(.general) ? 0 : 1
            let rightGeneral = $1.origins.contains(.general) ? 0 : 1
            return (leftGeneral, $0.id) < (rightGeneral, $1.id)
        }
        let first = sorted[0]
        let assertedModels = Set(sorted.map(\.model).filter { $0 != .unspecified })
        guard assertedModels.count <= 1 else {
            throw contradiction(first.subject, "ownership model")
        }
        let model = assertedModels.first ?? .unspecified
        let transfers = sorted.compactMap(\.transfer)
        guard Set(transfers).count <= 1 else {
            throw contradiction(first.subject, "transfer policy")
        }
        let lifetimes = Set(sorted.compactMap(\.lifetime))
        guard lifetimes.count <= 1 else {
            throw contradiction(first.subject, "lifetime policy")
        }
        let escape = try mergeEscape(sorted.map(\.escape), subject: first.subject)
        let permitted = Array(Set(sorted.flatMap(\.permittedOwners))).sorted()
        let forbidden = Array(Set(sorted.flatMap(\.forbiddenOwners))).sorted()
        guard Set(permitted).isDisjoint(with: forbidden) else {
            throw contradiction(first.subject, "owner policy")
        }
        guard Set(sorted.compactMap(\.lifecycleRequirements)).count <= 1,
              Set(sorted.compactMap(\.resourceRequirements)).count <= 1,
              Set(sorted.compactMap(\.cacheRequirements)).count <= 1 else {
            throw contradiction(first.subject, "specialized requirements")
        }
        return NormalizedOwnershipContract(
            id: first.id,
            subject: first.subject,
            model: model,
            transfer: transfers.first,
            escape: escape,
            lifetime: lifetimes.first,
            permittedOwners: permitted,
            forbiddenOwners: forbidden,
            lifecycleRequirements: sorted.compactMap(\.lifecycleRequirements).first,
            resourceRequirements: sorted.compactMap(\.resourceRequirements).first,
            cacheRequirements: sorted.compactMap(\.cacheRequirements).first,
            origins: sorted.flatMap(\.origins),
            contributingPolicyIDs: sorted.flatMap(\.contributingPolicyIDs)
        )
    }

    private static func mergeEscape(
        _ policies: [OwnershipEscapePolicy],
        subject: OwnershipContractSubject
    ) throws -> OwnershipEscapePolicy {
        func disposition(_ channel: OwnershipEscapeChannel) throws -> OwnershipEscapeDisposition {
            let asserted = Set(policies.map { $0[channel] }.filter { $0 != .unspecified })
            guard asserted.count <= 1 else {
                throw contradiction(subject, "\(channel.rawValue) escape policy")
            }
            return asserted.first ?? .unspecified
        }
        return try OwnershipEscapePolicy(
            storedProperty: disposition(.storedProperty),
            storedClosure: disposition(.storedClosure),
            escapingCallback: disposition(.escapingCallback),
            unstructuredTask: disposition(.unstructuredTask),
            detachedTask: disposition(.detachedTask),
            actorState: disposition(.actorState),
            globalStorage: disposition(.globalStorage),
            cache: disposition(.cache),
            objectiveC: disposition(.objectiveC),
            unsafeBoundary: disposition(.unsafeBoundary),
            continuation: disposition(.continuation)
        )
    }

    private static func subject(
        _ qualifiedSymbol: String,
        kind: OwnershipContractSubjectKind
    ) -> OwnershipContractSubject {
        // Specialized schema-1-compatible declarations have no module field.
        // A dotted spelling may be a module, nested type, or ordinary owner
        // path, so keep it module-agnostic instead of inventing identity.
        return OwnershipContractSubject(
            module: "",
            symbol: qualifiedSymbol,
            kind: kind
        )
    }

    private static func slug(_ value: String) -> String {
        value.lowercased().map {
            $0.isLetter || $0.isNumber ? String($0) : "-"
        }.joined().split(separator: "-").joined(separator: "-")
    }

    private static func contradiction(
        _ subject: OwnershipContractSubject,
        _ requirement: String
    ) -> MemoryPolicyError {
        .invalidDocument(
            "contradictory \(requirement) declarations for '\(subject.qualifiedSymbol)'"
        )
    }
}
