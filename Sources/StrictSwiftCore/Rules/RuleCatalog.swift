/// Central v2 evidence policy. Heuristic families default to advisory.
enum RuleCatalog {
    private static let deterministicSyntax: Set<String> = [
        "force-unwrap", "force-try", "force-cast", "fatal-error",
        "print-in-production", "unimplemented-code", "unsafe-documentation",
        "cyclomatic-complexity", "file-length", "nesting-depth", "function-length",
        "parameter-count", "optional-chaining-depth", "async-test-timeout"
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
        "combine-retain-cycle", "dead-code",
        "force-cast", "force-try", "force-unwrap", "print-in-production", "resource-leak",
        "unowned-async"
    ]

    private static let testOnlyRules: Set<String> = [
        "assertion-coverage", "async-test-timeout", "deterministic-code",
        "flaky-test-pattern", "test-isolation"
    ]

    private static let productionOnlyRules: Set<String> = [
        "print-in-production"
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
            options: optionsByRuleID[rule.id, default: []],
            fixPolicy: reviewOnlyFixes.contains(rule.id) ? .reviewOnly : .none,
            applicableSourceRoles: applicableRoles
        )
    }
}
