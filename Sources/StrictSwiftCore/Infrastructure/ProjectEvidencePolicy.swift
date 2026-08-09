import Foundation

struct ProjectEvidencePolicyRequest {
    let ruleId: String
    let sourceFile: SourceFile
    let category: RuleCategory
    let severity: DiagnosticSeverity
    let parameters: [String: ConfigurationValue]
}

struct ProjectEvidencePolicyEvaluator {
    let manifestSHA256: String

    func violations(
        for request: ProjectEvidencePolicyRequest,
        targets: [ProjectTargetEvidence]
    ) -> [Violation] {
        targets.flatMap { target in
            violations(for: TargetContext(request: request, target: target))
        }
    }

    private func violations(for context: TargetContext) -> [Violation] {
        switch context.request.ruleId {
        case "apple-build-configuration":
            return exactMapPolicyViolations(
                option: "requiredBuildSettings",
                observed: context.target.facts.buildSettings,
                noun: "build setting",
                context: context
            )
        case "apple-target-capability":
            return targetCapabilityPolicyViolations(context: context)
        case "apple-privacy-metadata":
            return privacyPolicyViolations(context: context)
        case "apple-bundle-resource":
            return setMembershipPolicyViolations(
                option: "requiredResources",
                observed: context.target.facts.resources,
                noun: "bundled resource",
                context: context
            )
        case "apple-persistence-configuration":
            return exactMapPolicyViolations(
                option: "requiredPersistenceFacts",
                observed: context.target.facts.persistence,
                noun: "persistence fact",
                context: context
            )
        default:
            return []
        }
    }

    private func targetCapabilityPolicyViolations(context: TargetContext) -> [Violation] {
        exactValuePolicyViolations(
            option: "requiredEntitlements",
            observed: context.target.facts.entitlements,
            noun: "entitlement",
            context: context
        ) + exactValuePolicyViolations(
            option: "requiredInfoPlistValues",
            observed: context.target.facts.infoPlist,
            noun: "Info.plist value",
            context: context
        ) + setMembershipPolicyViolations(
            option: "requiredICloudContainers",
            observed: context.target.facts.iCloudContainers,
            noun: "iCloud container",
            context: context
        ) + setMembershipPolicyViolations(
            option: "requiredAppGroups",
            observed: context.target.facts.appGroups,
            noun: "App Group",
            context: context
        ) + setMembershipPolicyViolations(
            option: "requiredBackgroundModes",
            observed: context.target.facts.backgroundModes,
            noun: "background mode",
            context: context
        )
    }

    private func privacyPolicyViolations(context: TargetContext) -> [Violation] {
        nonEmptyValuePolicyViolations(
            option: "requiredNonEmptyInfoPlistKeys",
            observed: context.target.facts.infoPlist,
            noun: "privacy purpose key",
            context: context
        ) + setMembershipPolicyViolations(
            option: "requiredPrivacyAccessedAPITypes",
            observed: context.target.facts.privacyAccessedAPITypes,
            noun: "privacy accessed-API type",
            context: context
        )
    }

    private func exactMapPolicyViolations(
        option: String,
        observed: [String: String],
        noun: String,
        context: TargetContext
    ) -> [Violation] {
        requirements(option, parameters: context.request.parameters).compactMap { key, required in
            let actual = observed[key]
            guard actual != required else { return nil }
            return policyViolation(
                Mismatch(
                    ruleId: optionRuleId(option),
                    checkIdentifier: option,
                    message: "Target '\(context.target.name)' \(noun) '\(key)' must equal '\(required)' but is '\(actual ?? "<missing>")'.",
                    required: required,
                    observed: actual
                ),
                context: context
            )
        }
    }

    private func exactValuePolicyViolations(
        option: String,
        observed: [String: ConfigurationValue],
        noun: String,
        context: TargetContext
    ) -> [Violation] {
        exactMapPolicyViolations(
            option: option,
            observed: observed.mapValues(\.asString),
            noun: noun,
            context: context
        )
    }

