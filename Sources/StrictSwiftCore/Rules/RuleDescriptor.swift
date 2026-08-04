import Foundation

/// The strength of evidence behind a finding.
public enum EvidenceTier: String, Codable, CaseIterable, Sendable {
    /// The matched condition is mechanically proven by the declared provenance.
    case deterministic
    /// The matched condition is a review lead and must never gate CI.
    case advisory
}

/// The strongest analysis layer used to produce a finding.
public enum FindingProvenance: String, Codable, CaseIterable, Sendable {
    case syntax
    case semantic
    case compiler
    case compilerOwnership = "compiler-ownership"
    case runtimeMemory = "runtime-memory"
    case index
    case projectGraph = "project-graph"
}

/// Analysis facilities a rule may require before it can run honestly.
public enum AnalysisCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case syntax
    case semantic
    case compiler
    case compilerOwnership = "compiler-ownership"
    case runtimeMemory = "runtime-memory"
    case index
    case projectGraph = "project-graph"
    case projectEvidence = "project-evidence"
}

/// The value type accepted by a rule option.
public enum RuleOptionValueType: String, Codable, Sendable {
    case string
    case integer
    case double
    case boolean
    case stringArray = "string-array"
}

/// A configuration option declared by a rule.
public struct RuleOptionDescriptor: Codable, Hashable, Sendable {
    public let name: String
    public let type: RuleOptionValueType
    public let defaultValue: ConfigurationValue?
    public let allowedValues: [String]

    public init(
        name: String,
        type: RuleOptionValueType,
        defaultValue: ConfigurationValue? = nil,
        allowedValues: [String] = []
    ) {
        self.name = name
        self.type = type
        self.defaultValue = defaultValue
        self.allowedValues = allowedValues
    }
}

/// Whether a rule may provide a source edit.
public enum RuleFixPolicy: String, Codable, Sendable {
    case none
    case equivalentOnly = "equivalent-only"
    case reviewOnly = "review-only"
}

/// Immutable public metadata for one rule.
public struct RuleDescriptor: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let category: RuleCategory
    public let evidence: EvidenceTier
    public let provenance: FindingProvenance
    public let requiredCapabilities: Set<AnalysisCapability>
    public let defaultSeverity: DiagnosticSeverity
    public let enabledByDefault: Bool
    public let options: [RuleOptionDescriptor]
    public let fixPolicy: RuleFixPolicy
    public let applicableSourceRoles: Set<SourceRole>

    public init(
        id: String,
        name: String,
        description: String,
        category: RuleCategory,
        evidence: EvidenceTier,
        provenance: FindingProvenance,
        requiredCapabilities: Set<AnalysisCapability>,
        defaultSeverity: DiagnosticSeverity,
        enabledByDefault: Bool,
        options: [RuleOptionDescriptor] = [],
        fixPolicy: RuleFixPolicy = .none,
        applicableSourceRoles: Set<SourceRole> = Set(SourceRole.allCases)
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.category = category
        self.evidence = evidence
        self.provenance = provenance
        self.requiredCapabilities = requiredCapabilities
        self.defaultSeverity = defaultSeverity
        self.enabledByDefault = enabledByDefault
        self.options = options
        self.fixPolicy = fixPolicy
        self.applicableSourceRoles = applicableSourceRoles
    }

    public var gateable: Bool {
        evidence == .deterministic
    }
}

