import Foundation

/// Engine that executes a validated, immutable set of analysis rules.
public actor RuleEngine: Sendable {
    private typealias ApplicableRule = (
        rule: any Rule,
        configuration: RuleSpecificConfiguration
    )

    private let registry: RuleRegistry

    public init(rules: [Rule] = RuleEngine.defaultRules) throws {
        self.registry = try RuleRegistry(rules: rules)
    }

    public func rules(for category: RuleCategory) -> [Rule] {
        registry.rules.filter { $0.category == category }
    }

    public func rule(with id: String) -> Rule? {
        registry.rules.first { $0.id == id }
    }

    public func descriptors() -> [RuleDescriptor] {
        registry.descriptors
    }

    public func applicableRuleIds(
        withProvenance provenance: FindingProvenance,
        sourceFiles: [SourceFile],
        configuration: Configuration
    ) -> Set<String> {
        Set(applicableSourcesByRule(
            withProvenance: provenance,
            sourceFiles: sourceFiles,
            configuration: configuration
        ).keys)
    }

    public func applicableSourcesByRule(
        withProvenance provenance: FindingProvenance,
        sourceFiles: [SourceFile],
        configuration: Configuration
    ) -> [String: [SourceFile]] {
        var result: [String: [SourceFile]] = [:]
        for rule in registry.rules where rule.descriptor.provenance == provenance {
            let applicable = sourceFiles.filter { sourceFile in
                Self.applicableConfiguration(
                    for: rule,
                    sourceFile: sourceFile,
                    configuration: configuration
                ) != nil
            }
            if !applicable.isEmpty {
                result[rule.id] = applicable
            }
        }
        return result
    }

    /// Record enabled rules that cannot run with the capabilities available for this run.
    /// This is called even when every file result is served from cache.
    public func recordCapabilityAbstentions(
        for sourceFiles: [SourceFile],
        in context: AnalysisContext,
        configuration: Configuration
    ) {
        for rule in registry.rules {
            guard let applicableFile = sourceFiles.first(where: { sourceFile in
                Self.applicableConfiguration(
                    for: rule,
                    sourceFile: sourceFile,
                    configuration: configuration
                ) != nil
            }) else { continue }

            // Capabilities are admitted for the complete run. In particular,
            // compiler capability is promoted only after every applicable
            // source is covered by validated evidence, so one applicable file
            // is sufficient to record the same run-wide abstention.
            let missing = context.missingCapabilities(
                for: rule.descriptor,
                sourceFile: applicableFile
            )
            guard !missing.isEmpty else { continue }
            context.recordSkippedRule(Self.skippedRule(rule.id, missing: missing))
        }
    }

    public static let defaultRegistry: RuleRegistry = {
        do {
            return try RuleRegistry(rules: defaultRules)
        } catch {
            // strictswift:ignore fatal-error -- Built-in registry invalidity is an internal invariant violation.
            preconditionFailure("Invalid built-in rule registry: \(error.localizedDescription)")
        }
    }()

    public static func ruleCategory(for ruleId: String) -> RuleCategory {
        defaultRegistry.descriptor(for: ruleId)?.category ?? .architecture
    }

    /// Built-in v2 registry. Superseded, overlapping, and retired rules are deliberately absent.
    public static var defaultRules: [Rule] {
        [
            // Exact syntax policies.
            ForceUnwrapRule(),
            ForceTryRule(),
            ForceCastRule(),
            FatalErrorRule(),
            PrintInProductionRule(),
            UnimplementedCodeRule(),
            UnsafeDocumentationRule(),

            // Exact metrics and literal test limits.
            CyclomaticComplexityRule(),
            FileLengthRule(),
            NestingDepthRule(),
            FunctionLengthRule(),
            ParameterCountRule(),
            OptionalChainingDepthRule(),
            AsyncTestTimeoutRule(),

            // Project-wide advisory clone and similarity analysis.
            CodeDuplicationRule(),
            FileFragmentationRule(),
            FileFamilyDriftRule(),

            // Opt-in compiler/project contracts for Apple-platform builds.
            APIAvailabilityRule(),
            AppExtensionAPIRule(),
            AppleTargetCapabilityRule(),
            ApplePrivacyMetadataRule(),
            AppleBundleResourceRule(),
            AppleBuildConfigurationRule(),
            ApplePersistenceConfigurationRule(),
            StrictMemorySafetyRule(),

            // Configured project-graph policy. One implementation per family.
            CircularDependencyGraphRule(),
            EnhancedLayeredDependenciesRule(),
            ModuleBoundaryRule(),
            ImportDirectionRule(),
            FoundationInCoreRule(),

            // Concurrency and isolation review leads.
            NonSendableCaptureRule(),
            UnstructuredTaskRule(),
            ActorIsolationRule(),
            DataRaceRule(),
            MutableStaticRule(),
            GlobalStateRule(),
            MainThreadUIRule(),
            TaskDetachedRule(),
            UnownedCaptureRule(),
            UnownedAsyncRule(),
            MainActorBlockingRule(),
            CriticalSectionAwaitRule(),
            FireAndForgetTaskRule(),
            ActorReentrancyIssueRule(),

            // Architecture, ownership, and lifecycle review leads.
            DeadCodeRule(),
            EnhancedGodClassRule(),
            CouplingMetricsRule(),
            EscapingReferenceRule(),
            ExclusiveAccessRule(),
            CombineRetainCycleRule(),
            WeakDelegateRule(),
            WeakSelfCaptureRule(),
            StoredTaskRetentionChainRule(),
            TaskLifecycleUndeclaredRule(),
            SubscriptionOwnerCycleRule(),
            StoredClosureOwnerCycleRule(),
            UnownedLifetimeUnprovenRule(),

            // Performance review leads.
            RepeatedAllocationRule(),
            ARCChurnRule(),
            HotPathValidationRule(),
            StringConcatenationLoopRule(),
            RegexCompilationInLoopRule(),
            ContainerInLoopRule(),
            CopyOnWriteRule(),
            CollectionCapacityOpportunityRule(),
            EagerFileMaterializationRule(),
            LargeValueTypeRule(),
            ProtocolExistentialRule(),

            // Security and robustness review leads.
            HardcodedSecretsRule(),
            InsecureCryptoRule(),
            SensitiveLoggingRule(),
            SQLInjectionPatternRule(),
            SwallowedErrorRule(),
            ResourceLeakRule(),
            PostReadSizeLimitRule(),
            UnboundedDocumentReadRule(),
            DynamicCastRule(),
            TryOptionalUsageRule(),
            DeprecatedAPIRule(),
            ConcealedErrorRule(),

            // Test and SwiftUI review leads.
            AssertionCoverageRule(),
            TestIsolationRule(),
            FlakyTestPatternRule(),
            DeterministicCodeRule(),
            ViewBodyComplexityRule()
        ]
    }

    /// Analyze one file. Rules abstain instead of falling back when a declared capability is absent.
    public func analyze(
        _ sourceFile: SourceFile,
        in context: AnalysisContext,
        configuration: Configuration
    ) async -> [Violation] {
        let applicableRules = applicableRules(
            for: sourceFile,
            in: context,
            configuration: configuration
        )
        let violations = await Self.executeRules(
            applicableRules,
            on: sourceFile,
            in: context
        )
        return ViolationOrdering.deduplicated(
            Self.removingSuppressedFindings(
                violations,
                analyzedFile: sourceFile,
                context: context
            )
        )
    }

    private func applicableRules(
        for sourceFile: SourceFile,
        in context: AnalysisContext,
        configuration: Configuration
    ) -> [ApplicableRule] {
        registry.rules.compactMap { rule in
            guard let ruleConfiguration = Self.applicableConfiguration(
                for: rule,
                sourceFile: sourceFile,
                configuration: configuration
            ) else {
                return nil
            }
            let missing = context.missingCapabilities(
                for: rule.descriptor,
                sourceFile: sourceFile
            )
            guard missing.isEmpty else {
                context.recordSkippedRule(Self.skippedRule(rule.id, missing: missing))
                return nil
            }
            return (rule: rule, configuration: ruleConfiguration)
        }
    }

    private static func skippedRule(
        _ ruleID: String,
        missing capabilities: Set<AnalysisCapability>
    ) -> SkippedRule {
        SkippedRule(
            ruleId: ruleID,
            missingCapabilities: capabilities,
            reason: "Required capabilities unavailable: " +
                capabilities.map(\.rawValue).sorted().joined(separator: ", ")
        )
    }

    private static func executeRules(
        _ applicableRules: [ApplicableRule],
        on sourceFile: SourceFile,
        in context: AnalysisContext
    ) async -> [Violation] {
        await withTaskGroup(of: [Violation].self) { group in
            for applicableRule in applicableRules {
                group.addTask {
                    await executeRule(applicableRule, on: sourceFile, in: context)
                }
            }
            var collected: [Violation] = []
            for await findings in group {
                collected.append(contentsOf: findings)
            }
            return collected
        }
    }

    private static func executeRule(
        _ applicableRule: ApplicableRule,
        on sourceFile: SourceFile,
        in context: AnalysisContext
    ) async -> [Violation] {
        let descriptor = applicableRule.rule.descriptor
        let rawViolations: [Violation]
        if descriptor.provenance == .compiler {
            rawViolations = context.compilerViolations(
                for: descriptor,
                sourceFile: sourceFile,
                severity: applicableRule.configuration.severity
            )
        } else if descriptor.requiredCapabilities.contains(.projectEvidence) {
            rawViolations = context.projectEvidenceViolations(
                for: descriptor,
                sourceFile: sourceFile,
                severity: applicableRule.configuration.severity
            )
        } else {
            rawViolations = await applicableRule.rule.analyze(sourceFile, in: context)
        }
        return rawViolations.map {
            normalized(
                $0,
                descriptor: descriptor,
                severity: applicableRule.configuration.severity,
                analyzedFile: sourceFile,
                context: context
            )
        }
    }

    private static func normalized(
        _ violation: Violation,
        descriptor: RuleDescriptor,
        severity: DiagnosticSeverity,
        analyzedFile: SourceFile,
        context: AnalysisContext
    ) -> Violation {
        var supportingContext = violation.supportingContext
        supportingContext["ruleName"] = descriptor.name
        supportingContext["requiredCapabilities"] = descriptor.requiredCapabilities
            .map(\.rawValue)
            .sorted()
            .joined(separator: ",")
        return Violation(
            ruleId: descriptor.id,
            category: descriptor.category,
            severity: severity,
            message: violation.message,
            location: violation.location,
            relatedLocations: violation.relatedLocations,
            suggestedFixes: violation.suggestedFixes,
            structuredFixes: descriptor.fixPolicy == .reviewOnly
                ? violation.structuredFixes.filter { $0.safety == .reviewRequired }
                : [],
            context: violation.context,
            evidence: descriptor.evidence,
            provenance: violation.provenance == .syntax
                ? descriptor.provenance
                : violation.provenance,
            gateable: descriptor.gateable,
            matchedConstruct: violation.matchedConstruct ?? sourceLine(
                for: violation,
                analyzedFile: analyzedFile,
                context: context
            ),
            supportingContext: supportingContext,
            duplication: violation.duplication,
            recomposition: violation.recomposition,
            stableIdentityKey: violation.stableIdentityKey,
            sourceRole: violation.sourceRole ?? analyzedFile.sourceRole,
            targetName: violation.targetName ?? analyzedFile.targetName
        )
    }

    private static func removingSuppressedFindings(
        _ violations: [Violation],
        analyzedFile: SourceFile,
        context: AnalysisContext
    ) -> [Violation] {
        violations.filter { violation in
            if violation.location.file == analyzedFile.url {
                return !analyzedFile.suppressionTracker.isSuppressed(
                    ruleId: violation.ruleId,
                    line: violation.location.line
                )
            }
            guard let targetFile = context.sourceFile(at: violation.location.file) else {
                return true
            }
            return !targetFile.suppressionTracker.isSuppressed(
                ruleId: violation.ruleId,
                line: violation.location.line
            )
        }
    }

    /// Analyze multiple files with bounded concurrency and deterministic output ordering.
    public func analyze(
        _ sourceFiles: [SourceFile],
        in context: AnalysisContext,
        configuration: Configuration
    ) async -> [Violation] {
        let maximumConcurrency = max(1, configuration.maxJobs)
        let violations = await withTaskGroup(of: [Violation].self) { group in
            var pendingFiles = sourceFiles.sorted { $0.url.path < $1.url.path }[...]
            var runningTasks = 0
            var collected: [Violation] = []

            while runningTasks < maximumConcurrency, let file = pendingFiles.popFirst() {
                group.addTask {
                    await self.analyze(file, in: context, configuration: configuration)
                }
                runningTasks += 1
            }

            for await findings in group {
                collected.append(contentsOf: findings)
                runningTasks -= 1
                if let file = pendingFiles.popFirst() {
                    group.addTask {
                        await self.analyze(file, in: context, configuration: configuration)
                    }
                    runningTasks += 1
                }
            }
            return collected
        }

        return ViolationOrdering.deduplicated(violations)
    }

    private static func sourceLine(
        for violation: Violation,
        analyzedFile: SourceFile,
        context: AnalysisContext
    ) -> String? {
        let file = violation.location.file == analyzedFile.url
            ? analyzedFile
            : context.sourceFile(at: violation.location.file)
        guard let file else { return nil }
        let lines = file.source().split(separator: "\n", omittingEmptySubsequences: false)
        let index = violation.location.line - 1
        guard lines.indices.contains(index) else { return nil }
        let line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? nil : line
    }

    private static func applicableConfiguration(
        for rule: Rule,
        sourceFile: SourceFile,
        configuration: Configuration
    ) -> RuleSpecificConfiguration? {
        guard rule.descriptor.applicableSourceRoles.contains(sourceFile.sourceRole),
              rule.shouldAnalyze(sourceFile) else {
            return nil
        }

        let path = sourceFile.url.path
        let hasExplicitSetting = configuration.advanced.ruleSettings[rule.id] != nil ||
            configuration.advanced.conditionalConfigurations(for: path).contains { conditional in
                conditional.ruleOverrides[rule.id] != nil
            }
        let isTestSpecificDefault = sourceFile.sourceRole == .test &&
            rule.descriptor.applicableSourceRoles == Set([.test]) &&
            rule.enabledByDefault
        guard rule.descriptor.enabledByDefault ||
                hasExplicitSetting ||
                isTestSpecificDefault else {
            return nil
        }

        let ruleConfiguration = configuration.configuration(
            for: rule.id,
            sourceFile: sourceFile
        )
        guard ruleConfiguration.enabled,
              ruleConfiguration.filePatterns.shouldInclude(
                file: path,
                role: sourceFile.sourceRole
              ),
              configuration.advanced.scopeSettings.shouldAnalyze(
                file: path,
                role: sourceFile.sourceRole
              ) else {
            return nil
        }
        return ruleConfiguration
    }
}
