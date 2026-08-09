import Foundation

extension Configuration {
    /// Validate configuration
    public func validate() throws {
        guard schema == Self.currentSchemaVersion else {
            throw ConfigurationError.unsupportedSchemaVersion(schema)
        }
        guard maxJobs > 0 else {
            throw ConfigurationError.invalidMaxJobs
        }
        try baseline?.validate()

        // Validate include/exclude patterns
        for pattern in include + exclude {
            guard !pattern.isEmpty else {
                throw ConfigurationError.emptyPattern
            }
        }
        if let compilerEvidence,
           compilerEvidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ConfigurationError.invalidCompilerEvidencePath
        }
        if let semanticBuildPath,
           semanticBuildPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ConfigurationError.invalidSemanticBuildPath
        }
        if let projectEvidence,
           projectEvidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ConfigurationError.invalidProjectEvidencePath
        }

        // Validate advanced configuration
        try validateAdvancedConfiguration()
        try validateCategoryOptions()
        try validateRuleIdentifiersAndOptions()
        try recomposition.validate()
    }

    /// Resolves the configured SwiftPM scratch/build directory without
    /// requiring it to exist. Builds may be produced after configuration is loaded.
    func resolvedSemanticBuildPath(projectRoot: URL) -> URL? {
        guard let semanticBuildPath else { return nil }
        let url = NSString(string: semanticBuildPath).isAbsolutePath
            ? URL(fileURLWithPath: semanticBuildPath, isDirectory: true)
            : projectRoot.appendingPathComponent(semanticBuildPath, isDirectory: true)
        return url.standardizedFileURL
    }

    private func validateCategoryOptions() throws {
        let categories: [(String, RuleConfiguration)] = [
            ("memory", rules.memory),
            ("concurrency", rules.concurrency),
            ("architecture", rules.architecture),
            ("safety", rules.safety),
            ("performance", rules.performance),
            ("complexity", rules.complexity),
            ("monolith", rules.monolith),
            ("dependency", rules.dependency),
            ("security", rules.security),
            ("testing", rules.testing),
            ("duplication", rules.duplication)
        ]
        if let category = categories.first(where: { !$0.1.options.isEmpty })?.0 {
            throw ConfigurationError.invalidRuleConfiguration(
                "Category-level options under rules.\(category) are unsupported in schema v2; " +
                "declare typed options under advanced.ruleSettings.<rule-id>.parameters."
            )
        }
    }

    private func validateRuleIdentifiersAndOptions() throws {
        let registry = RuleEngine.defaultRegistry
        let conditionalIdentifiers = advanced.conditionalSettings.flatMap { $0.ruleOverrides.keys }
        let configuredRuleIdentifiers = Set(advanced.ruleSettings.keys)
            .union(perRuleSemanticModes?.keys ?? Dictionary<String, SemanticMode>().keys)
            .union(perRuleSemanticStrict?.keys ?? Dictionary<String, Bool>().keys)
            .union(conditionalIdentifiers)

        for identifier in configuredRuleIdentifiers.sorted() {
            guard let descriptor = registry.descriptor(for: identifier) else {
                throw ConfigurationError.unknownRuleIdentifier(identifier)
            }
            if let settings = advanced.ruleSettings[identifier] {
                try validate(settings: settings, for: descriptor)
            }
            for conditional in advanced.conditionalSettings {
                if let settings = conditional.ruleOverrides[identifier] {
                    try validate(settings: settings, for: descriptor)
                }
            }
        }
    }

    private func validate(settings: RuleSpecificConfiguration, for descriptor: RuleDescriptor) throws {
        if !settings.ruleId.isEmpty, settings.ruleId != descriptor.id {
            throw ConfigurationError.invalidRuleConfiguration(
                "Rule setting key '\(descriptor.id)' contains mismatched ruleId '\(settings.ruleId)'."
            )
        }

        let optionsByName = Dictionary(uniqueKeysWithValues: descriptor.options.map { ($0.name, $0) })
        for (name, value) in settings.parameters.sorted(by: { $0.key < $1.key }) {
            guard let option = optionsByName[name] else {
                throw ConfigurationError.invalidRuleOption(ruleId: descriptor.id, option: name)
            }
            try Self.validate(value: value, option: option, ruleId: descriptor.id)
        }
    }

    private static func validate(
        value: ConfigurationValue,
        option: RuleOptionDescriptor,
        ruleId: String
    ) throws {
        try require(value.matches(option.type), ruleId: ruleId, option: option.name, expected: option.type.rawValue)
        if option.type == .stringArray {
            let allNonEmpty = value.stringArray.allSatisfy {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            try require(allNonEmpty, ruleId: ruleId, option: option.name, expected: "an array of non-empty strings")
        }
        try validateSecurityOption(value, option: option.name, ruleId: ruleId)
        try validateMetricOption(value, option: option.name, ruleId: ruleId)
        try validatePolicyOption(value, option: option.name, ruleId: ruleId)
        try validateUnsafeOperationOption(value, option: option.name, ruleId: ruleId)
        try validateAssertionFunctionNames(value, option: option.name, ruleId: ruleId)
        try validateAllowedValues(value, option: option, ruleId: ruleId)
    }

    private static func validateSecurityOption(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        guard ruleId == "insecure-crypto", option == "prohibitedCryptoAPIs" else { return }
        try require(
            value.stringArray.allSatisfy(isValidQualifiedAPIName),
            ruleId: ruleId,
            option: option,
            expected: "module-qualified API names"
        )
    }

    private static func validateMetricOption(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        if option == "instabilityThreshold" {
            let threshold: Double
            switch value {
            case .doubleValue(let number): threshold = number
            case .integerValue(let number): threshold = Double(number)
            default: threshold = .nan
            }
            try require(
                (0.0...1.0).contains(threshold),
                ruleId: ruleId,
                option: option,
                expected: "a number from 0.0 through 1.0"
            )
        }
        if option == "minimumStructuralSimilarity" || option == "minimumBehavioralSimilarity" {
            let threshold: Double
            switch value {
            case .doubleValue(let number): threshold = number
            case .integerValue(let number): threshold = Double(number)
            default: threshold = .nan
            }
            try require(
                (0.0...1.0).contains(threshold),
                ruleId: ruleId,
                option: option,
                expected: "a number from 0.0 through 1.0"
            )
        }
        if option == "minimumTokens" || option == "minimumStatements" {
            let minimum: Int
            if case .integerValue(let number) = value {
                minimum = number
            } else {
                minimum = 0
            }
            try require(
                minimum > 0,
                ruleId: ruleId,
                option: option,
                expected: "an integer greater than zero"
            )
        }
        guard option.hasPrefix("max") else { return }
        switch value {
        case .integerValue(let number):
            try require(number > 0, ruleId: ruleId, option: option, expected: "an integer greater than zero")
        case .doubleValue(let number):
            try require(number > 0, ruleId: ruleId, option: option, expected: "a number greater than zero")
        default:
            break
        }
    }

    private static func validatePolicyOption(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        let mappingOptions: Set<String> = [
            "sourceLayerMappings", "moduleLayerMappings", "sourceModuleMappings"
        ]
        if mappingOptions.contains(option) {
            try require(
                value.stringArray.allSatisfy(ConfiguredDependencyPolicy.isValidMapping),
                ruleId: ruleId,
                option: option,
                expected: "entries in the form pattern=name"
            )
        }
        let edgeOptions: Set<String> = ["forbiddenLayerDependencies", "forbiddenModuleDependencies"]
        if edgeOptions.contains(option) {
            try require(
                value.stringArray.allSatisfy(ConfiguredDependencyPolicy.isValidEdge),
                ruleId: ruleId,
                option: option,
                expected: "entries in the form source->destination"
            )
        }
        let exactProjectOptions: Set<String> = [
            "requiredBuildSettings", "requiredEntitlements",
            "requiredInfoPlistValues", "requiredPersistenceFacts"
        ]
        if exactProjectOptions.contains(option) {
            try require(
                value.stringArray.allSatisfy(isValidKeyValueRequirement),
                ruleId: ruleId,
                option: option,
                expected: "entries in the form key=value"
            )
        }
    }

    private static func validateUnsafeOperationOption(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        guard ruleId == "unsafe-documentation", option == "operations" else { return }
        try require(
            Set(value.stringArray).isSubset(of: UnsafeDocumentedOperation.supported),
            ruleId: ruleId,
            option: option,
            expected: UnsafeDocumentedOperation.defaults.joined(separator: "|")
        )
    }

    private static func validateAssertionFunctionNames(
        _ value: ConfigurationValue,
        option: String,
        ruleId: String
    ) throws {
        guard ruleId == "assertion-coverage", option == "assertionFunctionNames" else {
            return
        }
        let valid = value.stringArray.allSatisfy { name in
            guard let first = name.first, first == "_" || first.isLetter else { return false }
            return name.dropFirst().allSatisfy { $0 == "_" || $0.isLetter || $0.isNumber }
        }
        try require(
            valid,
            ruleId: ruleId,
            option: option,
            expected: "unqualified Swift function identifiers"
        )
    }

    private static func validateAllowedValues(
        _ value: ConfigurationValue,
        option: RuleOptionDescriptor,
        ruleId: String
    ) throws {
        guard !option.allowedValues.isEmpty else { return }
        let allowed: Bool
        switch value {
        case .stringArrayValue(let values):
            allowed = values.allSatisfy(option.allowedValues.contains)
        case .arrayValue(let values):
            allowed = values.allSatisfy { option.allowedValues.contains($0.asString) }
        default:
            allowed = option.allowedValues.contains(value.asString)
        }
        try require(
            allowed,
            ruleId: ruleId,
            option: option.name,
            expected: option.allowedValues.joined(separator: "|")
        )
    }

    private static func require(
        _ condition: @autoclosure () -> Bool,
        ruleId: String,
        option: String,
        expected: String
    ) throws {
        guard condition() else {
            throw ConfigurationError.invalidRuleOptionValue(
                ruleId: ruleId,
                option: option,
                expected: expected
            )
        }
    }

    private static func isValidQualifiedAPIName(_ value: String) -> Bool {
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count >= 2 else { return false }
        return components.allSatisfy { component in
            guard let first = component.first, first.isLetter || first == "_" else {
                return false
            }
            return component.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
        }
    }

    private static func isValidKeyValueRequirement(_ value: String) -> Bool {
        guard let separator = value.firstIndex(of: "=") else { return false }
        let key = value[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
        let expected = value[value.index(after: separator)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !key.isEmpty && !expected.isEmpty
    }

    /// Validate advanced configuration settings
    private func validateAdvancedConfiguration() throws {
        let thresholds = advanced.thresholds

        guard thresholds.maxCyclomaticComplexity > 0 else {
            throw ConfigurationError.invalidThreshold("maxCyclomaticComplexity must be > 0")
        }

        guard thresholds.maxMethodLength > 0 else {
            throw ConfigurationError.invalidThreshold("maxMethodLength must be > 0")
        }

        guard thresholds.maxTypeComplexity > 0 else {
            throw ConfigurationError.invalidThreshold("maxTypeComplexity must be > 0")
        }

        guard thresholds.maxNestingDepth > 0 else {
            throw ConfigurationError.invalidThreshold("maxNestingDepth must be > 0")
        }

        guard thresholds.maxParameterCount > 0 else {
            throw ConfigurationError.invalidThreshold("maxParameterCount must be > 0")
        }

        guard thresholds.maxPropertyCount >= 0 else {
            throw ConfigurationError.invalidThreshold("maxPropertyCount must be >= 0")
        }

        guard thresholds.maxFileLength > 0 else {
            throw ConfigurationError.invalidThreshold("maxFileLength must be > 0")
        }

        var rolesByPattern: [String: SourceRole] = [:]
        for mapping in advanced.scopeSettings.roleMappings {
            guard !mapping.paths.isEmpty else {
                throw ConfigurationError.invalidRuleConfiguration(
                    "Source role mappings must contain at least one path"
                )
            }
            for pattern in mapping.paths {
                guard !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ConfigurationError.invalidRuleConfiguration(
                        "Source role mapping paths cannot be empty"
                    )
                }
                if let existing = rolesByPattern[pattern], existing != mapping.role {
                    throw ConfigurationError.invalidRuleConfiguration(
                        "Source role mapping '\(pattern)' is assigned to both " +
                        "'\(existing.rawValue)' and '\(mapping.role.rawValue)'"
                    )
                }
                rolesByPattern[pattern] = mapping.role
            }
        }
    }
}