extension RuleDescriptor {
    private enum CodingKeys: String, CodingKey {
        case id, name, description, category, evidence, provenance, requiredCapabilities
        case defaultSeverity, enabledByDefault, options, fixPolicy
        case applicableSourceRoles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            description: try container.decode(String.self, forKey: .description),
            category: try container.decode(RuleCategory.self, forKey: .category),
            evidence: try container.decode(EvidenceTier.self, forKey: .evidence),
            provenance: try container.decode(FindingProvenance.self, forKey: .provenance),
            requiredCapabilities: Set(
                try container.decode([AnalysisCapability].self, forKey: .requiredCapabilities)
            ),
            defaultSeverity: try container.decode(DiagnosticSeverity.self, forKey: .defaultSeverity),
            enabledByDefault: try container.decode(Bool.self, forKey: .enabledByDefault),
            options: try container.decode([RuleOptionDescriptor].self, forKey: .options),
            fixPolicy: try container.decode(RuleFixPolicy.self, forKey: .fixPolicy),
            applicableSourceRoles: Set(
                try container.decodeIfPresent(
                    [SourceRole].self,
                    forKey: .applicableSourceRoles
                ) ?? SourceRole.allCases
            )
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(description, forKey: .description)
        try container.encode(category, forKey: .category)
        try container.encode(evidence, forKey: .evidence)
        try container.encode(provenance, forKey: .provenance)
        try container.encode(requiredCapabilities.sorted { $0.rawValue < $1.rawValue }, forKey: .requiredCapabilities)
        try container.encode(defaultSeverity, forKey: .defaultSeverity)
        try container.encode(enabledByDefault, forKey: .enabledByDefault)
        try container.encode(options.sorted { $0.name < $1.name }, forKey: .options)
        try container.encode(fixPolicy, forKey: .fixPolicy)
        try container.encode(
            applicableSourceRoles.sorted { $0.rawValue < $1.rawValue },
            forKey: .applicableSourceRoles
        )
    }
}

/// Why a rule abstained from an analysis run.
public struct SkippedRule: Codable, Hashable, Sendable {
    public let ruleId: String
    public let missingCapabilities: Set<AnalysisCapability>
    public let reason: String

    public init(ruleId: String, missingCapabilities: Set<AnalysisCapability>, reason: String) {
        self.ruleId = ruleId
        self.missingCapabilities = missingCapabilities
        self.reason = reason
    }
}

extension SkippedRule {
    private enum CodingKeys: String, CodingKey {
        case ruleId, missingCapabilities, reason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            ruleId: try container.decode(String.self, forKey: .ruleId),
            missingCapabilities: Set(
                try container.decode([AnalysisCapability].self, forKey: .missingCapabilities)
            ),
            reason: try container.decode(String.self, forKey: .reason)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ruleId, forKey: .ruleId)
        try container.encode(
            missingCapabilities.sorted { $0.rawValue < $1.rawValue },
            forKey: .missingCapabilities
        )
        try container.encode(reason, forKey: .reason)
    }
}

public enum RuleRegistryError: Error, LocalizedError, Equatable {
    case invalidIdentifier(String)
    case duplicateIdentifier(String)
    case duplicateRuleType(String)

    public var errorDescription: String? {
        switch self {
        case .invalidIdentifier(let id):
            return "Rule ID '\(id)' must use lowercase kebab-case."
        case .duplicateIdentifier(let id):
            return "Rule ID '\(id)' is registered more than once."
        case .duplicateRuleType(let type):
            return "Rule type '\(type)' is registered more than once."
        }
    }
}

/// Validated, immutable rule registry used by the engine and documentation.
public struct RuleRegistry: Sendable {
    public let rules: [Rule]
    public let descriptors: [RuleDescriptor]
    private let descriptorsByIdentifier: [String: RuleDescriptor]

