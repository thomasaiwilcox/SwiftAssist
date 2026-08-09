import Foundation

public enum OwnershipContractSubjectKind: String, Codable, CaseIterable, Sendable {
    case type
    case storedProperty = "stored-property"
    case callable
    case parameter
    case result
    case task
    case closure
    case resource
    case service
}

/// A repository-stable selector. Structural syntax suffixes are deliberately
/// excluded: parameters are selected through their callable and source name.
public struct OwnershipContractSubject: Codable, Hashable, Sendable {
    public let module: String
    public let symbol: String
    public let kind: OwnershipContractSubjectKind
    public let target: String?
    public let parameter: String?
    public let signature: String?
    public let declarationUSR: String?

    public init(
        module: String,
        symbol: String,
        kind: OwnershipContractSubjectKind,
        target: String? = nil,
        parameter: String? = nil,
        signature: String? = nil,
        declarationUSR: String? = nil
    ) {
        self.module = module
        self.symbol = symbol
        self.kind = kind
        self.target = target
        self.parameter = parameter
        self.signature = signature
        self.declarationUSR = declarationUSR
    }

    public var qualifiedSymbol: String {
        guard !module.isEmpty else { return symbol }
        return symbol == module || symbol.hasPrefix(module + ".") ? symbol : module + "." + symbol
    }

    public var selectorKey: String {
        [
            kind.rawValue, target ?? "", qualifiedSymbol, parameter ?? "",
            signature ?? "", declarationUSR ?? "",
        ].joined(separator: "|")
    }
}

public enum OwnershipModel: String, Codable, CaseIterable, Sendable {
    case unique
    case shared
    case borrowedView = "borrowed-view"
    case lifecycleOwned = "lifecycle-owned"
    case repositoryRoot = "repository-root"
    case external
    case unspecified
}

public enum OwnershipTransferMode: String, Codable, CaseIterable, Sendable {
    case forbidden
    case permitted
    case required
    case targetOnly = "target-only"
    case operationOnly = "operation-only"
    case external
}

public struct OwnershipTransferPolicy: Codable, Hashable, Sendable {
    public let mode: OwnershipTransferMode
    public let targets: [String]
    public let operations: [String]

    public init(
        mode: OwnershipTransferMode,
        targets: [String] = [],
        operations: [String] = []
    ) {
        self.mode = mode
        self.targets = targets.sorted()
        self.operations = operations.sorted()
    }

    private enum CodingKeys: String, CodingKey { case mode, targets, operations }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            mode: try container.decode(OwnershipTransferMode.self, forKey: .mode),
            targets: try container.decodeIfPresent([String].self, forKey: .targets) ?? [],
            operations: try container.decodeIfPresent([String].self, forKey: .operations) ?? []
        )
    }
}

public enum OwnershipEscapeChannel: String, Codable, CaseIterable, Sendable {
    case storedProperty
    case storedClosure
    case escapingCallback
    case unstructuredTask
    case detachedTask
    case actorState
    case globalStorage
    case cache
    case objectiveC
    case unsafeBoundary
    case continuation
}

public enum OwnershipEscapeDisposition: String, Codable, CaseIterable, Sendable {
    case unspecified
    case permitted
    case forbidden
    case declaredOnly = "declared-only"
    case external
}

public struct OwnershipEscapePolicy: Codable, Hashable, Sendable {
    public let storedProperty: OwnershipEscapeDisposition
    public let storedClosure: OwnershipEscapeDisposition
    public let escapingCallback: OwnershipEscapeDisposition
    public let unstructuredTask: OwnershipEscapeDisposition
    public let detachedTask: OwnershipEscapeDisposition
    public let actorState: OwnershipEscapeDisposition
    public let globalStorage: OwnershipEscapeDisposition
    public let cache: OwnershipEscapeDisposition
    public let objectiveC: OwnershipEscapeDisposition
    public let unsafeBoundary: OwnershipEscapeDisposition
    public let continuation: OwnershipEscapeDisposition