    private func nonEmptyValuePolicyViolations(
        option: String,
        observed: [String: ConfigurationValue],
        noun: String,
        context: TargetContext
    ) -> [Violation] {
        stringValues(option, parameters: context.request.parameters).compactMap { key in
            let actual = observed[key]?.asString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard actual?.isEmpty != false else { return nil }
            return policyViolation(
                Mismatch(
                    ruleId: optionRuleId(option),
                    checkIdentifier: option,
                    message: "Target '\(context.target.name)' requires non-empty \(noun) '\(key)'.",
                    required: "non-empty",
                    observed: actual
                ),
                context: context
            )
        }
    }

    private func setMembershipPolicyViolations(
        option: String,
        observed: [String],
        noun: String,
        context: TargetContext
    ) -> [Violation] {
        let observedSet = Set(observed)
        return stringValues(option, parameters: context.request.parameters).compactMap { required in
            guard !observedSet.contains(required) else { return nil }
            return policyViolation(
                Mismatch(
                    ruleId: optionRuleId(option),
                    checkIdentifier: option,
                    message: "Target '\(context.target.name)' requires \(noun) '\(required)'.",
                    required: required,
                    observed: observed.sorted().joined(separator: ",")
                ),
                context: context
            )
        }
    }

    private func policyViolation(_ mismatch: Mismatch, context: TargetContext) -> Violation {
        var supportingContext = commonContext(for: context.target)
        supportingContext["projectFactKind"] = ProjectEvidenceFactKind
            .expected(forRuleId: mismatch.ruleId)?.rawValue ?? "project-policy"
        supportingContext["projectCheckIdentifier"] = mismatch.checkIdentifier
        supportingContext["policySource"] = "strictswift-configuration"
        supportingContext["requiredValue"] = mismatch.required
        supportingContext["observedValue"] = mismatch.observed ?? "<missing>"
        return Violation(
            ruleId: mismatch.ruleId,
            category: context.request.category,
            severity: context.request.severity,
            message: mismatch.message,
            location: Location(file: context.request.sourceFile.url, line: 1, column: 1),
            evidence: .deterministic,
            provenance: .projectGraph,
            gateable: true,
            matchedConstruct: nil,
            supportingContext: supportingContext
        )
    }

    private func commonContext(for target: ProjectTargetEvidence) -> [String: String] {
        [
            "projectEvidenceSHA256": manifestSHA256,
            "targetId": target.id,
            "targetName": target.name,
            "productType": target.productType,
            "platform": target.platform,
            "buildConfiguration": target.configuration,
            "targetFactsSHA256": target.factsSHA256,
        ]
    }

    private func optionRuleId(_ option: String) -> String {
        switch option {
        case "requiredBuildSettings": return "apple-build-configuration"
        case "requiredEntitlements", "requiredInfoPlistValues", "requiredICloudContainers",
             "requiredAppGroups", "requiredBackgroundModes": return "apple-target-capability"
        case "requiredNonEmptyInfoPlistKeys", "requiredPrivacyAccessedAPITypes": return "apple-privacy-metadata"
        case "requiredResources": return "apple-bundle-resource"
        case "requiredPersistenceFacts": return "apple-persistence-configuration"
        default: return ""
        }
    }

    private func requirements(
        _ option: String,
        parameters: [String: ConfigurationValue]
    ) -> [(String, String)] {
        stringValues(option, parameters: parameters).compactMap { value in
            guard let separator = value.firstIndex(of: "=") else { return nil }
            let key = String(value[..<separator]).trimmingCharacters(in: .whitespaces)
            let expected = String(value[value.index(after: separator)...])
                .trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !expected.isEmpty else { return nil }
            return (key, expected)
        }
    }

    private func stringValues(
        _ option: String,
        parameters: [String: ConfigurationValue]
    ) -> [String] {
        parameters[option]?.asArray?.map(\.asString) ?? []
    }

    private struct TargetContext {
        let request: ProjectEvidencePolicyRequest
        let target: ProjectTargetEvidence
    }

    private struct Mismatch {
        let ruleId: String
        let checkIdentifier: String
        let message: String
        let required: String
        let observed: String?
    }
}