    public init(rules: [Rule]) throws {
        var identifiers = Set<String>()
        var typeNames = Set<String>()
        var descriptors: [RuleDescriptor] = []

        for rule in rules {
            let typeName = String(reflecting: type(of: rule))
            guard typeNames.insert(typeName).inserted else {
                throw RuleRegistryError.duplicateRuleType(typeName)
            }

            guard Self.isKebabCase(rule.id) else {
                throw RuleRegistryError.invalidIdentifier(rule.id)
            }
            guard identifiers.insert(rule.id).inserted else {
                throw RuleRegistryError.duplicateIdentifier(rule.id)
            }
            descriptors.append(rule.descriptor)
        }

        self.rules = rules
        self.descriptors = descriptors.sorted { $0.id < $1.id }
        self.descriptorsByIdentifier = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.id, $0) })
    }

    public func descriptor(for identifier: String) -> RuleDescriptor? {
        descriptorsByIdentifier[identifier]
    }

    public var fingerprint: String {
        descriptors.map { descriptor in
            let capabilities = descriptor.requiredCapabilities.map(\.rawValue).sorted().joined(separator: ",")
            let options = descriptor.options
                .sorted { $0.name < $1.name }
                .map { option in
                    "\(option.name)=\(option.type.rawValue)=\(option.defaultValue?.asString ?? "")=\(option.allowedValues.sorted().joined(separator: ","))"
                }
                .joined(separator: ";")
            return [
                descriptor.id,
                descriptor.name,
                descriptor.description,
                descriptor.category.rawValue,
                descriptor.evidence.rawValue,
                descriptor.provenance.rawValue,
                capabilities,
                descriptor.defaultSeverity.rawValue,
                String(descriptor.enabledByDefault),
                descriptor.fixPolicy.rawValue,
                descriptor.applicableSourceRoles.map(\.rawValue).sorted().joined(separator: ","),
                options
            ].joined(separator: ":")
        }.joined(separator: "|")
    }

    private static func isKebabCase(_ identifier: String) -> Bool {
        guard !identifier.isEmpty,
              identifier.first?.isLowercase == true,
              let last = identifier.last,
              last.isLetter || last.isNumber else {
            return false
        }
        return identifier.allSatisfy { character in
            character.isLowercase || character.isNumber || character == "-"
        } && !identifier.contains("--")
    }
}

/// Central v2 evidence policy. Heuristic families default to advisory.
enum RuleCatalog {
    private static let deterministicSyntax: Set<String> = [
        "force-unwrap", "force-try", "force-cast", "fatal-error",
        "print-in-production", "unimplemented-code", "unsafe-documentation",
        "cyclomatic-complexity", "nesting-depth", "function-length",
        "optional-chaining-depth", "async-test-timeout"
    ]

    private static let deterministicProjectGraph: Set<String> = [
        "circular-dependency", "layered-dependencies", "module-boundary",
        "import-direction", "foundation-in-core", "file-family-drift"
    ]

    private static let deterministicProjectEvidence: Set<String> = [
        "apple-build-configuration", "apple-bundle-resource",
        "apple-persistence-configuration", "apple-privacy-metadata",
        "apple-target-capability", "strict-memory-safety-disabled"
    ]

    private static let deterministicSemantic: Set<String> = [
        "insecure-crypto"
    ]

    private static let advisoryProjectGraph: Set<String> = [
        "code-duplication", "coupling-metrics", "dead-code", "file-fragmentation"
    ]

    /// These rule families are valid CI gates only when backed by compiler diagnostics.
    /// The engine abstains until a compiler capability provider is present.
    private static let deterministicCompiler: Set<String> = [
        "actor-isolation", "non-sendable-capture", "data-race", "exclusive-access",
        "main-thread-ui", "mutable-static", "global-state", "main-actor-blocking",
        "critical-section-await", "deprecated-api", "api-availability",
        "app-extension-api"
    ]

    private static let reviewOnlyFixes: Set<String> = [
        "actor-reentrancy-issue", "combine-retain-cycle", "dead-code",
        "force-cast", "force-try", "force-unwrap", "print-in-production", "resource-leak",
        "swallowed-error", "unowned-async", "weak-delegate"
    ]

    private static let testOnlyRules: Set<String> = [
        "assertion-coverage", "async-test-timeout", "deterministic-code",
        "flaky-test-pattern", "test-isolation"
    ]

    private static let productionOnlyRules: Set<String> = [
        "print-in-production"
    ]