    public init(
        storedProperty: OwnershipEscapeDisposition = .unspecified,
        storedClosure: OwnershipEscapeDisposition = .unspecified,
        escapingCallback: OwnershipEscapeDisposition = .unspecified,
        unstructuredTask: OwnershipEscapeDisposition = .unspecified,
        detachedTask: OwnershipEscapeDisposition = .unspecified,
        actorState: OwnershipEscapeDisposition = .unspecified,
        globalStorage: OwnershipEscapeDisposition = .unspecified,
        cache: OwnershipEscapeDisposition = .unspecified,
        objectiveC: OwnershipEscapeDisposition = .unspecified,
        unsafeBoundary: OwnershipEscapeDisposition = .unspecified,
        continuation: OwnershipEscapeDisposition = .unspecified
    ) {
        self.storedProperty = storedProperty
        self.storedClosure = storedClosure
        self.escapingCallback = escapingCallback
        self.unstructuredTask = unstructuredTask
        self.detachedTask = detachedTask
        self.actorState = actorState
        self.globalStorage = globalStorage
        self.cache = cache
        self.objectiveC = objectiveC
        self.unsafeBoundary = unsafeBoundary
        self.continuation = continuation
    }

    public subscript(channel: OwnershipEscapeChannel) -> OwnershipEscapeDisposition {
        switch channel {
        case .storedProperty: storedProperty
        case .storedClosure: storedClosure
        case .escapingCallback: escapingCallback
        case .unstructuredTask: unstructuredTask
        case .detachedTask: detachedTask
        case .actorState: actorState
        case .globalStorage: globalStorage
        case .cache: cache
        case .objectiveC: objectiveC
        case .unsafeBoundary: unsafeBoundary
        case .continuation: continuation
        }
    }

    private enum CodingKeys: String, CodingKey {
        case storedProperty, storedClosure, escapingCallback, unstructuredTask
        case detachedTask, actorState, globalStorage, cache, objectiveC
        case unsafeBoundary, continuation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            storedProperty: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .storedProperty) ?? .unspecified,
            storedClosure: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .storedClosure) ?? .unspecified,
            escapingCallback: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .escapingCallback) ?? .unspecified,
            unstructuredTask: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .unstructuredTask) ?? .unspecified,
            detachedTask: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .detachedTask) ?? .unspecified,
            actorState: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .actorState) ?? .unspecified,
            globalStorage: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .globalStorage) ?? .unspecified,
            cache: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .cache) ?? .unspecified,
            objectiveC: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .objectiveC) ?? .unspecified,
            unsafeBoundary: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .unsafeBoundary) ?? .unspecified,
            continuation: try container.decodeIfPresent(OwnershipEscapeDisposition.self, forKey: .continuation) ?? .unspecified
        )
    }
}

public enum OwnershipLifetimePolicy: String, Codable, CaseIterable, Sendable {
    case lexical
    case call
    case task
    case owner
    case scene
    case document
    case application
    case process
    case explicitTerminalOperation = "explicit-terminal-operation"
    case external
    case unknown
}

public enum OwnershipZoneMode: String, Codable, CaseIterable, Sendable {
    case arcNormal = "arc-normal"
    case ownershipAware = "ownership-aware"
    case resourceStrict = "resource-strict"
    case lifetimeStrict = "lifetime-strict"
    case unsafeIsolated = "unsafe-isolated"
}

public enum OwnershipRequirementLevel: String, Codable, CaseIterable, Sendable {
    case required
}

public struct OwnershipZoneRequirements: Codable, Hashable, Sendable {
    public let explicitPublicAPIConventions: OwnershipRequirementLevel?
    public let taskOwnershipDeclarations: OwnershipRequirementLevel?
    public let compilerOwnershipEvidenceOnChange: OwnershipRequirementLevel?
    public let runtimeScenarioOnChange: String?

    public init(
        explicitPublicAPIConventions: OwnershipRequirementLevel? = nil,
        taskOwnershipDeclarations: OwnershipRequirementLevel? = nil,
        compilerOwnershipEvidenceOnChange: OwnershipRequirementLevel? = nil,
        runtimeScenarioOnChange: String? = nil
    ) {
        self.explicitPublicAPIConventions = explicitPublicAPIConventions
        self.taskOwnershipDeclarations = taskOwnershipDeclarations
        self.compilerOwnershipEvidenceOnChange = compilerOwnershipEvidenceOnChange
        self.runtimeScenarioOnChange = runtimeScenarioOnChange
    }

