import Foundation

public struct OpportunityLedgerListReport: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let observations: [OpportunityObservationSummary]
    public let assessments: [OpportunityAssessmentSummary]
    public let events: [OpportunityEventSummary]
    public let states: [RecipeOpportunityState]
    public let validationFailures: [OpportunityLedgerValidationFailure]
}

public struct OpportunityObservationEnvelope: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let canonicalSHA256: String
    public let path: String
    public let observation: RecipeOpportunityObservation
}

public struct OpportunityAssessmentEnvelope: Codable, Sendable {
    public let schemaVersion: Int
    public let format: String
    public let canonicalSHA256: String
    public let path: String
    public let assessment: RecipeOpportunityAssessment
    public let currentTopicObservationSetSHA256: String
    public let outdatedForCurrentTopic: Bool
}

public struct OpportunityReporter: Sendable {
    public init() {}

    public func listReport(
        snapshot: OpportunityLedgerSnapshot,
        topic: String? = nil
    ) -> OpportunityLedgerListReport {
        let observations = snapshot.observations.filter {
            topic == nil || $0.value.topic == topic
        }
        let hashesByTopic = Dictionary(grouping: snapshot.observations) { $0.value.topic }
            .mapValues { $0.map(\.sha256).sorted() }
        let observationSummaries = observations.map(OpportunityObservationSummary.init)
        let assessments = snapshot.assessments.filter {
            topic == nil || $0.value.topic == topic
        }.map { stored in
            let currentHashes = hashesByTopic[stored.value.topic] ?? []
            return OpportunityAssessmentSummary(stored: stored, currentHashes: currentHashes)
        }
        return OpportunityLedgerListReport(
            schemaVersion: 1,
            format: "swiftassist-recipe-opportunity-ledger",
            observations: observationSummaries,
            assessments: assessments,
            events: snapshot.events.filter {
                topic == nil || $0.value.payload.topic == topic ||
                    $0.value.payload.targetTopic == topic || $0.value.payload.sourceTopics.contains(topic ?? "")
            }.map(OpportunityEventSummary.init),
            states: OpportunityIntelligence().states(snapshot: snapshot).filter {
                topic == nil || $0.topic == topic
            },
            validationFailures: snapshot.validationFailures
        )
    }

    public func observationEnvelope(
        _ stored: OpportunityStoredObservation
    ) -> OpportunityObservationEnvelope {
        OpportunityObservationEnvelope(
            schemaVersion: 1,
            format: "swiftassist-recipe-opportunity-observation-envelope",
            canonicalSHA256: stored.sha256,
            path: stored.path,
            observation: stored.value
        )
    }

    public func assessmentEnvelope(
        _ stored: OpportunityStoredAssessment,
        snapshot: OpportunityLedgerSnapshot
    ) -> OpportunityAssessmentEnvelope {
        let currentHashes = snapshot.observations.filter {
            $0.value.topic == stored.value.topic
        }.map(\.sha256).sorted()
        let currentSet = OpportunityDocumentLoader.observationSetSHA256(currentHashes)
        return OpportunityAssessmentEnvelope(
            schemaVersion: 1,
            format: "swiftassist-recipe-opportunity-assessment-envelope",
            canonicalSHA256: stored.sha256,
            path: stored.path,
            assessment: stored.value,
            currentTopicObservationSetSHA256: currentSet,
            outdatedForCurrentTopic: currentSet != stored.value.topicObservationSetSHA256
        )
    }