    /// Options already accepted by the v1 rules. Schema v2 rejects any other key.
    private static let knownOptions: [RuleOptionDescriptor] = {
        let integers = [
            "maxAccessorLength", "maxAfferentCoupling", "maxArrayLiteralSize",
            "maxClosureCaptureCount", "maxCognitiveComplexity", "maxComplexity",
            "maxComplexityScore", "maxConcurrentAccess", "maxCyclomaticComplexity", "maxDependencies",
            "maxDependencyDepth", "maxEfferentCoupling", "maxFileComplexity", "maxFileLength", "maxFileLines",
            "maxFunctionLength", "maxFunctionsPerFile", "maxGodClasses", "maxImportsPerFile",
            "maxInheritanceDepth", "maxLines", "maxLoopAllocations", "maxMethodLines", "maxMethods",
            "maxModuleDependencies", "maxNestingDepth", "maxProperties", "maxPropertyComplexity",
            "maxComplexityInHotPath", "maxNestingInHotPath", "maxLengthInHotPath",
            "maxRetainsInLoop", "maxStructSize", "maxDepth", "minimumTokens",
            "minimumStatements", "maxCandidatesPerRegion", "minimumExceededMetrics"
        ].map { RuleOptionDescriptor(name: $0, type: .integer) }
        let booleans = [
            "allowCapturingSelf", "allowCycles", "allowInternalDependencies", "allowLayerCrossing",
            "allowTestImports", "allowWeakReferences", "checkAccessors", "checkArrayGrowth",
            "checkArrayOperations", "checkClosureAllocation", "checkClosureCaptures", "checkCyclicDependencies",
            "checkHigherOrderFunctions", "checkHotPaths", "checkInOutParameters", "checkInheritance",
            "checkInitializers", "checkLawOfDemeter", "checkLongMethods", "checkLoopStructCopies",
            "checkMultipleResponsibilities", "checkMutableGlobalState", "checkOptionalChaining", "checkParameterStructCopies",
            "checkPrimitives", "checkPropertyAccess", "checkPropertyStructCopies", "checkRedundantImports",
            "checkReturnValueStructCopies", "checkStringConcatenation", "cognitiveComplexityEnabled",
            "countClosureNesting", "countSwitchCases", "detectCircularDependencies", "enforceLayering",
            "enforceStrictLayering", "excludeComments", "excludeEmptyLines", "excludeGenerated",
            "excludeTestFunctions", "flagAsyncInHotPath", "flagHeapAllocations", "halsteadMetricsEnabled",
            "treatOpenAsEntryPoint", "treatPublicAsEntryPoint", "compareAcrossModules",
            "analyzeTests", "requireHotPathAnnotation"
        ].map { RuleOptionDescriptor(name: $0, type: .boolean) }
        let arrays = [
            "allowedCrossLayers", "allowedLayerViolations", "forbiddenImportPatterns", "forbiddenImports",
            "forbiddenModules", "mvvmModelModules", "mvvmViewModelModules", "mvvmViewModules",
            "entryPointAttributes", "entryPointFilePatterns", "ignoredPatterns", "ignoredPrefixes",
            "restrictedPathComponents", "prohibitedCryptoAPIs", "sourceLayerMappings",
            "moduleLayerMappings", "forbiddenLayerDependencies", "sourceModuleMappings",
            "forbiddenModuleDependencies", "operations", "requiredBuildSettings",
            "requiredEntitlements", "requiredInfoPlistValues", "requiredICloudContainers",
            "requiredAppGroups", "requiredBackgroundModes", "requiredNonEmptyInfoPlistKeys",
            "requiredPrivacyAccessedAPITypes", "requiredResources", "requiredPersistenceFacts"
        ].map { RuleOptionDescriptor(name: $0, type: .stringArray) }
        let strings = [
            "architecturePattern", "minimumConfidence", "policyType", "mode"
        ].map { RuleOptionDescriptor(name: $0, type: .string) }
        let doubles = [
            "instabilityThreshold", "maxAverageComplexity", "maxAverageNesting",
            "maxSleepSeconds", "maxTimeoutSeconds", "minimumStructuralSimilarity",
            "minimumBehavioralSimilarity"
        ].map {
            RuleOptionDescriptor(name: $0, type: .double)
        }
        return (integers + booleans + arrays + strings + doubles).sorted { $0.name < $1.name }
    }()

