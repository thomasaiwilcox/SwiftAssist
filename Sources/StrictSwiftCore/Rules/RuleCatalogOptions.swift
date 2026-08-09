extension RuleCatalog {
    /// One declaration binds every accepted option to its type, runtime
    /// default, and finite value domain. Keeping these facts together prevents
    /// a rule from publishing a name that is silently dropped by a parallel
    /// type/default table.
    static let optionsByRuleID: [String: [RuleOptionDescriptor]] = [
        "apple-build-configuration": [
            .stringArray("requiredBuildSettings", defaultValue: []),
        ],
        "apple-bundle-resource": [
            .stringArray("requiredResources", defaultValue: []),
        ],
        "apple-persistence-configuration": [
            .stringArray("requiredPersistenceFacts", defaultValue: []),
        ],
        "apple-privacy-metadata": [
            .stringArray("requiredNonEmptyInfoPlistKeys", defaultValue: []),
            .stringArray("requiredPrivacyAccessedAPITypes", defaultValue: []),
        ],
        "apple-target-capability": [
            .stringArray("requiredAppGroups", defaultValue: []),
            .stringArray("requiredBackgroundModes", defaultValue: []),
            .stringArray("requiredEntitlements", defaultValue: []),
            .stringArray("requiredICloudContainers", defaultValue: []),
            .stringArray("requiredInfoPlistValues", defaultValue: []),
        ],
        "arc-churn": [
            .boolean("checkArrayOperations", defaultValue: true),
            .boolean("checkClosureCaptures", defaultValue: false),
            .boolean("checkHigherOrderFunctions", defaultValue: false),
            .boolean("checkHotPaths", defaultValue: true),
            .boolean("checkOptionalChaining", defaultValue: false),
            .boolean("checkPropertyAccess", defaultValue: false),
            .integer("maxRetainsInLoop", defaultValue: 10),
            .boolean("requireHotPathAnnotation", defaultValue: true),
        ],
        "async-test-timeout": [
            .double("maxSleepSeconds", defaultValue: 5),
            .double("maxTimeoutSeconds", defaultValue: 30),
        ],
        "assertion-coverage": [
            .stringArray("assertionFunctionNames", defaultValue: []),
        ],
        "circular-dependency": [
            .stringArray("sourceModuleMappings", defaultValue: []),
        ],
        "code-duplication": [
            .boolean("analyzeFuzzyTestMatches", defaultValue: false),
            .boolean("analyzeTests", defaultValue: true),
            .boolean("compareAcrossModules", defaultValue: false),
            .boolean("excludeGenerated", defaultValue: true),
            .integer("maxCandidatesPerRegion", defaultValue: 64),
            .double("minimumBehavioralSimilarity", defaultValue: 0.80),
            .integer("minimumStatements", defaultValue: 6),
            .double("minimumStructuralSimilarity", defaultValue: 0.82),
            .integer("minimumTokens", defaultValue: 50),
        ],
        "container-in-loop": [
            .boolean("requireHotPathAnnotation", defaultValue: true),
        ],
        "coupling-metrics": [
            .double("instabilityThreshold", defaultValue: 0.8),
            .integer("maxAfferentCoupling", defaultValue: 15),
            .integer("maxEfferentCoupling", defaultValue: 12),
        ],
        "cyclomatic-complexity": [
            .boolean("checkAccessors", defaultValue: false),
            .boolean("checkInitializers", defaultValue: true),
            .boolean("excludeGenerated", defaultValue: true),
            .boolean("excludeTestFunctions", defaultValue: true),
            .boolean("ignoreSingleSwitchMappings", defaultValue: true),
            .integer("maxComplexity", defaultValue: 10),
        ],
        "dead-code": [
            .stringArray("entryPointAttributes"),
            .stringArray("entryPointFilePatterns"),
            .stringArray("ignoredPatterns"),
            .stringArray("ignoredPrefixes"),
            .string(
                "minimumConfidence",
                defaultValue: "high",
                allowedValues: ["low", "medium", "high"]
            ),
            .string("mode", allowedValues: ["library", "executable", "hybrid"]),
            .boolean("treatOpenAsEntryPoint"),
            .boolean("treatPublicAsEntryPoint"),
        ],
        "escaping-reference": [
            .boolean("allowCapturingSelf", defaultValue: false),
            .boolean("allowWeakReferences", defaultValue: true),
            .integer("maxClosureCaptureCount", defaultValue: 5),
        ],
        "foundation-in-core": [
            .stringArray("forbiddenModules", defaultValue: []),
            .stringArray("restrictedPathComponents", defaultValue: []),
        ],
        "file-length": [
            .boolean("excludeGenerated", defaultValue: true),
            .integer("maxFileLength", defaultValue: 400),
        ],
        "function-length": [
            .boolean("checkAccessors", defaultValue: false),
            .boolean("checkInitializers", defaultValue: true),
            .boolean("excludeGenerated", defaultValue: true),
            .boolean("excludeTestFunctions", defaultValue: true),
            .integer("maxFunctionLength", defaultValue: 50),
        ],
        "god-class": [
            .integer("maxDependencies", defaultValue: 10),
            .integer("maxLines", defaultValue: 200),
            .integer("maxMethods", defaultValue: 15),
            .integer("maxProperties", defaultValue: 15),
            .integer("minimumExceededMetrics", defaultValue: 2),
        ],
        "hot-path-validation": [
            .boolean("flagAsyncInHotPath", defaultValue: true),
            .boolean("flagHeapAllocations", defaultValue: true),
            .integer("maxComplexityInHotPath", defaultValue: 5),
            .integer("maxLengthInHotPath", defaultValue: 30),
            .integer("maxNestingInHotPath", defaultValue: 3),
        ],
        "import-direction": [
            .boolean("allowTestImports", defaultValue: true),
            .stringArray("forbiddenImportPatterns", defaultValue: []),
            .stringArray("forbiddenImports", defaultValue: []),
            .integer("maxImportsPerFile"),
        ],
        "insecure-crypto": [
            .stringArray("prohibitedCryptoAPIs", defaultValue: []),
        ],
        "large-value-type": [
            .integer("maxStructSize", defaultValue: 256),
            .boolean("requireHotPathAnnotation", defaultValue: true),
        ],
        "layered-dependencies": [
            .stringArray("forbiddenLayerDependencies", defaultValue: []),
            .stringArray("moduleLayerMappings", defaultValue: []),
            .stringArray("sourceLayerMappings", defaultValue: []),
        ],
        "module-boundary": [
            .stringArray("forbiddenModuleDependencies", defaultValue: []),
            .stringArray("forbiddenModules", defaultValue: []),
            .integer("maxModuleDependencies"),
            .stringArray("sourceModuleMappings", defaultValue: []),
        ],
        "nesting-depth": [
            .boolean("countClosureNesting", defaultValue: false),
            .boolean("countSwitchCases", defaultValue: false),
            .boolean("excludeTestFunctions", defaultValue: true),
            .integer("maxNestingDepth", defaultValue: 5),
        ],
        "optional-chaining-depth": [
            .integer("maxDepth", defaultValue: 4),
        ],
        "parameter-count": [
            .boolean("checkInitializers", defaultValue: true),
            .boolean("excludeTestFunctions", defaultValue: true),
            .integer("maxParameterCount", defaultValue: 5),
        ],
        "protocol-existential": [
            .boolean("requireHotPathAnnotation", defaultValue: true),
        ],
        "repeated-allocation": [
            .boolean("checkArrayGrowth", defaultValue: true),
            .boolean("checkClosureAllocation", defaultValue: true),
            .boolean("checkStringConcatenation", defaultValue: true),
            .integer("maxArrayLiteralSize", defaultValue: 10),
            .integer("maxLoopAllocations", defaultValue: 3),
        ],
        "swiftui-view-body-complexity": [
            .integer("maxComplexity", defaultValue: 10),
        ],
        "unsafe-documentation": [
            .stringArray(
                "operations",
                defaultValue: UnsafeDocumentedOperation.defaults,
                allowedValues: UnsafeDocumentedOperation.defaults
            ),
        ],
    ]
}