    public func authoringChecklist(
        assessment stored: OpportunityStoredAssessment,
        snapshot: OpportunityLedgerSnapshot
    ) throws -> OpportunityAuthoringChecklist {
        let (assessment, transformationClass) = try validatedRecipeAssessment(
            stored,
            snapshot: snapshot
        )
        let currentHashes = snapshot.observations.filter {
            $0.value.topic == assessment.topic
        }.map(\.sha256).sorted()
        let currentSet = OpportunityDocumentLoader.observationSetSHA256(currentHashes)
        let outdated = currentSet != assessment.topicObservationSetSHA256
        return OpportunityAuthoringChecklist(
            binding: OpportunityChecklistBinding(
                assessmentID: assessment.id,
                assessmentVersion: assessment.version,
                assessmentSHA256: stored.sha256,
                topicObservationSetSHA256: assessment.topicObservationSetSHA256,
                observationSHA256: assessment.observationCoverage.map(\.observationSHA256).sorted(),
                outdatedForCurrentTopic: outdated
            ),
            disposition: assessment.disposition,
            transformationClass: transformationClass,
            ownershipModes: assessment.ownershipModes,
            intentSchema: assessment.intentSchema ?? .permissive,
            changeContract: assessment.changeContract ?? .equivalent,
            architectureBudgets: assessment.architectureBudgets ?? ArchitectureBudgets(),
            descriptorRequirements: descriptorRequirements,
            intentSchemaDraft: intentFields(assessment),
            stableOperations: assessment.stableOperations,
            semanticDecisions: assessment.semanticDecisions,
            refusalConditions: assessment.refusalConditions,
            verifierRequirements: assessment.verificationRequirements,
            scenarioRequirements: scenarioRequirements(assessment),
            admissionSteps: admissionSteps,
            unresolvedAuthoringDecisions: unresolvedAuthoringDecisions,
            limitations: checklistLimitations(assessment, outdated: outdated)
        )
    }

    private func validatedRecipeAssessment(
        _ stored: OpportunityStoredAssessment,
        snapshot: OpportunityLedgerSnapshot
    ) throws -> (RecipeOpportunityAssessment, TransformationClass) {
        guard snapshot.validationFailures.isEmpty else {
            throw OpportunityDocumentError.invalidDocument(
                "authoring checklist requires a fully valid opportunity ledger"
            )
        }
        let assessment = stored.value
        guard assessment.disposition == .recipeEvolution ||
                assessment.disposition == .newRecipe ||
                assessment.disposition == .newBuiltInRecipe,
              let transformationClass = assessment.transformationClass else {
            throw OpportunityDocumentError.invalidDocument(
                "authoring checklists require a recipe candidate assessment"
            )
        }
        let observations = Dictionary(uniqueKeysWithValues: snapshot.observations.map {
            ($0.sha256, $0.value.topic)
        })
        let invalid = assessment.observationCoverage.contains {
            observations[$0.observationSHA256] != assessment.topic
        }
        guard !invalid else {
            throw OpportunityDocumentError.artifactMismatch(
                "assessment references an absent observation or a different topic"
            )
        }
        return (assessment, transformationClass)
    }

    private func intentFields(
        _ assessment: RecipeOpportunityAssessment
    ) -> [OpportunityIntentFieldDraft] {
        let variable = Array(Set(assessment.variableInputs)).map {
            OpportunityIntentFieldDraft(
                field: $0,
                source: "reviewer-classified-variable-input",
                requiredResolution: "Declare an exact strict intent key, value type, required/optional status, and validation constraints."
            )
        }
        let semantic = Set(assessment.semanticDecisions).subtracting(assessment.variableInputs).map {
            OpportunityIntentFieldDraft(
                field: $0,
                source: "reviewer-classified-semantic-decision",
                requiredResolution: "Keep this decision caller-owned or define a bounded decision request; do not infer it during planning."
            )
        }
        return variable + semantic
    }

    private func scenarioRequirements(
        _ assessment: RecipeOpportunityAssessment
    ) -> [String] {
        let prefix = assessment.topic
        let standard = [
            "success", "strict-intent-rejection", "ambiguity-or-decisions-required",
            "protected-path", "stale-plan", "verifier-failure", "idempotence",
        ].map { "\(prefix)-\($0)" }
        let refusal = assessment.refusalConditions.indices.map {
            "\(prefix)-refusal-\($0 + 1)"
        }
        return standard + refusal
    }

    private func checklistLimitations(
        _ assessment: RecipeOpportunityAssessment,
        outdated: Bool
    ) -> [String] {
        var result = assessment.limitations + [
            "The checklist does not authenticate a reviewer or maintainer.",
            "The checklist is not a transformation intent, plan, approval, registry entry, or admission decision.",
            "Only reviewed built-in registration or a valid signed repository registry publication changes installed recipe authority.",
        ]
        if outdated {
            result.append(
                "The assessment is outdated for the current topic observation set; reassess before treating the design as current."
            )
        }
        return Array(Set(result))
    }