    private static let optionNamesByRuleID: [String: Set<String>] = [
        "apple-build-configuration": ["requiredBuildSettings"],
        "apple-bundle-resource": ["requiredResources"],
        "apple-persistence-configuration": ["requiredPersistenceFacts"],
        "apple-privacy-metadata": [
            "requiredNonEmptyInfoPlistKeys", "requiredPrivacyAccessedAPITypes"
        ],
        "apple-target-capability": [
            "requiredAppGroups", "requiredBackgroundModes", "requiredEntitlements",
            "requiredICloudContainers", "requiredInfoPlistValues"
        ],
        "arc-churn": [
            "checkArrayOperations", "checkClosureCaptures", "checkHigherOrderFunctions", "checkHotPaths",
            "checkOptionalChaining", "checkPropertyAccess", "maxRetainsInLoop", "requireHotPathAnnotation"
        ],
        "async-test-timeout": ["maxSleepSeconds", "maxTimeoutSeconds"],
        "coupling-metrics": ["instabilityThreshold", "maxAfferentCoupling", "maxEfferentCoupling"],
        "code-duplication": [
            "minimumTokens", "minimumStatements", "minimumStructuralSimilarity",
            "minimumBehavioralSimilarity", "compareAcrossModules", "analyzeTests",
            "excludeGenerated", "maxCandidatesPerRegion"
        ],
        "circular-dependency": ["sourceModuleMappings"],
        "cyclomatic-complexity": [
            "checkAccessors", "checkInitializers", "excludeGenerated", "excludeTestFunctions",
            "ignoreSingleSwitchMappings", "maxComplexity"
        ],
        "dead-code": [
            "entryPointAttributes", "entryPointFilePatterns", "ignoredPatterns", "ignoredPrefixes", "minimumConfidence",
            "mode", "treatOpenAsEntryPoint", "treatPublicAsEntryPoint"
        ],
        "escaping-reference": ["allowCapturingSelf", "allowWeakReferences", "maxClosureCaptureCount"],
        "exclusive-access": ["checkInOutParameters", "checkMutableGlobalState", "maxConcurrentAccess"],
        "foundation-in-core": ["forbiddenModules", "restrictedPathComponents"],
        "function-length": [
            "checkAccessors", "checkInitializers", "excludeGenerated", "excludeTestFunctions", "maxFunctionLength"
        ],
        "god-class": [
            "maxDependencies", "maxLines", "maxMethods", "maxProperties", "minimumExceededMetrics"
        ],
        "hot-path-validation": [
            "flagAsyncInHotPath", "flagHeapAllocations", "maxComplexityInHotPath",
            "maxLengthInHotPath", "maxNestingInHotPath"
        ],
        "import-direction": [
            "allowTestImports", "forbiddenImportPatterns", "forbiddenImports", "maxImportsPerFile"
        ],
        "insecure-crypto": ["prohibitedCryptoAPIs"],
        "large-value-type": ["maxStructSize"],
        "layered-dependencies": [
            "forbiddenLayerDependencies", "moduleLayerMappings", "sourceLayerMappings"
        ],
        "module-boundary": [
            "forbiddenModuleDependencies", "forbiddenModules", "maxModuleDependencies",
            "sourceModuleMappings"
        ],
        "nesting-depth": ["countClosureNesting", "countSwitchCases", "excludeTestFunctions", "maxNestingDepth"],
        "optional-chaining-depth": ["maxDepth"],
        "repeated-allocation": [
            "checkArrayGrowth", "checkClosureAllocation", "checkStringConcatenation", "maxArrayLiteralSize",
            "maxLoopAllocations"
        ],
        "swiftui-view-body-complexity": ["maxComplexity"],
        "unsafe-documentation": ["operations"]
    ]