    public func strengthened(for mode: OwnershipZoneMode) -> OwnershipZoneRequirements {
        OwnershipZoneRequirements(
            explicitPublicAPIConventions: explicitPublicAPIConventions,
            taskOwnershipDeclarations: taskOwnershipDeclarations ?? (mode == .lifetimeStrict ? .required : nil),
            compilerOwnershipEvidenceOnChange: compilerOwnershipEvidenceOnChange ?? (mode == .unsafeIsolated ? .required : nil),
            runtimeScenarioOnChange: runtimeScenarioOnChange
        )
    }
}

public struct OwnershipZone: Codable, Hashable, Sendable {
    public let id: String
    public let paths: [String]
    public let mode: OwnershipZoneMode
    public let requirements: OwnershipZoneRequirements

    public init(
        id: String,
        paths: [String],
        mode: OwnershipZoneMode,
        requirements: OwnershipZoneRequirements = OwnershipZoneRequirements()
    ) {
        self.id = id
        self.paths = paths.sorted()
        self.mode = mode
        self.requirements = requirements.strengthened(for: mode)
    }

    private enum CodingKeys: String, CodingKey { case id, paths, mode, requirements }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            paths: try container.decode([String].self, forKey: .paths),
            mode: try container.decode(OwnershipZoneMode.self, forKey: .mode),
            requirements: try container.decodeIfPresent(OwnershipZoneRequirements.self, forKey: .requirements) ?? OwnershipZoneRequirements()
        )
    }

    public func contains(repositoryRelativePath path: String) -> Bool {
        paths.contains { Self.glob($0, matches: path) }
    }

    private static func glob(_ pattern: String, matches candidate: String) -> Bool {
        var expression = "^"
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let character = pattern[index]
            if character == "*" {
                let next = pattern.index(after: index)
                if next < pattern.endIndex, pattern[next] == "*" {
                    let afterGlobstar = pattern.index(after: next)
                    if afterGlobstar < pattern.endIndex, pattern[afterGlobstar] == "/" {
                        expression += "(?:.*/)?"
                        index = pattern.index(after: afterGlobstar)
                    } else {
                        expression += ".*"
                        index = afterGlobstar
                    }
                } else {
                    expression += "[^/]*"
                    index = next
                }
            } else if character == "?" {
                expression += "[^/]"
                index = pattern.index(after: index)
            } else {
                expression += NSRegularExpression.escapedPattern(for: String(character))
                index = pattern.index(after: index)
            }
        }
        expression += "$"
        return candidate.range(of: expression, options: .regularExpression) != nil
    }
}

public struct OwnershipContractDeclaration: Codable, Hashable, Sendable {
    public let id: String
    public let subject: OwnershipContractSubject
    public let model: OwnershipModel
    public let transfer: OwnershipTransferPolicy?
    public let escape: OwnershipEscapePolicy
    public let lifetime: OwnershipLifetimePolicy?
    public let permittedOwners: [String]
    public let forbiddenOwners: [String]

    public init(
        id: String,
        subject: OwnershipContractSubject,
        model: OwnershipModel,
        transfer: OwnershipTransferPolicy? = nil,
        escape: OwnershipEscapePolicy = OwnershipEscapePolicy(),
        lifetime: OwnershipLifetimePolicy? = nil,
        permittedOwners: [String] = [],
        forbiddenOwners: [String] = []
    ) {
        self.id = id
        self.subject = subject
        self.model = model
        self.transfer = transfer
        self.escape = escape
        self.lifetime = lifetime
        self.permittedOwners = permittedOwners.sorted()
        self.forbiddenOwners = forbiddenOwners.sorted()
    }

    private enum CodingKeys: String, CodingKey {
        case id, subject, model, transfer, escape, lifetime, permittedOwners, forbiddenOwners
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            subject: try container.decode(OwnershipContractSubject.self, forKey: .subject),
            model: try container.decode(OwnershipModel.self, forKey: .model),
            transfer: try container.decodeIfPresent(OwnershipTransferPolicy.self, forKey: .transfer),
            escape: try container.decodeIfPresent(OwnershipEscapePolicy.self, forKey: .escape) ?? OwnershipEscapePolicy(),
            lifetime: try container.decodeIfPresent(OwnershipLifetimePolicy.self, forKey: .lifetime),
            permittedOwners: try container.decodeIfPresent([String].self, forKey: .permittedOwners) ?? [],
            forbiddenOwners: try container.decodeIfPresent([String].self, forKey: .forbiddenOwners) ?? []
        )
    }
}

