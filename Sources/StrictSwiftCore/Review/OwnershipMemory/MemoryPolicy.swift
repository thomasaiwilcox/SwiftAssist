import Foundation
import Yams

public struct MemoryPolicy: Codable, Sendable {
    public static let currentSchemaVersion = 2
    public static let supportedSchemaVersions: Set<Int> = [1, 2]
    public static let formatIdentifier = "swiftassist-memory-policy"

    public let schemaVersion: Int
    public let format: String
    public let strictMemorySafety: StrictMemorySafetyPolicy?
    public let hotPaths: [MemoryHotPathPolicy]
    public let lifecycles: [MemoryLifecyclePolicy]
    public let uniqueResources: [MemoryUniqueResourcePolicy]
    public let caches: [MemoryCachePolicy]
    public let runtimeBudgets: [RuntimeMemoryBudget]
    public let ownershipZones: [OwnershipZone]
    public let ownershipContracts: [OwnershipContractDeclaration]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema"
        case format, strictMemorySafety, hotPaths, lifecycles
        case uniqueResources, caches, runtimeBudgets, ownershipZones, ownershipContracts
    }

    public init(
        schemaVersion: Int = currentSchemaVersion,
        format: String = formatIdentifier,
        strictMemorySafety: StrictMemorySafetyPolicy? = nil,
        hotPaths: [MemoryHotPathPolicy] = [],
        lifecycles: [MemoryLifecyclePolicy] = [],
        uniqueResources: [MemoryUniqueResourcePolicy] = [],
        caches: [MemoryCachePolicy] = [],
        runtimeBudgets: [RuntimeMemoryBudget] = [],
        ownershipZones: [OwnershipZone] = [],
        ownershipContracts: [OwnershipContractDeclaration] = []
    ) {
        self.schemaVersion = schemaVersion
        self.format = format
        self.strictMemorySafety = strictMemorySafety
        self.hotPaths = hotPaths
        self.lifecycles = lifecycles
        self.uniqueResources = uniqueResources
        self.caches = caches
        self.runtimeBudgets = runtimeBudgets
        self.ownershipZones = ownershipZones
        self.ownershipContracts = ownershipContracts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        format = try container.decode(String.self, forKey: .format)
        strictMemorySafety = try container.decodeIfPresent(
            StrictMemorySafetyPolicy.self,
            forKey: .strictMemorySafety
        )
        hotPaths = try container.decodeIfPresent([MemoryHotPathPolicy].self, forKey: .hotPaths) ?? []
        lifecycles = try container.decodeIfPresent([MemoryLifecyclePolicy].self, forKey: .lifecycles) ?? []
        uniqueResources = try container.decodeIfPresent(
            [MemoryUniqueResourcePolicy].self,
            forKey: .uniqueResources
        ) ?? []
        caches = try container.decodeIfPresent([MemoryCachePolicy].self, forKey: .caches) ?? []
        runtimeBudgets = try container.decodeIfPresent(
            [RuntimeMemoryBudget].self,
            forKey: .runtimeBudgets
        ) ?? []
        ownershipZones = try container.decodeIfPresent(
            [OwnershipZone].self,
            forKey: .ownershipZones
        ) ?? []
        ownershipContracts = try container.decodeIfPresent(
            [OwnershipContractDeclaration].self,
            forKey: .ownershipContracts
        ) ?? []
    }

    public var lifecycleRoots: [LifecycleRoot] {
        lifecycles.map {
            LifecycleRoot(
                id: $0.id,
                kind: $0.kind,
                symbol: $0.owner,
                source: MemoryPolicy.formatIdentifier
            )
        }
    }
}

public struct StrictMemorySafetyPolicy: Codable, Sendable {
    public let requiredTargets: [String]
    public let permittedUnsafeBoundaries: [PermittedUnsafeBoundary]

    public init(
        requiredTargets: [String] = [],
        permittedUnsafeBoundaries: [PermittedUnsafeBoundary] = []
    ) {
        self.requiredTargets = requiredTargets
        self.permittedUnsafeBoundaries = permittedUnsafeBoundaries
    }