    private static let optionDefaultsByRuleID: [String: [String: ConfigurationValue]] = [
        "apple-build-configuration": ["requiredBuildSettings": .stringArrayValue([])],
        "apple-bundle-resource": ["requiredResources": .stringArrayValue([])],
        "apple-persistence-configuration": ["requiredPersistenceFacts": .stringArrayValue([])],
        "apple-privacy-metadata": [
            "requiredNonEmptyInfoPlistKeys": .stringArrayValue([]),
            "requiredPrivacyAccessedAPITypes": .stringArrayValue([])
        ],
        "apple-target-capability": [
            "requiredAppGroups": .stringArrayValue([]),
            "requiredBackgroundModes": .stringArrayValue([]),
            "requiredEntitlements": .stringArrayValue([]),
            "requiredICloudContainers": .stringArrayValue([]),
            "requiredInfoPlistValues": .stringArrayValue([])
        ],
        "arc-churn": [
            "checkArrayOperations": .booleanValue(true),
            "checkClosureCaptures": .booleanValue(false),
            "checkHigherOrderFunctions": .booleanValue(false),
            "checkHotPaths": .booleanValue(true),
            "checkOptionalChaining": .booleanValue(false),
            "checkPropertyAccess": .booleanValue(false),
            "maxRetainsInLoop": .integerValue(10),
            "requireHotPathAnnotation": .booleanValue(true)
        ],
        "async-test-timeout": [
            "maxSleepSeconds": .doubleValue(5),
            "maxTimeoutSeconds": .doubleValue(30)
        ],
        "coupling-metrics": [
            "instabilityThreshold": .doubleValue(0.8),
            "maxAfferentCoupling": .integerValue(15),
            "maxEfferentCoupling": .integerValue(12)
        ],
        "code-duplication": [
            "minimumTokens": .integerValue(50),
            "minimumStatements": .integerValue(6),
            "minimumStructuralSimilarity": .doubleValue(0.82),
            "minimumBehavioralSimilarity": .doubleValue(0.80),
            "compareAcrossModules": .booleanValue(false),
            "analyzeTests": .booleanValue(true),
            "excludeGenerated": .booleanValue(true),
            "maxCandidatesPerRegion": .integerValue(64)
        ],
        "circular-dependency": ["sourceModuleMappings": .stringArrayValue([])],
        "cyclomatic-complexity": [
            "checkAccessors": .booleanValue(false),
            "checkInitializers": .booleanValue(true),
            "excludeGenerated": .booleanValue(true),
            "excludeTestFunctions": .booleanValue(true),
            "ignoreSingleSwitchMappings": .booleanValue(true),
            "maxComplexity": .integerValue(10)
        ],
        "dead-code": ["minimumConfidence": .stringValue("high")],
        "escaping-reference": [
            "allowCapturingSelf": .booleanValue(false),
            "allowWeakReferences": .booleanValue(true),
            "maxClosureCaptureCount": .integerValue(5)
        ],
        "exclusive-access": [
            "checkInOutParameters": .booleanValue(true),
            "checkMutableGlobalState": .booleanValue(true),
            "maxConcurrentAccess": .integerValue(1)
        ],
        "foundation-in-core": [
            "forbiddenModules": .stringArrayValue([]),
            "restrictedPathComponents": .stringArrayValue([])
        ],
        "function-length": [
            "checkAccessors": .booleanValue(false),
            "checkInitializers": .booleanValue(true),
            "excludeGenerated": .booleanValue(true),
            "excludeTestFunctions": .booleanValue(true),
            "maxFunctionLength": .integerValue(50)
        ],
        "god-class": [
            "maxDependencies": .integerValue(10),
            "maxLines": .integerValue(200),
            "maxMethods": .integerValue(15),
            "maxProperties": .integerValue(15),
            "minimumExceededMetrics": .integerValue(2)
        ],
        "hot-path-validation": [
            "flagAsyncInHotPath": .booleanValue(true),
            "flagHeapAllocations": .booleanValue(true),
            "maxComplexityInHotPath": .integerValue(5),
            "maxLengthInHotPath": .integerValue(30),
            "maxNestingInHotPath": .integerValue(3)
        ],
        "import-direction": [
            "allowTestImports": .booleanValue(true),
            "forbiddenImportPatterns": .stringArrayValue([]),
            "forbiddenImports": .stringArrayValue([])
        ],
        "insecure-crypto": ["prohibitedCryptoAPIs": .stringArrayValue([])],
        "large-value-type": ["maxStructSize": .integerValue(256)],
        "layered-dependencies": [
            "forbiddenLayerDependencies": .stringArrayValue([]),
            "moduleLayerMappings": .stringArrayValue([]),
            "sourceLayerMappings": .stringArrayValue([])
        ],
        "module-boundary": [
            "forbiddenModuleDependencies": .stringArrayValue([]),
            "forbiddenModules": .stringArrayValue([]),
            "sourceModuleMappings": .stringArrayValue([])
        ],
        "nesting-depth": [
            "countClosureNesting": .booleanValue(false),
            "countSwitchCases": .booleanValue(false),
            "excludeTestFunctions": .booleanValue(true),
            "maxNestingDepth": .integerValue(5)
        ],
        "optional-chaining-depth": ["maxDepth": .integerValue(4)],
        "repeated-allocation": [
            "checkArrayGrowth": .booleanValue(true),
            "checkClosureAllocation": .booleanValue(true),
            "checkStringConcatenation": .booleanValue(true),
            "maxArrayLiteralSize": .integerValue(10),
            "maxLoopAllocations": .integerValue(3)
        ],
        "swiftui-view-body-complexity": ["maxComplexity": .integerValue(10)],
        "unsafe-documentation": [
            "operations": .stringArrayValue([
                "force-cast", "force-try", "force-unwrap", "unsafe-bit-cast",
                "unsafe-pointer", "unsafely-unwrapped"
            ])
        ]
    ]

