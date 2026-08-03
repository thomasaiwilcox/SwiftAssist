import Foundation

public struct OpportunityClusterCandidate: Codable, Hashable, Sendable {
    public let topics: [String]
    public let sharedGapCategories: [String]
    public let sharedAttemptedRecipes: [String]
    public let sharedSourceRoles: [String]
    public let sharedIntentFields: [String]
    public let variableIntentFields: [String]
    public let contradictoryObservationCount: Int
    public let conclusion: String
}

public struct OpportunityClusterReport: Codable, Sendable {
    public let schema: Int
    public let format: String
    public let candidates: [OpportunityClusterCandidate]
    public let limitations: [String]
}

public struct OpportunityComparisonEntry: Codable, Hashable, Sendable {
    public let topic: String
    public let status: OpportunityStatus
    public let classification: OpportunityDisposition?
    public let observationCount: Int
    public let stableOperations: [String]
    public let variableInputs: [String]
    public let semanticDecisions: [String]
    public let refusalConditions: [String]
}

public struct OpportunityComparisonReport: Codable, Sendable {
    public let schema: Int
    public let format: String
    public let repositories: [String]
    public let entries: [OpportunityComparisonEntry]
    public let operationsSharedByEveryEntry: [String]
    public let inputsSharedByEveryEntry: [String]
}

public struct OpportunityGapSummary: Codable, Hashable, Sendable {
    public let category: OpportunityGapCategory
    public let attemptedRecipe: String?
    public let observationCount: Int
    public let topics: [String]
    public let supportedSurfaces: [String]
    public let unsupportedSurfaces: [String]
    public let nearFitInstalledRecipe: Bool
}

public struct OpportunityGapReport: Codable, Sendable {
    public let schema: Int
    public let format: String
    public let gaps: [OpportunityGapSummary]
}

public struct OpportunityValueEntry: Codable, Hashable, Sendable {
    public let topic: String
    public let observationCount: Int
    public let reviewedObservationCount: Int
    public let exemplaryImplementationCount: Int
    public let rejectedImplementationCount: Int
    public let medianFilesChanged: Int
    public let medianDeclarationsChanged: Int
    public let medianManualSourceBytes: Int
    public let reviewDefectsFound: Int
    public let medianAgentVisibleContextBytes: Int?
    public let medianCompileRepairAttempts: Int?
    public let reviewerFutureUseEstimate: String?
    public let verificationFeasibility: String
    public let authoringComplexity: String
    public let transformationClass: TransformationClass?
    public let likelyDestination: OpportunityDisposition?
    public let expectedMaintenanceFactors: [String]
    public let notEstablished: [String]
}

public struct OpportunityValueReport: Codable, Sendable {
    public let schema: Int
    public let format: String
    public let entries: [OpportunityValueEntry]
    public let scoringPolicy: String
}

public struct OpportunityUnresolvedEntry: Codable, Hashable, Sendable {
    public let topic: String
    public let status: OpportunityStatus
    public let reasons: [String]
}

public struct OpportunityUnresolvedReport: Codable, Sendable {
    public let schema: Int
    public let format: String
    public let entries: [OpportunityUnresolvedEntry]
    public let validationFailures: [OpportunityLedgerValidationFailure]
}

public struct OpportunityIntelligence: Sendable {
    public init() {}

    public func states(
        snapshot: OpportunityLedgerSnapshot,
        now: Date = Date()
    ) -> [RecipeOpportunityState] {
        let topics = Set(snapshot.observations.map { $0.value.topic })
            .union(snapshot.events.flatMap(topics(in:)))
        return topics.sorted().compactMap { state(topic: $0, snapshot: snapshot, now: now) }
    }