    private enum CodingKeys: String, CodingKey {
        case requiredTargets, permittedUnsafeBoundaries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requiredTargets = try container.decodeIfPresent([String].self, forKey: .requiredTargets) ?? []
        permittedUnsafeBoundaries = try container.decodeIfPresent(
            [PermittedUnsafeBoundary].self,
            forKey: .permittedUnsafeBoundaries
        ) ?? []
    }
}

public struct PermittedUnsafeBoundary: Codable, Sendable {
    public let id: String
    public let symbol: String
    public let rationale: String
    public let approvedBy: String
    public let reviewAfter: String

    public init(
        id: String,
        symbol: String,
        rationale: String,
        approvedBy: String,
        reviewAfter: String
    ) {
        self.id = id
        self.symbol = symbol
        self.rationale = rationale
        self.approvedBy = approvedBy
        self.reviewAfter = reviewAfter
    }
}

public struct MemoryHotPathPolicy: Codable, Sendable {
    public let id: String
    public let symbols: [String]
    public let requireCompilerOwnershipEvidenceOnChange: Bool
    public let compilerBudgets: CompilerOwnershipBudget?
    public let runtimeScenarios: [String]

    public init(
        id: String,
        symbols: [String],
        requireCompilerOwnershipEvidenceOnChange: Bool = false,
        compilerBudgets: CompilerOwnershipBudget? = nil,
        runtimeScenarios: [String] = []
    ) {
        self.id = id
        self.symbols = symbols
        self.requireCompilerOwnershipEvidenceOnChange = requireCompilerOwnershipEvidenceOnChange
        self.compilerBudgets = compilerBudgets
        self.runtimeScenarios = runtimeScenarios
    }

    private enum CodingKeys: String, CodingKey {
        case id, symbols, requireCompilerOwnershipEvidenceOnChange
        case compilerBudgets, runtimeScenarios
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        symbols = try container.decode([String].self, forKey: .symbols)
        requireCompilerOwnershipEvidenceOnChange = try container.decodeIfPresent(
            Bool.self,
            forKey: .requireCompilerOwnershipEvidenceOnChange
        ) ?? false
        compilerBudgets = try container.decodeIfPresent(
            CompilerOwnershipBudget.self,
            forKey: .compilerBudgets
        )
        runtimeScenarios = try container.decodeIfPresent(
            [String].self,
            forKey: .runtimeScenarios
        ) ?? []
    }
}

public struct CompilerOwnershipBudget: Codable, Sendable {
    public let maximumCopySiteDelta: Int?
    public let maximumDestroySiteDelta: Int?
    public let maximumRetainSiteDelta: Int?
    public let maximumReleaseSiteDelta: Int?
    public let maximumHeapAllocationSiteDelta: Int?
    public let maximumBoxAllocationSiteDelta: Int?
    public let maximumClosureContextSiteDelta: Int?

    public init(
        maximumCopySiteDelta: Int? = nil,
        maximumDestroySiteDelta: Int? = nil,
        maximumRetainSiteDelta: Int? = nil,
        maximumReleaseSiteDelta: Int? = nil,
        maximumHeapAllocationSiteDelta: Int? = nil,
        maximumBoxAllocationSiteDelta: Int? = nil,
        maximumClosureContextSiteDelta: Int? = nil
    ) {
        self.maximumCopySiteDelta = maximumCopySiteDelta
        self.maximumDestroySiteDelta = maximumDestroySiteDelta
        self.maximumRetainSiteDelta = maximumRetainSiteDelta
        self.maximumReleaseSiteDelta = maximumReleaseSiteDelta
        self.maximumHeapAllocationSiteDelta = maximumHeapAllocationSiteDelta
        self.maximumBoxAllocationSiteDelta = maximumBoxAllocationSiteDelta
        self.maximumClosureContextSiteDelta = maximumClosureContextSiteDelta
    }