    private var descriptorRequirements: [String] {
        [
            "Choose an exact lowercase recipe ID and positive immutable version.",
            "Declare required planning capabilities and supported source roles.",
            "Declare supported ownership modes and any managed output roots.",
            "Use a strict intent schema; reject unknown keys and constrain every value shape.",
            "Declare the change contract and a recipe-specific verifier where required.",
            "Set architecture budgets for files, types, protocols, lines, bytes, and public API growth.",
            "Provide one canonical intent example and any compatibility aliases explicitly.",
        ]
    }

    private var admissionSteps: [String] {
        [
            "Choose the built-in source-review route or the repository-owned declarative route; an assessment does not choose implicitly.",
            "For a built-in, implement TransformationRecipe and register its exact version in TransformationRegistry.builtIn.",
            "For a repository-owned recipe, approve this exact assessment, scaffold through transform plan/apply, and complete the strict declarative manifest.",
            "Add focused deterministic planning, refusal, policy, stale-input, verifier, and idempotence tests.",
            "Add built-in acceptance scenarios or a custom success/refusal scenario bundle, including collision and protected-path coverage.",
            "Regenerate TransformationReference.generated.md and ScenarioReference.generated.md from swiftassist.",
            "Run Scripts/run-tests.sh and Scripts/verify-scenarios.sh plus applicable release and acceptance gates.",
            "Submit the built-in change through repository review, or obtain signed maintainer admission and publish a signed chained custom registry version.",
        ]
    }

    private var unresolvedAuthoringDecisions: [String] {
        [
            "exact recipe ID and version", "required planning capabilities",
            "supported source roles and ownership modes", "managed output roots",
            "strict intent value types and constraints", "change contract",
            "architecture budgets", "independent verifier implementation",
        ]
    }