    public func state(
        topic: String,
        snapshot: OpportunityLedgerSnapshot,
        now: Date = Date()
    ) -> RecipeOpportunityState? {
        let active = activeEvents(snapshot.events, at: now)
        let observations = effectiveObservations(topic: topic, snapshot: snapshot, events: active)
        let assessments = snapshot.assessments.filter { $0.value.topic == topic }
        let auditEvents = snapshot.events.filter { involves($0, topic: topic) }
        let events = active.filter { involves($0, topic: topic) }
        guard !observations.isEmpty || !auditEvents.isEmpty else { return nil }
        let latestAssessment = assessments.max {
            ($0.value.createdAt, $0.value.version) < ($1.value.createdAt, $1.value.version)
        }
        let lifecycle = lifecycle(
            observationCount: observations.count,
            latestAssessment: latestAssessment,
            events: events,
            topic: topic
        )
        var grades: [String: Int] = [:]
        for observation in observations {
            for grade in evidenceGrades(observation, events: events) {
                grades[grade.rawValue, default: 0] += 1
            }
        }
        let dates = observations.map { $0.value.recordedAt } + auditEvents.map { $0.value.payload.occurredAt }
        return RecipeOpportunityState(
            schema: 1,
            format: "swiftassist-recipe-opportunity-state",
            topic: topic,
            title: topic.replacingOccurrences(of: "-", with: " "),
            status: lifecycle.status,
            classification: lifecycle.classification,
            observationSHA256: observations.map(\.sha256).sorted(),
            assessmentSHA256: assessments.map(\.sha256).sorted(),
            eventSHA256: auditEvents.map(\.sha256).sorted(),
            evidenceGrades: grades,
            createdAt: dates.min() ?? Date(timeIntervalSince1970: 0),
            updatedAt: dates.max() ?? Date(timeIntervalSince1970: 0)
        )
    }

    public func cluster(snapshot: OpportunityLedgerSnapshot) -> OpportunityClusterReport {
        let topics = Dictionary(grouping: snapshot.observations, by: { $0.value.topic })
        var candidates: [OpportunityClusterCandidate] = []
        let names = topics.keys.sorted()
        for leftIndex in names.indices {
            for rightIndex in names.indices where rightIndex > leftIndex {
                let left = topics[names[leftIndex]] ?? []
                let right = topics[names[rightIndex]] ?? []
                let categories = intersection(
                    left.map { $0.value.gap.category.rawValue },
                    right.map { $0.value.gap.category.rawValue }
                )
                let recipes = intersection(
                    left.compactMap { $0.value.gap.attemptedRecipe },
                    right.compactMap { $0.value.gap.attemptedRecipe }
                )
                let roles = intersection(sourceRoles(left), sourceRoles(right))
                let fields = intersection(intentFields(left), intentFields(right))
                guard !categories.isEmpty || !recipes.isEmpty || !roles.isEmpty || !fields.isEmpty else {
                    continue
                }
                let allFields = Set(intentFields(left) + intentFields(right))
                let variable = allFields.subtracting(fields).sorted()
                let contradictions = contradictoryCount(topic: names[leftIndex], snapshot: snapshot) +
                    contradictoryCount(topic: names[rightIndex], snapshot: snapshot)
                candidates.append(OpportunityClusterCandidate(
                    topics: [names[leftIndex], names[rightIndex]],
                    sharedGapCategories: categories,
                    sharedAttemptedRecipes: recipes,
                    sharedSourceRoles: roles,
                    sharedIntentFields: fields,
                    variableIntentFields: variable,
                    contradictoryObservationCount: contradictions,
                    conclusion: "advisory candidate only; a signed reviewer merge is required"
                ))
            }
        }
        return OpportunityClusterReport(
            schema: 1,
            format: "swiftassist-opportunity-cluster-report",
            candidates: candidates,
            limitations: [
                "Grouping uses exact deterministic evidence intersections, not semantic embeddings or confidence scores.",
                "No candidate changes topic membership or transformation authority.",
                "Contradictory, negative-refusal, invalid, and irrelevant evidence remains visible in its immutable assessment.",
            ]
        )
    }

    public func compare(
        snapshots: [(repository: String, snapshot: OpportunityLedgerSnapshot)],
        topics requestedTopics: [String]
    ) -> OpportunityComparisonReport {
        var entries: [OpportunityComparisonEntry] = []
        for (_, snapshot) in snapshots {
            let available = states(snapshot: snapshot)
            for state in available where requestedTopics.isEmpty || requestedTopics.contains(state.topic) {
                let assessment = snapshot.assessments
                    .filter { $0.value.topic == state.topic }
                    .max { $0.value.version < $1.value.version }?.value
                entries.append(OpportunityComparisonEntry(
                    topic: state.topic,
                    status: state.status,
                    classification: state.classification,
                    observationCount: state.observationSHA256.count,
                    stableOperations: assessment?.stableOperations ?? [],
                    variableInputs: assessment?.variableInputs ?? [],
                    semanticDecisions: assessment?.semanticDecisions ?? [],
                    refusalConditions: assessment?.refusalConditions ?? []
                ))
            }
        }
        return OpportunityComparisonReport(
            schema: 1,
            format: "swiftassist-opportunity-comparison",
            repositories: snapshots.map(\.repository).sorted(),
            entries: entries.sorted { ($0.topic, $0.observationCount) < ($1.topic, $1.observationCount) },
            operationsSharedByEveryEntry: shared(entries.map(\.stableOperations)),
            inputsSharedByEveryEntry: shared(entries.map(\.variableInputs))
        )
    }

