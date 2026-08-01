import Foundation

/// Engine that executes a validated, immutable set of analysis rules.
public actor RuleEngine: Sendable {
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
            context.recordSkippedRule(
                SkippedRule(
                    ruleId: rule.id,
                    missingCapabilities: missing,
                    reason: "Required capabilities unavailable: \(missing.map(\.rawValue).sorted().joined(separator: ", "))"
                )
            )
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
            NestingDepthRule(),
            FunctionLengthRule(),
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

            // Performance review leads.
            RepeatedAllocationRule(),
            ARCChurnRule(),
            HotPathValidationRule(),
            StringConcatenationLoopRule(),
            RegexCompilationInLoopRule(),
            ContainerInLoopRule(),
            CopyOnWriteRule(),
            LargeValueTypeRule(),
            ProtocolExistentialRule(),

            // Security and robustness review leads.
            HardcodedSecretsRule(),
            InsecureCryptoRule(),
            SensitiveLoggingRule(),
            SQLInjectionPatternRule(),
            SwallowedErrorRule(),
            ResourceLeakRule(),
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
        let applicableRules: [(rule: Rule, configuration: RuleSpecificConfiguration)] =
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
                    context.recordSkippedRule(
                        SkippedRule(
                            ruleId: rule.id,
                            missingCapabilities: missing,
                            reason: "Required capabilities unavailable: \(missing.map(\.rawValue).sorted().joined(separator: ", "))"
                        )
                    )
                    return nil
                }
                return (rule: rule, configuration: ruleConfiguration)
            }

        let violations = await withTaskGroup(of: [Violation].self) { group in
            for (rule, ruleConfiguration) in applicableRules {
                let descriptor = rule.descriptor
                group.addTask {
                    let rawViolations: [Violation]
                    if descriptor.provenance == .compiler {
                        rawViolations = context.compilerViolations(
                            for: descriptor,
                            sourceFile: sourceFile,
                            severity: ruleConfiguration.severity
                        )
                    } else if descriptor.requiredCapabilities.contains(.projectEvidence) {
                        rawViolations = context.projectEvidenceViolations(
                            for: descriptor,
                            sourceFile: sourceFile,
                            severity: ruleConfiguration.severity
                        )
                    } else {
                        rawViolations = await rule.analyze(sourceFile, in: context)
                    }
                    return rawViolations.map { violation in
                        var supportingContext = violation.supportingContext
                        supportingContext["ruleName"] = descriptor.name
                        supportingContext["requiredCapabilities"] = descriptor.requiredCapabilities
                            .map(\.rawValue)
                            .sorted()
                            .joined(separator: ",")
                        return Violation(
                            ruleId: descriptor.id,
                            category: descriptor.category,
                            severity: ruleConfiguration.severity,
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
                            matchedConstruct: violation.matchedConstruct ?? Self.sourceLine(
                                for: violation,
                                analyzedFile: sourceFile,
                                context: context
                            ),
                            supportingContext: supportingContext,
                            duplication: violation.duplication,
                            recomposition: violation.recomposition,
                            stableIdentityKey: violation.stableIdentityKey,
                            sourceRole: violation.sourceRole ?? sourceFile.sourceRole,
                            targetName: violation.targetName ?? sourceFile.targetName
                        )
                    }
                }
            }

            var collected: [Violation] = []
            for await findings in group {
                collected.append(contentsOf: findings)
            }
            return collected
        }

        let unsuppressed = violations.filter { violation in
            if violation.location.file == sourceFile.url {
                return !sourceFile.suppressionTracker.isSuppressed(
                    ruleId: violation.ruleId,
                    line: violation.location.line
                )
            }
            if let targetFile = context.sourceFile(at: violation.location.file) {
                return !targetFile.suppressionTracker.isSuppressed(
                    ruleId: violation.ruleId,
                    line: violation.location.line
                )
            }
            return true
        }

        return Self.deduplicatedAndSorted(unsuppressed)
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

        return Self.deduplicatedAndSorted(violations)
    }

    private static func deduplicatedAndSorted(_ violations: [Violation]) -> [Violation] {
        var seen = Set<String>()
        return violations
            .sorted(by: findingOrder)
            .filter { finding in
                let key = "\(finding.ruleId)|\(finding.location.file.path)|\(finding.location.line)|\(finding.location.column)|\(finding.message)"
                return seen.insert(key).inserted
            }
    }

    private static func findingOrder(_ lhs: Violation, _ rhs: Violation) -> Bool {
        let left = (lhs.location.file.path, lhs.location.line, lhs.location.column, lhs.ruleId, lhs.message)
        let right = (rhs.location.file.path, rhs.location.line, rhs.location.column, rhs.ruleId, rhs.message)
        if left.0 != right.0 { return left.0 < right.0 }
        if left.1 != right.1 { return left.1 < right.1 }
        if left.2 != right.2 { return left.2 < right.2 }
        if left.3 != right.3 { return left.3 < right.3 }
        return left.4 < right.4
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