    public func markdown(_ report: OpportunityTopicReport) -> String {
        var lines = [
            "# Recipe opportunity: `\(report.topic)`",
            "",
            "- Observation set: `\(report.observationSetSHA256)`",
            "- Observations: \(report.observations.count)",
            "- Derived status: `\(report.state?.status.rawValue ?? "unavailable")`",
            "- Signed/observer events: \(report.events.count)",
            "- Observation span: \(report.firstRecordedAt) to \(report.lastRecordedAt)",
            "- Passing configured reviews: \(report.reviewPassedCount)",
            "- Plan-backed observations: \(report.planBackedCount)",
            "- Passing transformation proofs: \(report.proofPassedCount)",
            "- Product paths changed: \(report.productPathCount)",
            "- Opportunity-governance paths changed: \(report.governancePathCount)",
            "- Files added / modified / removed: \(report.valueDimensions.filesAdded) / \(report.valueDimensions.filesModified) / \(report.valueDimensions.filesRemoved)",
            "- Declarations added / modified / removed: \(report.valueDimensions.declarationsAdded) / \(report.valueDimensions.declarationsModified) / \(report.valueDimensions.declarationsRemoved)",
            "- Public symbols added / removed: \(report.valueDimensions.publicSymbolsAdded) / \(report.valueDimensions.publicSymbolsRemoved)",
            "- Production line delta: \(report.valueDimensions.productionLineDelta)",
            "- Indexed byte delta: \(report.valueDimensions.changedByteDelta)",
            "",
            "## Observations",
            "",
            "| ID | Content identity | Gap | Gap origin | Suggestions | Recipe | Review | Proof | Product paths |",
            "| --- | --- | --- | --- | --- | --- | --- | --- | ---: |",
        ]
        lines.append(contentsOf: report.observations.map { value in
            let cells = [
                "`\(escape(value.id))`", "`\(value.sha256)`", "`\(value.category.rawValue)`",
                "`\(value.gapOrigin.rawValue)`", "`\(value.suggestionOrigin.rawValue)`",
                value.attemptedRecipe.map { "`\(escape($0))`" } ?? "—",
                value.reviewPassed ? "passed" : "not-passed", value.proofStatus?.rawValue ?? "—",
                String(value.productPathCount),
            ]
            return "| \(cells.joined(separator: " | ")) |"
        })
        lines += [
            "",
            "## Assessments",
            "",
            "| ID | Version | Content identity | Disposition | Coverage | Used | Excluded | New | Current |",
            "| --- | ---: | --- | --- | ---: | ---: | ---: | ---: | --- |",
        ]
        lines.append(contentsOf: report.assessments.map { value in
            let cells = [
                "`\(escape(value.id))`", String(value.version), "`\(value.sha256)`",
                "`\(value.disposition.rawValue)`",
                "\(value.coveredObservationCount)/\(value.currentObservationCount)",
                String(value.usedInCandidateReasoningCount), String(value.excludedObservationCount),
                String(value.newValidObservationCount),
                value.outdatedForCurrentTopic ? "outdated-for-current-topic" : "complete",
            ]
            return "| \(cells.joined(separator: " | ")) |"
        })
        for value in report.assessments {
            lines += [
                "",
                "### `\(escape(value.id))` v\(value.version) evidence coverage",
                "",
                "- Valid topic observations at assessment time: \(value.coveredObservationCount)",
                "- Included in assessment: \(value.coveredObservationCount)",
                "- Used in candidate reasoning: \(value.usedInCandidateReasoningCount)",
                "- Excluded as invalid or irrelevant: \(value.excludedObservationCount)",
                "- Exclusion rationale complete: \(value.exclusionRationaleComplete ? "yes" : "no")",
                "- New valid observations since assessment: \(value.newValidObservationCount)",
                "- Historical coverage complete: yes",
            ]
            lines += AssessmentObservationDisposition.allCases.map {
                "- \($0.rawValue): \(value.dispositionCounts[$0.rawValue] ?? 0)"
            }
        }
        if !report.events.isEmpty {
            lines += [
                "", "## Append-only events", "",
                "| ID | Kind | Actor | Role | Content identity |",
                "| --- | --- | --- | --- | --- |",
            ]
            lines += report.events.map {
                "| `\(escape($0.id))` | `\($0.kind.rawValue)` | `\(escape($0.actor))` | `\($0.role.rawValue)` | `\($0.sha256)` |"
            }
        }
        if !report.categories.isEmpty {
            lines += ["", "## Gap categories", ""]
            lines.append(contentsOf: report.categories.keys.sorted().map {
                "- `\($0)`: \(report.categories[$0] ?? 0)"
            })
        }
        appendCounts("Recipe versions", report.recipeVersions, to: &lines)
        appendCounts("Plan assessments", report.planAssessments, to: &lines)
        appendCounts("Decision IDs", report.decisionIDs, to: &lines)
        appendCounts("Exact blocker text", report.blockerText, to: &lines)
        appendCounts("Exact manual extension points", report.manualExtensionPoints, to: &lines)
        if !report.limitations.isEmpty {
            lines += ["", "## Limitations", ""]
            lines.append(contentsOf: report.limitations.map { "- \($0)" })
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public func markdown(_ checklist: OpportunityAuthoringChecklist) -> String {
        var lines = [
            "# Recipe authoring checklist: `\(escape(checklist.binding.assessmentID))` v\(checklist.binding.assessmentVersion)",
            "",
            "> \(checklist.authorityNotice)",
            "",
            "- Assessment SHA-256: `\(checklist.binding.assessmentSHA256)`",
            "- Topic observation set: `\(checklist.binding.topicObservationSetSHA256)`",
            "- Disposition: `\(checklist.disposition.rawValue)`",
            "- Transformation class: `\(checklist.transformationClass.rawValue)`",
            "- Ownership: `\(checklist.ownershipModes.map(\.rawValue).joined(separator: ", "))`",
            "- Change contract: `\(checklist.changeContract.rawValue)`",
            "- Strict intent fields: \(checklist.intentSchema.fields.count)",
            "- Current topic coverage: \(checklist.binding.outdatedForCurrentTopic ? "outdated" : "complete")",
            "",
            "## Exact observation bindings",
            "",
        ]
        lines += checklist.binding.observationSHA256.map { "- `\($0)`" }
        lines += ["", "## Descriptor checklist", ""]
        lines += checklist.descriptorRequirements.map { "- [ ] \($0)" }
        lines += ["", "## Intent-schema draft", ""]
        if checklist.intentSchemaDraft.isEmpty {
            lines.append("- No fields were asserted; resolve the strict schema before authoring.")
        } else {
            lines += checklist.intentSchemaDraft.map {
                "- `\(escape($0.field))` (\($0.source)): \($0.requiredResolution)"
            }
        }
        appendSection("Stable operations", checklist.stableOperations, to: &lines)
        appendSection("Caller-owned semantic decisions", checklist.semanticDecisions, to: &lines)
        appendSection("Required refusals", checklist.refusalConditions, to: &lines)
        appendSection("Verifier contract", checklist.verifierRequirements, to: &lines)
        appendSection("Required scenarios", checklist.scenarioRequirements, to: &lines, checkbox: true)
        appendSection("Admission path", checklist.admissionSteps, to: &lines, ordered: true)
        appendSection("Unresolved authoring decisions", checklist.unresolvedAuthoringDecisions, to: &lines)
        appendSection("Limitations", checklist.limitations, to: &lines)
        return lines.joined(separator: "\n") + "\n"
    }

    private func appendSection(
        _ title: String,
        _ values: [String],
        to lines: inout [String],
        checkbox: Bool = false,
        ordered: Bool = false
    ) {
        lines += ["", "## \(title)", ""]
        for (index, value) in values.enumerated() {
            let prefix = ordered ? "\(index + 1)." : (checkbox ? "- [ ]" : "-")
            lines.append("\(prefix) \(value)")
        }
    }

    private func appendCounts(
        _ title: String,
        _ values: [String: Int],
        to lines: inout [String]
    ) {
        guard !values.isEmpty else { return }
        lines += ["", "## \(title)", ""]
        lines += values.keys.sorted().map { "- `\(escape($0))`: \(values[$0] ?? 0)" }
    }

    private func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "`", with: "\\`")
    }
}