    public func gaps(snapshot: OpportunityLedgerSnapshot) -> OpportunityGapReport {
        let grouped = Dictionary(grouping: snapshot.observations) {
            "\($0.value.gap.category.rawValue)|\($0.value.gap.attemptedRecipe ?? "")"
        }
        let values = grouped.values.map { observations -> OpportunityGapSummary in
            let first = observations[0].value
            let packets = observations.flatMap { $0.value.plan?.gapPackets ?? [] }
            return OpportunityGapSummary(
                category: first.gap.category,
                attemptedRecipe: first.gap.attemptedRecipe,
                observationCount: observations.count,
                topics: Array(Set(observations.map { $0.value.topic })).sorted(),
                supportedSurfaces: Array(Set(packets.flatMap(\.supported))).sorted(),
                unsupportedSurfaces: Array(Set(packets.flatMap(\.unsupported))).sorted(),
                nearFitInstalledRecipe: first.gap.attemptedRecipeInstalled == true &&
                    [.nearFitRecipe, .unsupportedIntentShape, .manualExtension].contains(first.gap.category)
            )
        }.sorted {
            ($0.category.rawValue, $0.attemptedRecipe ?? "") <
                ($1.category.rawValue, $1.attemptedRecipe ?? "")
        }
        return OpportunityGapReport(schema: 1, format: "swiftassist-opportunity-gap-report", gaps: values)
    }

    public func value(snapshot: OpportunityLedgerSnapshot) -> OpportunityValueReport {
        let now = Date()
        let active = activeEvents(snapshot.events, at: now)
        let entries = states(snapshot: snapshot, now: now).map { state -> OpportunityValueEntry in
            let observations = effectiveObservations(
                topic: state.topic,
                snapshot: snapshot,
                events: active
            )
            let events = active.filter { $0.value.payload.topic == state.topic }
            let fileCounts = observations.map { $0.value.change.productPathCount }
            let declarationCounts = observations.map { $0.value.change.declarationCount }
            let byteCounts = observations.map { observation in
                observation.value.change.paths.filter { $0.scope == .productChange }
                    .reduce(0) { $0 + abs($1.byteDelta) }
            }
            let verifiable = observations.filter { observation in
                observation.value.proof?.status == .passed || observation.value.review.passed
            }.count
            let latest = snapshot.assessments.filter { $0.value.topic == state.topic }
                .max { $0.value.version < $1.value.version }?.value
            return OpportunityValueEntry(
                topic: state.topic,
                observationCount: observations.count,
                reviewedObservationCount: observations.filter { $0.value.review.passed }.count,
                exemplaryImplementationCount: events.filter {
                    $0.value.payload.kind == .implementationMarkedExemplary
                }.count,
                rejectedImplementationCount: events.filter {
                    $0.value.payload.kind == .opportunityRejected || $0.value.payload.evidenceGrade == .rejected
                }.count,
                medianFilesChanged: median(fileCounts),
                medianDeclarationsChanged: median(declarationCounts),
                medianManualSourceBytes: median(byteCounts),
                reviewDefectsFound: observations.reduce(0) {
                    $0 + $1.value.change.reviewFindingCount
                },
                medianAgentVisibleContextBytes: nil,
                medianCompileRepairAttempts: nil,
                reviewerFutureUseEstimate: observations.compactMap {
                    $0.value.suggestions.recurrenceRationale
                }.last,
                verificationFeasibility: verifiable == observations.count ? "high" :
                    (verifiable > 0 ? "partial" : "unproven"),
                authoringComplexity: complexity(latest),
                transformationClass: latest?.transformationClass,
                likelyDestination: state.classification,
                expectedMaintenanceFactors: maintenanceFactors(latest),
                notEstablished: [
                    "agent-visible context bytes are not present in current review artifacts",
                    "compile-repair attempts are not present in current review artifacts",
                    "future use is qualitative reviewer evidence, not an inferred forecast",
                ]
            )
        }
        return OpportunityValueReport(
            schema: 1,
            format: "swiftassist-opportunity-value-report",
            entries: entries,
            scoringPolicy: "Dimensions are reported independently; SwiftAssist does not compute an opaque ROI or quality score."
        )
    }