    var values: [Int] {
        [
            maximumCopySiteDelta, maximumDestroySiteDelta,
            maximumRetainSiteDelta, maximumReleaseSiteDelta,
            maximumHeapAllocationSiteDelta, maximumBoxAllocationSiteDelta,
            maximumClosureContextSiteDelta,
        ].compactMap { $0 }
    }
}

public struct MemoryLifecyclePolicy: Codable, Sendable {
    public let id: String
    public let owner: String
    public let member: String
    public let kind: String
    public let cancellation: [String]
    public let clearing: [String]
    public let resultConsumer: String?
    public let errorConsumer: String?
    public let replacementPolicy: String?

    public init(
        id: String? = nil,
        owner: String,
        member: String,
        kind: String,
        cancellation: [String] = [],
        clearing: [String] = [],
        resultConsumer: String? = nil,
        errorConsumer: String? = nil,
        replacementPolicy: String? = nil
    ) {
        self.id = id ?? Self.derivedID(owner: owner, member: member)
        self.owner = owner
        self.member = member
        self.kind = kind
        self.cancellation = cancellation
        self.clearing = clearing
        self.resultConsumer = resultConsumer
        self.errorConsumer = errorConsumer
        self.replacementPolicy = replacementPolicy
    }

    private enum CodingKeys: String, CodingKey {
        case id, owner, member, kind, cancellation, clearing
        case resultConsumer, errorConsumer, replacementPolicy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let owner = try container.decode(String.self, forKey: .owner)
        let member = try container.decode(String.self, forKey: .member)
        self.init(
            id: try container.decodeIfPresent(String.self, forKey: .id),
            owner: owner,
            member: member,
            kind: try container.decode(String.self, forKey: .kind),
            cancellation: try container.decodeIfPresent([String].self, forKey: .cancellation) ?? [],
            clearing: try container.decodeIfPresent([String].self, forKey: .clearing) ?? [],
            resultConsumer: try container.decodeIfPresent(String.self, forKey: .resultConsumer),
            errorConsumer: try container.decodeIfPresent(String.self, forKey: .errorConsumer),
            replacementPolicy: try container.decodeIfPresent(String.self, forKey: .replacementPolicy)
        )
    }

    private static func derivedID(owner: String, member: String) -> String {
        let candidate = (owner + "-" + member)
            .replacingOccurrences(of: ".", with: "-")
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        return candidate.filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }
}

public struct MemoryUniqueResourcePolicy: Codable, Sendable {
    public let type: String
    public let terminalOperations: [String]
    public let destructionFallback: String?
    public let transferable: Bool

    public init(
        type: String,
        terminalOperations: [String],
        destructionFallback: String? = nil,
        transferable: Bool = false
    ) {
        self.type = type
        self.terminalOperations = terminalOperations
        self.destructionFallback = destructionFallback
        self.transferable = transferable
    }

    private enum CodingKeys: String, CodingKey {
        case type, terminalOperations, destructionFallback, transferable
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        terminalOperations = try container.decode([String].self, forKey: .terminalOperations)
        destructionFallback = try container.decodeIfPresent(String.self, forKey: .destructionFallback)
        transferable = try container.decodeIfPresent(Bool.self, forKey: .transferable) ?? false
    }
}

public struct MemoryCachePolicy: Codable, Sendable {
    public let symbol: String
    public let maximumCount: Int?
    public let maximumCostBytes: Int?
    public let eviction: String
    public let memoryPressureAction: String?

    public init(
        symbol: String,
        maximumCount: Int? = nil,
        maximumCostBytes: Int? = nil,
        eviction: String,
        memoryPressureAction: String? = nil
    ) {
        self.symbol = symbol
        self.maximumCount = maximumCount
        self.maximumCostBytes = maximumCostBytes
        self.eviction = eviction
        self.memoryPressureAction = memoryPressureAction
    }
}

public enum RuntimeMemoryStatistic: String, Codable, CaseIterable, Sendable {
    case median
    case mean
    case maximum
    case minimum
    case p90
    case p95
    case p99
}