    private static let allowedOptionValuesByRuleID: [String: [String: [String]]] = [
        "dead-code": [
            "minimumConfidence": ["low", "medium", "high"],
            "mode": ["library", "executable", "hybrid"]
        ],
        "unsafe-documentation": [
            "operations": [
                "force-cast", "force-try", "force-unwrap", "unsafe-bit-cast",
                "unsafe-pointer", "unsafely-unwrapped"
            ]
        ]
    ]

    static func descriptor(for rule: Rule) -> RuleDescriptor {
        let evidence: EvidenceTier
        let provenance: FindingProvenance
        let capabilities: Set<AnalysisCapability>

        if deterministicSyntax.contains(rule.id) {
            evidence = .deterministic
            provenance = .syntax
            capabilities = [.syntax]
        } else if deterministicProjectEvidence.contains(rule.id) {
            evidence = .deterministic
            provenance = .projectGraph
            capabilities = [.projectEvidence]
        } else if deterministicProjectGraph.contains(rule.id) {
            evidence = .deterministic
            provenance = .projectGraph
            capabilities = [.syntax, .projectGraph]
        } else if deterministicSemantic.contains(rule.id) {
            evidence = .deterministic
            provenance = .semantic
            capabilities = [.semantic]
        } else if deterministicCompiler.contains(rule.id) {
            evidence = .deterministic
            provenance = .compiler
            capabilities = [.compiler]
        } else if advisoryProjectGraph.contains(rule.id) {
            evidence = .advisory
            provenance = .projectGraph
            capabilities = [.syntax, .projectGraph]
        } else {
            evidence = .advisory
            provenance = .syntax
            capabilities = [.syntax]
        }

        let applicableRoles: Set<SourceRole>
        if testOnlyRules.contains(rule.id) {
            applicableRoles = [.test]
        } else if productionOnlyRules.contains(rule.id) {
            applicableRoles = [.production]
        } else {
            applicableRoles = Set(SourceRole.allCases)
        }

        return RuleDescriptor(
            id: rule.id,
            name: rule.name,
            description: rule.description,
            category: rule.category,
            evidence: evidence,
            provenance: provenance,
            requiredCapabilities: capabilities,
            defaultSeverity: rule.defaultSeverity,
            // v2 keeps review leads opt-in. The standard/default run is a
            // bounded deterministic analyzer; profiles or rule settings may
            // explicitly enable advisory families without making them gates.
            enabledByDefault: (
                evidence == .deterministic ||
                rule.id == "code-duplication" ||
                rule.id == "file-fragmentation"
            ) &&
                rule.enabledByDefault,
            options: knownOptions
                .filter { optionNamesByRuleID[rule.id, default: []].contains($0.name) }
                .map { option in
                    RuleOptionDescriptor(
                        name: option.name,
                        type: option.type,
                        defaultValue: optionDefaultsByRuleID[rule.id]?[option.name],
                        allowedValues: allowedOptionValuesByRuleID[rule.id]?[option.name] ?? []
                    )
                },
            fixPolicy: reviewOnlyFixes.contains(rule.id) ? .reviewOnly : .none,
            applicableSourceRoles: applicableRoles
        )
    }
}