public enum OwnershipContractOrigin: String, Codable, CaseIterable, Sendable {
    case general
    case lifecycle
    case uniqueResource = "unique-resource"
    case cache
    case unsafeBoundary = "unsafe-boundary"
}

public struct OwnershipLifecycleRequirements: Codable, Hashable, Sendable {
    public let owner: String
    public let member: String
    public let kind: String
    public let cancellation: [String]
    public let clearing: [String]
    public let resultConsumer: String?
    public let errorConsumer: String?
    public let replacementPolicy: String?
}

public struct OwnershipResourceRequirements: Codable, Hashable, Sendable {
    public let terminalOperations: [String]
    public let destructionFallback: String?
    public let transferable: Bool
}

public struct OwnershipCacheRequirements: Codable, Hashable, Sendable {
    public let maximumCount: Int?
    public let maximumCostBytes: Int?
    public let eviction: String
    public let memoryPressureAction: String?
}

public struct NormalizedOwnershipContract: Codable, Hashable, Sendable {
    public let id: String
    public let subject: OwnershipContractSubject
    public let model: OwnershipModel
    public let transfer: OwnershipTransferPolicy?
    public let escape: OwnershipEscapePolicy
    public let lifetime: OwnershipLifetimePolicy?
    public let permittedOwners: [String]
    public let forbiddenOwners: [String]
    public let lifecycleRequirements: OwnershipLifecycleRequirements?
    public let resourceRequirements: OwnershipResourceRequirements?
    public let cacheRequirements: OwnershipCacheRequirements?
    public let origins: [OwnershipContractOrigin]
    public let contributingPolicyIDs: [String]

    public init(
        id: String,
        subject: OwnershipContractSubject,
        model: OwnershipModel,
        transfer: OwnershipTransferPolicy? = nil,
        escape: OwnershipEscapePolicy = OwnershipEscapePolicy(),
        lifetime: OwnershipLifetimePolicy? = nil,
        permittedOwners: [String] = [],
        forbiddenOwners: [String] = [],
        lifecycleRequirements: OwnershipLifecycleRequirements? = nil,
        resourceRequirements: OwnershipResourceRequirements? = nil,
        cacheRequirements: OwnershipCacheRequirements? = nil,
        origins: [OwnershipContractOrigin],
        contributingPolicyIDs: [String]
    ) {
        self.id = id
        self.subject = subject
        self.model = model
        self.transfer = transfer
        self.escape = escape
        self.lifetime = lifetime
        self.permittedOwners = permittedOwners.sorted()
        self.forbiddenOwners = forbiddenOwners.sorted()
        self.lifecycleRequirements = lifecycleRequirements
        self.resourceRequirements = resourceRequirements
        self.cacheRequirements = cacheRequirements
        self.origins = Array(Set(origins)).sorted { $0.rawValue < $1.rawValue }
        self.contributingPolicyIDs = Array(Set(contributingPolicyIDs)).sorted()
    }
}

public struct OwnershipContractRegistry: Codable, Hashable, Sendable {
    public let contracts: [NormalizedOwnershipContract]
    public let zones: [OwnershipZone]

    public init(
        contracts: [NormalizedOwnershipContract] = [],
        zones: [OwnershipZone] = []
    ) {
        self.contracts = contracts.sorted {
            ($0.subject.selectorKey, $0.id) < ($1.subject.selectorKey, $1.id)
        }
        self.zones = zones.sorted { $0.id < $1.id }
    }

    public static let empty = OwnershipContractRegistry()

    public func contracts(matchingQualifiedSymbol symbol: String) -> [NormalizedOwnershipContract] {
        contracts.filter {
            $0.subject.qualifiedSymbol == symbol ||
                $0.subject.symbol == symbol ||
                $0.subject.qualifiedSymbol.hasSuffix("." + symbol)
        }
    }

    public func zones(containingRepositoryRelativePath path: String) -> [OwnershipZone] {
        zones.filter { $0.contains(repositoryRelativePath: path) }
    }
}