public struct RuntimeMemoryBudget: Codable, Sendable {
    public let scenario: String
    public let metric: String
    public let minimumSamples: Int
    public let statistic: RuntimeMemoryStatistic
    public let maximumVariance: Double?
    public let maximumAbsoluteValue: Double?
    public let maximumAbsoluteRegression: Double?
    public let maximumRelativeRegression: Double?

    public init(
        scenario: String,
        metric: String = "peak-footprint-bytes",
        minimumSamples: Int,
        statistic: RuntimeMemoryStatistic,
        maximumVariance: Double? = nil,
        maximumAbsoluteValue: Double? = nil,
        maximumAbsoluteRegression: Double? = nil,
        maximumRelativeRegression: Double? = nil
    ) {
        self.scenario = scenario
        self.metric = metric
        self.minimumSamples = minimumSamples
        self.statistic = statistic
        self.maximumVariance = maximumVariance
        self.maximumAbsoluteValue = maximumAbsoluteValue
        self.maximumAbsoluteRegression = maximumAbsoluteRegression
        self.maximumRelativeRegression = maximumRelativeRegression
    }

    private enum CodingKeys: String, CodingKey {
        case scenario, metric, minimumSamples, statistic, maximumVariance
        case maximumAbsoluteValue, maximumAbsoluteRegression, maximumRelativeRegression
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scenario = try container.decode(String.self, forKey: .scenario)
        metric = try container.decodeIfPresent(String.self, forKey: .metric) ?? "peak-footprint-bytes"
        minimumSamples = try container.decode(Int.self, forKey: .minimumSamples)
        statistic = try container.decodeIfPresent(RuntimeMemoryStatistic.self, forKey: .statistic) ?? .median
        maximumVariance = try container.decodeIfPresent(Double.self, forKey: .maximumVariance)
        maximumAbsoluteValue = try container.decodeIfPresent(Double.self, forKey: .maximumAbsoluteValue)
        maximumAbsoluteRegression = try container.decodeIfPresent(
            Double.self,
            forKey: .maximumAbsoluteRegression
        )
        maximumRelativeRegression = try container.decodeIfPresent(
            Double.self,
            forKey: .maximumRelativeRegression
        )
    }
}

public struct LoadedMemoryPolicy: Sendable {
    public let policy: MemoryPolicy
    public let sourceURL: URL
    public let sourceSHA256: String
    public let normalizedPolicy: NormalizedMemoryPolicy
    public let normalizedSHA256: String
    public let sourceSchemaVersion: Int

    public init(
        policy: MemoryPolicy,
        sourceURL: URL,
        sourceSHA256: String,
        normalizedPolicy: NormalizedMemoryPolicy,
        normalizedSHA256: String,
        sourceSchemaVersion: Int
    ) {
        self.policy = policy
        self.sourceURL = sourceURL
        self.sourceSHA256 = sourceSHA256
        self.normalizedPolicy = normalizedPolicy
        self.normalizedSHA256 = normalizedSHA256
        self.sourceSchemaVersion = sourceSchemaVersion
    }
}

public enum MemoryPolicyError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case invalidDocument(String)
    case unsupportedSchema(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let path):
            "Memory policy could not be read at '\(path)'."
        case .invalidDocument(let detail):
            "Invalid memory policy: \(detail)"
        case .unsupportedSchema(let detail):
            "Unsupported memory policy: \(detail)"
        }
    }
}

public enum MemoryPolicyLoader {
    private static let discoveryPaths = [
        ".swiftassist/memory.yml", ".swiftassist/memory.yaml",
        ".strictswift/memory.yml", ".strictswift/memory.yaml",
    ]