    public func unresolved(snapshot: OpportunityLedgerSnapshot) -> OpportunityUnresolvedReport {
        let terminal: Set<OpportunityStatus> = [.admitted, .rejected, .remainSemantic, .superseded, .deprecated]
        let entries = states(snapshot: snapshot).compactMap { state -> OpportunityUnresolvedEntry? in
            guard !terminal.contains(state.status) else { return nil }
            var reasons: [String] = []
            if state.assessmentSHA256.isEmpty { reasons.append("no complete assessment") }
            if state.classification == nil || state.classification == .insufficientEvidence {
                reasons.append("institutional destination is unresolved")
            }
            if state.status == .approvedForDesign || state.status == .scaffolded || state.status == .implementing {
                reasons.append("candidate has not reached signed admission")
            }
            return OpportunityUnresolvedEntry(topic: state.topic, status: state.status, reasons: reasons)
        }
        return OpportunityUnresolvedReport(
            schema: 1,
            format: "swiftassist-opportunity-unresolved-report",
            entries: entries,
            validationFailures: snapshot.validationFailures
        )
    }

    private static let recipeDestinations: Set<OpportunityDisposition> = [
        .recipeEvolution, .newRecipe, .newBuiltInRecipe,
    ]

    private func topics(in event: OpportunityStoredEvent) -> [String] {
        let payload = event.value.payload
        return [payload.topic, payload.targetTopic].compactMap { $0 } +
            payload.sourceTopics + payload.assignments.map(\.topic)
    }

    private func involves(_ event: OpportunityStoredEvent, topic: String) -> Bool {
        let payload = event.value.payload
        return payload.topic == topic || payload.targetTopic == topic ||
            payload.sourceTopics.contains(topic) ||
            payload.assignments.contains { $0.topic == topic }
    }

    private func lifecycle(
        observationCount: Int,
        latestAssessment: OpportunityStoredAssessment?,
        events: [OpportunityStoredEvent],
        topic: String
    ) -> (status: OpportunityStatus, classification: OpportunityDisposition?) {
        var classification = latestAssessment?.value.disposition
        var status: OpportunityStatus = observationCount > 1 ? .accumulating : .observed
        if latestAssessment != nil { status = .candidate }
        for event in events.sorted(by: eventOrder) {
            apply(event, to: &status, classification: &classification, topic: topic)
        }
        return (status, classification)
    }

    private func apply(
        _ event: OpportunityStoredEvent,
        to status: inout OpportunityStatus,
        classification: inout OpportunityDisposition?,
        topic: String
    ) {
        switch event.value.payload.kind {
        case .opportunityClassified:
            classification = event.value.payload.classification
            if let classification, !Self.recipeDestinations.contains(classification) {
                status = .remainSemantic
            }
        case .candidateDesignApproved: status = .approvedForDesign
        case .recipeScaffolded: status = .scaffolded
        case .recipeImplementationReviewed: status = .implementing
        case .recipeAdmitted: status = .admitted
        case .recipeDeprecated, .recipeRevoked: status = .deprecated
        case .opportunityRejected: status = .rejected
        case .opportunitiesMerged where event.value.payload.sourceTopics.contains(topic):
            status = .superseded
        default: break
        }
    }

    private func effectiveObservations(
        topic: String,
        snapshot: OpportunityLedgerSnapshot,
        events: [OpportunityStoredEvent]? = nil
    ) -> [OpportunityStoredObservation] {
        var assignment = Dictionary(uniqueKeysWithValues: snapshot.observations.map { ($0.sha256, $0.value.topic) })
        for event in (events ?? activeEvents(snapshot.events, at: Date())).sorted(by: eventOrder) {
            switch event.value.payload.kind {
            case .opportunitiesMerged:
                guard let target = event.value.payload.targetTopic else { continue }
                for (hash, current) in assignment where event.value.payload.sourceTopics.contains(current) {
                    assignment[hash] = target
                }
            case .opportunitySplit:
                for value in event.value.payload.assignments { assignment[value.observationSHA256] = value.topic }
            default: break
            }
        }
        return snapshot.observations.filter { assignment[$0.sha256] == topic }
    }