extension OpportunityObservationSummary {
    init(_ stored: OpportunityStoredObservation) {
        self.init(
            id: stored.value.id,
            sha256: stored.sha256,
            topic: stored.value.topic,
            recordedAt: OpportunityDocumentCodec.iso8601(stored.value.recordedAt),
            category: stored.value.gap.category,
            gapOrigin: stored.value.gap.origin,
            suggestionOrigin: stored.value.suggestions.origin,
            attemptedRecipe: stored.value.gap.attemptedRecipe,
            reviewPassed: stored.value.review.passed,
            proofStatus: stored.value.proof?.status,
            productPathCount: stored.value.change.productPathCount,
            governancePathCount: stored.value.change.governancePathCount,
            changedByteDelta: stored.value.change.paths.reduce(0) { $0 + $1.byteDelta },
            reviewMetrics: stored.value.change.reviewMetrics,
            supersededHashes: stored.value.supersedesObservationSHA256
        )
    }
}

extension OpportunityAssessmentSummary {
    init(stored: OpportunityStoredAssessment, currentHashes: [String]) {
        var counts: [String: Int] = [:]
        for coverage in stored.value.observationCoverage {
            counts[coverage.disposition.rawValue, default: 0] += 1
        }
        let excluded = stored.value.observationCoverage.filter {
            $0.disposition == .invalidEvidence || $0.disposition == .irrelevant
        }
        let storedHashes = Set(stored.value.observationCoverage.map(\.observationSHA256))
        self.init(
            id: stored.value.id,
            sha256: stored.sha256,
            version: stored.value.version,
            topic: stored.value.topic,
            disposition: stored.value.disposition,
            coveredObservationCount: stored.value.observationCoverage.count,
            currentObservationCount: currentHashes.count,
            usedInCandidateReasoningCount: stored.value.observationCoverage.count - excluded.count,
            excludedObservationCount: excluded.count,
            exclusionRationaleComplete: excluded.allSatisfy {
                !$0.rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            },
            dispositionCounts: counts,
            newValidObservationCount: currentHashes.filter { !storedHashes.contains($0) }.count,
            outdatedForCurrentTopic: stored.value.topicObservationSetSHA256 !=
                OpportunityDocumentLoader.observationSetSHA256(currentHashes)
        )
    }
}