    public static func discover(in projectRoot: URL) throws -> LoadedMemoryPolicy? {
        for path in discoveryPaths {
            let candidate = projectRoot.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return try load(from: candidate, projectRoot: projectRoot)
            }
        }
        return nil
    }

    public static func load(from url: URL, projectRoot: URL) throws -> LoadedMemoryPolicy {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.path.hasPrefix(root.path + "/") else {
            throw MemoryPolicyError.invalidDocument("policy path escapes the project root")
        }
        let data: Data
        do {
            data = try BoundedFileReader.read(
                from: resolved,
                maximumBytes: StructuredDocumentLimits.control
            )
        } catch BoundedFileReadError.exceedsMaximumBytes {
            throw MemoryPolicyError.invalidDocument("policy exceeds 2 MiB")
        } catch {
            throw MemoryPolicyError.unreadable(resolved.path)
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw MemoryPolicyError.unreadable(resolved.path)
        }
        let metadata = try documentMetadata(source)
        try rejectUnknownKeys(source, schemaVersion: metadata.schemaVersion)
        let policy: MemoryPolicy
        do {
            policy = try YAMLDecoder().decode(MemoryPolicy.self, from: source)
        } catch {
            throw MemoryPolicyError.invalidDocument(error.localizedDescription)
        }
        try validate(policy)
        let normalizedPolicy = try MemoryPolicyNormalizer.normalize(policy)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let normalizedData: Data
        do {
            normalizedData = try encoder.encode(normalizedPolicy)
        } catch {
            throw MemoryPolicyError.invalidDocument(
                "normalized policy could not be encoded: \(error.localizedDescription)"
            )
        }
        return LoadedMemoryPolicy(
            policy: policy,
            sourceURL: resolved,
            sourceSHA256: SHA256Digest.hexDigest(data),
            normalizedPolicy: normalizedPolicy,
            normalizedSHA256: SHA256Digest.hexDigest(normalizedData),
            sourceSchemaVersion: metadata.schemaVersion
        )
    }

    public static func validate(_ policy: MemoryPolicy) throws {
        guard MemoryPolicy.supportedSchemaVersions.contains(policy.schemaVersion),
              policy.format == MemoryPolicy.formatIdentifier else {
            throw MemoryPolicyError.unsupportedSchema(
                "expected \(MemoryPolicy.formatIdentifier) schema 1 or 2"
            )
        }
        if policy.schemaVersion == 1,
           !policy.ownershipZones.isEmpty || !policy.ownershipContracts.isEmpty {
            throw MemoryPolicyError.invalidDocument(
                "schema 1 does not support ownershipZones or ownershipContracts"
            )
        }
        let identifiers = policy.hotPaths.map(\.id) + policy.lifecycles.map(\.id) +
            (policy.strictMemorySafety?.permittedUnsafeBoundaries.map(\.id) ?? []) +
            policy.ownershipZones.map(\.id) + policy.ownershipContracts.map(\.id)
        guard identifiers.allSatisfy(isIdentifier), Set(identifiers).count == identifiers.count else {
            throw MemoryPolicyError.invalidDocument("policy IDs must be unique lowercase identifiers")
        }
        guard policy.hotPaths.allSatisfy({
            !$0.symbols.isEmpty && $0.symbols.allSatisfy(nonempty) &&
                ($0.compilerBudgets?.values.allSatisfy { $0 >= 0 } ?? true) &&
                $0.runtimeScenarios.allSatisfy(nonempty)
        }) else {
            throw MemoryPolicyError.invalidDocument("hot paths require symbols and non-negative budgets")
        }
        let requiredTargets = policy.strictMemorySafety?.requiredTargets ?? []
        guard requiredTargets.allSatisfy(nonempty),
              Set(requiredTargets).count == requiredTargets.count else {
            throw MemoryPolicyError.invalidDocument("strict memory safety targets must be non-empty and unique")
        }
        guard policy.lifecycles.allSatisfy({
            nonempty($0.owner) && nonempty($0.member) && nonempty($0.kind) &&
                $0.cancellation.allSatisfy(nonempty) && $0.clearing.allSatisfy(nonempty) &&
                Set($0.cancellation).count == $0.cancellation.count &&
                Set($0.clearing).count == $0.clearing.count
        }) && Set(policy.lifecycles.map { "\($0.owner)|\($0.member)" }).count == policy.lifecycles.count else {
            throw MemoryPolicyError.invalidDocument("lifecycle declarations require unique owner/member scopes and valid operations")
        }
        guard policy.uniqueResources.allSatisfy({
            nonempty($0.type) && !$0.terminalOperations.isEmpty &&
                $0.terminalOperations.allSatisfy(nonempty) &&
                Set($0.terminalOperations).count == $0.terminalOperations.count &&
                $0.destructionFallback.map(nonempty) != false
        }) && Set(policy.uniqueResources.map(\.type)).count == policy.uniqueResources.count else {
            throw MemoryPolicyError.invalidDocument("unique resources require unique types and terminal operations")
        }
        guard policy.caches.allSatisfy({
            nonempty($0.symbol) && nonempty($0.eviction) &&
                $0.memoryPressureAction.map(nonempty) != false &&
                $0.maximumCount.map { $0 > 0 } != false &&
                $0.maximumCostBytes.map { $0 > 0 } != false &&
                ($0.maximumCount != nil || $0.maximumCostBytes != nil)
        }) && Set(policy.caches.map(\.symbol)).count == policy.caches.count else {
            throw MemoryPolicyError.invalidDocument("caches require unique symbols, a positive count or cost bound, and eviction policy")
        }
        guard policy.runtimeBudgets.allSatisfy({
            nonempty($0.scenario) && nonempty($0.metric) && $0.minimumSamples > 0 &&
                $0.maximumVariance.map { $0 >= 0 } != false &&
                $0.maximumAbsoluteValue.map { $0 >= 0 } != false &&
                $0.maximumAbsoluteRegression.map { $0 >= 0 } != false &&
                $0.maximumRelativeRegression.map { $0 >= 0 } != false &&
                ($0.maximumAbsoluteValue != nil || $0.maximumAbsoluteRegression != nil ||
                    $0.maximumRelativeRegression != nil)
        }) && Set(policy.runtimeBudgets.map { "\($0.scenario)|\($0.metric)" }).count == policy.runtimeBudgets.count else {
            throw MemoryPolicyError.invalidDocument("runtime budgets require unique scenario/metric scopes, samples, and an explicit non-negative limit")
        }
        guard policy.strictMemorySafety?.permittedUnsafeBoundaries.allSatisfy({
            nonempty($0.symbol) && nonempty($0.rationale) && nonempty($0.approvedBy) &&
                isISODate($0.reviewAfter)
        }) != false else {
            throw MemoryPolicyError.invalidDocument("unsafe boundaries require symbol, rationale, approval, and YYYY-MM-DD review date")
        }
        try validateOwnershipSchema(policy)
        _ = try MemoryPolicyNormalizer.normalize(policy)
    }

    private static func validateOwnershipSchema(_ policy: MemoryPolicy) throws {
        let maximumItems = 4_096
        guard policy.ownershipZones.count <= maximumItems,
              policy.ownershipContracts.count <= maximumItems else {
            throw MemoryPolicyError.invalidDocument(
                "ownership zones and contracts may contain at most \(maximumItems) items"
            )
        }
        guard policy.ownershipZones.allSatisfy({ zone in
            !zone.paths.isEmpty && zone.paths.count <= maximumItems &&
                zone.paths.allSatisfy(validZonePath) &&
                Set(zone.paths).count == zone.paths.count &&
                zone.requirements.runtimeScenarioOnChange.map(nonempty) != false
        }) else {
            throw MemoryPolicyError.invalidDocument(
                "ownership zones require unique confined repository-relative paths and valid requirements"
            )
        }
        guard policy.ownershipContracts.allSatisfy({ contract in
            validSubject(contract.subject) &&
                validTransfer(contract.transfer, model: contract.model, escape: contract.escape) &&
                validLifetimeAndEscape(contract) &&
                validStringSet(contract.permittedOwners) &&
                validStringSet(contract.forbiddenOwners) &&
                Set(contract.permittedOwners).isDisjoint(with: contract.forbiddenOwners)
        }) else {
            throw MemoryPolicyError.invalidDocument(
                "ownership contracts contain an invalid subject, transfer, owner, or external-boundary declaration"
            )
        }
        guard policy.lifecycles.allSatisfy({ lifecycle in
            lifecycle.replacementPolicy == nil ||
                lifecycle.replacementPolicy == "cancel-before-replace"
        }) else {
            throw MemoryPolicyError.invalidDocument(
                "schema-2 lifecycle replacementPolicy must be cancel-before-replace"
            )
        }
    }

    private static func validSubject(_ subject: OwnershipContractSubject) -> Bool {
        guard boundedNonempty(subject.module), boundedNonempty(subject.symbol),
              subject.target.map(boundedNonempty) != false,
              subject.signature.map(boundedNonempty) != false,
              subject.declarationUSR.map(boundedNonempty) != false else {
            return false
        }
        switch subject.kind {
        case .parameter:
            return subject.parameter.map(boundedNonempty) == true
        default:
            return subject.parameter == nil
        }
    }

    private static func validTransfer(
        _ transfer: OwnershipTransferPolicy?,
        model: OwnershipModel,
        escape: OwnershipEscapePolicy
    ) -> Bool {
        guard let transfer else { return true }
        guard validStringSet(transfer.targets), validStringSet(transfer.operations) else {
            return false
        }
        switch transfer.mode {
        case .targetOnly:
            return !transfer.targets.isEmpty && transfer.operations.isEmpty
        case .operationOnly:
            return transfer.targets.isEmpty && !transfer.operations.isEmpty
        case .forbidden, .permitted, .required:
            return transfer.targets.isEmpty && transfer.operations.isEmpty
        case .external:
            return transfer.targets.isEmpty && transfer.operations.isEmpty &&
                (model == .external || OwnershipEscapeChannel.allCases.contains {
                    escape[$0] == .external
                })
        }
    }

    private static func validLifetimeAndEscape(
        _ contract: OwnershipContractDeclaration
    ) -> Bool {
        if contract.lifetime == .external, contract.model != .external { return false }
        if contract.lifetime == .explicitTerminalOperation, contract.model != .unique {
            return false
        }
        if contract.model == .borrowedView, contract.transfer?.mode == .required {
            return false
        }
        if contract.model == .repositoryRoot,
           let lifetime = contract.lifetime,
           [.lexical, .call, .task, .explicitTerminalOperation].contains(lifetime) {
            return false
        }
        let externalEscapes = OwnershipEscapeChannel.allCases.contains {
            contract.escape[$0] == .external
        }
        if externalEscapes, contract.model != .external,
           contract.transfer?.mode != .external {
            return false
        }
        return true
    }

    private static func validStringSet(_ values: [String]) -> Bool {
        values.count <= 4_096 && values.allSatisfy(boundedNonempty) &&
            Set(values).count == values.count
    }

    private static func boundedNonempty(_ value: String) -> Bool {
        value.utf8.count <= 2_048 && nonempty(value)
    }

    private static func validZonePath(_ value: String) -> Bool {
        guard boundedNonempty(value), !value.hasPrefix("/"), !value.hasPrefix("~"),
              !value.contains("\\"), !value.contains("\0") else {
            return false
        }
        let components = value.split(separator: "/", omittingEmptySubsequences: false)
        return !components.isEmpty && components.allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }

    private static func documentMetadata(
        _ source: String
    ) throws -> (schemaVersion: Int, format: String) {
        guard let root = try Yams.load(yaml: source) as? [String: Any] else {
            throw MemoryPolicyError.invalidDocument("document root must be a mapping")
        }
        guard let schemaVersion = root["schema"] as? Int,
              let format = root["format"] as? String else {
            throw MemoryPolicyError.invalidDocument("schema and format are required")
        }
        guard MemoryPolicy.supportedSchemaVersions.contains(schemaVersion),
              format == MemoryPolicy.formatIdentifier else {
            throw MemoryPolicyError.unsupportedSchema(
                "expected \(MemoryPolicy.formatIdentifier) schema 1 or 2"
            )
        }
        return (schemaVersion, format)
    }

    private static func rejectUnknownKeys(_ source: String, schemaVersion: Int) throws {
        guard let root = try Yams.load(yaml: source) as? [String: Any] else {
            throw MemoryPolicyError.invalidDocument("document root must be a mapping")
        }
        let allowed: [String: Set<String>] = [
            "": schemaVersion == 1
                ? ["schema", "format", "strictMemorySafety", "hotPaths", "lifecycles", "uniqueResources", "caches", "runtimeBudgets"]
                : ["schema", "format", "strictMemorySafety", "hotPaths", "lifecycles", "uniqueResources", "caches", "runtimeBudgets", "ownershipZones", "ownershipContracts"],
            "strictMemorySafety": ["requiredTargets", "permittedUnsafeBoundaries"],
            "strictMemorySafety.permittedUnsafeBoundaries[]": ["id", "symbol", "rationale", "approvedBy", "reviewAfter"],
            "hotPaths[]": ["id", "symbols", "requireCompilerOwnershipEvidenceOnChange", "compilerBudgets", "runtimeScenarios"],
            "hotPaths[].compilerBudgets": ["maximumCopySiteDelta", "maximumDestroySiteDelta", "maximumRetainSiteDelta", "maximumReleaseSiteDelta", "maximumHeapAllocationSiteDelta", "maximumBoxAllocationSiteDelta", "maximumClosureContextSiteDelta"],
            "lifecycles[]": ["id", "owner", "member", "kind", "cancellation", "clearing", "resultConsumer", "errorConsumer", "replacementPolicy"],
            "uniqueResources[]": ["type", "terminalOperations", "destructionFallback", "transferable"],
            "caches[]": ["symbol", "maximumCount", "maximumCostBytes", "eviction", "memoryPressureAction"],
            "runtimeBudgets[]": ["scenario", "metric", "minimumSamples", "statistic", "maximumVariance", "maximumAbsoluteValue", "maximumAbsoluteRegression", "maximumRelativeRegression"],
            "ownershipZones[]": ["id", "paths", "mode", "requirements"],
            "ownershipZones[].requirements": ["explicitPublicAPIConventions", "taskOwnershipDeclarations", "compilerOwnershipEvidenceOnChange", "runtimeScenarioOnChange"],
            "ownershipContracts[]": ["id", "subject", "model", "transfer", "escape", "lifetime", "permittedOwners", "forbiddenOwners"],
            "ownershipContracts[].subject": ["module", "symbol", "kind", "target", "parameter", "signature", "declarationUSR"],
            "ownershipContracts[].transfer": ["mode", "targets", "operations"],
            "ownershipContracts[].escape": ["storedProperty", "storedClosure", "escapingCallback", "unstructuredTask", "detachedTask", "actorState", "globalStorage", "cache", "objectiveC", "unsafeBoundary", "continuation"],
        ]
        try validateMapping(root, path: "", allowed: allowed)
    }

    private static func validateMapping(
        _ mapping: [String: Any],
        path: String,
        allowed: [String: Set<String>]
    ) throws {
        if let keys = allowed[path],
           let unknown = Set(mapping.keys).subtracting(keys).sorted().first {
            throw MemoryPolicyError.invalidDocument(
                "unknown key '\(path.isEmpty ? unknown : path + "." + unknown)'"
            )
        }
        for (key, value) in mapping {
            let child = path.isEmpty ? key : path + "." + key
            if let childMapping = value as? [String: Any] {
                try validateMapping(childMapping, path: child, allowed: allowed)
            } else if let values = value as? [Any] {
                for item in values {
                    if let itemMapping = item as? [String: Any] {
                        try validateMapping(itemMapping, path: child + "[]", allowed: allowed)
                    }
                }
            }
        }
    }

    private static func isIdentifier(_ value: String) -> Bool {
        value.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil
    }

    private static func nonempty(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func isISODate(_ value: String) -> Bool {
        guard value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let components = value.split(separator: "-").compactMap { Int($0) }
        guard components.count == 3 else { return false }
        let date = DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: components[0],
            month: components[1],
            day: components[2]
        )
        return date.isValidDate(in: calendar)
    }
}