    /// Returns decisions that are currently live after expiry and append-only
    /// supersession are applied. Walking newest-to-oldest means superseding a
    /// supersession restores the earlier decision instead of hiding it forever.
    private func activeEvents(
        _ events: [OpportunityStoredEvent],
        at now: Date
    ) -> [OpportunityStoredEvent] {
        let unexpired = events.filter { event in
            guard event.value.payload.occurredAt <= now else { return false }
            return event.value.payload.role == .observer ||
                event.value.payload.validUntil.map { now <= $0 } == true
        }
        var superseded: Set<String> = []
        var active: [OpportunityStoredEvent] = []
        for event in unexpired.sorted(by: eventOrder).reversed() {
            guard !superseded.contains(event.sha256) else { continue }
            active.append(event)
            if event.value.payload.kind == .decisionSuperseded,
               let target = event.value.payload.supersedesEventSHA256 {
                superseded.insert(target)
            }
        }
        return active.reversed()
    }

    private func evidenceGrades(
        _ observation: OpportunityStoredObservation,
        events: [OpportunityStoredEvent]
    ) -> Set<OpportunityEvidenceGrade> {
        var result: Set<OpportunityEvidenceGrade> = [.raw]
        if observation.value.review.passed { result.insert(.reviewed) }
        if let proof = observation.value.proof {
            if proof.checks.contains(where: { $0.name.localizedCaseInsensitiveContains("build") && $0.status == .passed }) {
                result.insert(.buildVerified)
            }
            if proof.checks.contains(where: { $0.name.localizedCaseInsensitiveContains("test") && $0.status == .passed }) {
                result.insert(.testVerified)
            }
            if proof.status == .passed { result.insert(.analysisVerified) }
        }
        for event in events where event.value.payload.observationSHA256.contains(observation.sha256) {
            if let grade = event.value.payload.evidenceGrade { result.insert(grade) }
        }
        return result
    }

    private func contradictoryCount(topic: String, snapshot: OpportunityLedgerSnapshot) -> Int {
        snapshot.assessments.filter { $0.value.topic == topic }.reduce(0) { count, assessment in
            count + assessment.value.observationCoverage.filter { $0.disposition == .contradictory }.count
        }
    }

    private func sourceRoles(_ observations: [OpportunityStoredObservation]) -> [String] {
        observations.flatMap { $0.value.change.paths.compactMap { $0.sourceRole?.rawValue } }
    }

    private func intentFields(_ observations: [OpportunityStoredObservation]) -> [String] {
        observations.flatMap { $0.value.suggestions.candidateIntentFields }
    }

    private func eventOrder(_ lhs: OpportunityStoredEvent, _ rhs: OpportunityStoredEvent) -> Bool {
        (lhs.value.payload.occurredAt, lhs.value.payload.id) <
            (rhs.value.payload.occurredAt, rhs.value.payload.id)
    }

    private func intersection(_ lhs: [String], _ rhs: [String]) -> [String] {
        Set(lhs).intersection(rhs).sorted()
    }

    private func shared(_ values: [[String]]) -> [String] {
        guard var result = values.first.map(Set.init) else { return [] }
        for value in values.dropFirst() { result.formIntersection(value) }
        return result.sorted()
    }

    private func median(_ values: [Int]) -> Int {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        if sorted.count.isMultiple(of: 2) {
            return (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        }
        return sorted[sorted.count / 2]
    }

    private func complexity(_ assessment: RecipeOpportunityAssessment?) -> String {
        guard let assessment else { return "unassessed" }
        let dimensions = assessment.stableOperations.count + assessment.variableInputs.count +
            assessment.refusalConditions.count + assessment.verificationRequirements.count
        return dimensions <= 8 ? "low" : (dimensions <= 20 ? "medium" : "high")
    }

    private func maintenanceFactors(_ assessment: RecipeOpportunityAssessment?) -> [String] {
        guard let assessment else { return ["candidate design is not yet assessed"] }
        var result = assessment.semanticDecisions.map { "caller-owned semantic input: \($0)" }
        result += assessment.refusalConditions.map { "refusal surface: \($0)" }
        return result.sorted()
    }
}