/// Parsing and matching for explicit module/layer policies.
///
/// The accepted forms are intentionally small and deterministic:
/// - mappings: `pattern=name`
/// - directed edges: `source->destination`
///
/// Configuration validation rejects malformed entries before analysis starts.
enum ConfiguredDependencyPolicy {
    struct Mapping: Hashable, Sendable {
        let pattern: String
        let name: String
    }

    struct Edge: Hashable, Sendable {
        let source: String
        let destination: String
    }

    static func mappings(from values: [String]) -> [Mapping] {
        values.compactMap { value in
            guard let separator = value.firstIndex(of: "=") else { return nil }
            let pattern = String(value[..<separator]).trimmingCharacters(in: .whitespaces)
            let name = String(value[value.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            guard !pattern.isEmpty, !name.isEmpty else { return nil }
            return Mapping(pattern: pattern, name: name)
        }
    }

    static func edges(from values: [String]) -> Set<Edge> {
        Set(values.compactMap { value in
            guard let separator = value.range(of: "->") else { return nil }
            let source = String(value[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces)
            let destination = String(value[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !source.isEmpty, !destination.isEmpty else { return nil }
            return Edge(source: source, destination: destination)
        })
    }

    static func mappedPath(
        for file: URL,
        relativeTo projectRoot: URL,
        mappings: [Mapping]
    ) -> String? {
        let absolutePath = file.standardizedFileURL.path
        let rootPath = projectRoot.standardizedFileURL.path
        let relativePath: String
        if absolutePath == rootPath {
            relativePath = ""
        } else if absolutePath.hasPrefix(rootPath + "/") {
            relativePath = String(absolutePath.dropFirst(rootPath.count + 1))
        } else {
            relativePath = absolutePath
        }

        return mappings.first { mapping in
            glob(mapping.pattern, matches: relativePath) || glob(mapping.pattern, matches: absolutePath)
        }?.name
    }

    static func mappedModule(_ module: String, mappings: [Mapping]) -> String? {
        mappings.first { glob($0.pattern, matches: module) }?.name
    }

    static func matches(pattern: String, candidate: String) -> Bool {
        glob(pattern, matches: candidate)
    }

    static func isValidMapping(_ value: String) -> Bool {
        guard value.filter({ $0 == "=" }).count == 1,
              let separator = value.firstIndex(of: "=") else {
            return false
        }
        return !value[..<separator].trimmingCharacters(in: .whitespaces).isEmpty &&
            !value[value.index(after: separator)...].trimmingCharacters(in: .whitespaces).isEmpty
    }

    static func isValidEdge(_ value: String) -> Bool {
        guard value.components(separatedBy: "->").count == 2,
              let separator = value.range(of: "->") else {
            return false
        }
        return !value[..<separator.lowerBound].trimmingCharacters(in: .whitespaces).isEmpty &&
            !value[separator.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func glob(_ pattern: String, matches candidate: String) -> Bool {
        var expressionFragments = ["^"]
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let character = pattern[index]
            if character == "*" {
                let next = pattern.index(after: index)
                if next < pattern.endIndex, pattern[next] == "*" {
                    let afterGlobstar = pattern.index(after: next)
                    if afterGlobstar < pattern.endIndex, pattern[afterGlobstar] == "/" {
                        // `**/` spans zero or more complete path components.
                        expressionFragments.append("(?:.*/)?")
                        index = pattern.index(after: afterGlobstar)
                    } else {
                        expressionFragments.append(".*")
                        index = afterGlobstar
                    }
                } else {
                    expressionFragments.append("[^/]*")
                    index = next
                }
            } else if character == "?" {
                expressionFragments.append("[^/]")
                index = pattern.index(after: index)
            } else {
                expressionFragments.append(
                    NSRegularExpression.escapedPattern(for: String(character))
                )
                index = pattern.index(after: index)
            }
        }
        expressionFragments.append("$")

        let expression = expressionFragments.joined()
        guard let regularExpression = try? NSRegularExpression(pattern: expression) else {
            return false
        }
        let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
        return regularExpression.firstMatch(in: candidate, range: range) != nil
    }
}