private extension RuleOptionDescriptor {
    static func boolean(
        _ name: String,
        defaultValue: Bool? = nil
    ) -> RuleOptionDescriptor {
        RuleOptionDescriptor(
            name: name,
            type: .boolean,
            defaultValue: defaultValue.map(ConfigurationValue.booleanValue)
        )
    }

    static func integer(
        _ name: String,
        defaultValue: Int? = nil
    ) -> RuleOptionDescriptor {
        RuleOptionDescriptor(
            name: name,
            type: .integer,
            defaultValue: defaultValue.map(ConfigurationValue.integerValue)
        )
    }

    static func double(
        _ name: String,
        defaultValue: Double? = nil
    ) -> RuleOptionDescriptor {
        RuleOptionDescriptor(
            name: name,
            type: .double,
            defaultValue: defaultValue.map(ConfigurationValue.doubleValue)
        )
    }

    static func string(
        _ name: String,
        defaultValue: String? = nil,
        allowedValues: [String] = []
    ) -> RuleOptionDescriptor {
        RuleOptionDescriptor(
            name: name,
            type: .string,
            defaultValue: defaultValue.map(ConfigurationValue.stringValue),
            allowedValues: allowedValues
        )
    }

    static func stringArray(
        _ name: String,
        defaultValue: [String]? = nil,
        allowedValues: [String] = []
    ) -> RuleOptionDescriptor {
        RuleOptionDescriptor(
            name: name,
            type: .stringArray,
            defaultValue: defaultValue.map(ConfigurationValue.stringArrayValue),
            allowedValues: allowedValues
        )
    }
}
