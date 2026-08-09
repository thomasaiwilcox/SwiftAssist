import Foundation

public struct OpportunityLedgerValidationFailure: Codable, Hashable, Sendable {
    public let path: String
    public let detail: String
}

public struct OpportunityStoredObservation: Sendable {
    public let path: String
    public let sha256: String
    public let value: RecipeOpportunityObservation
}

public struct OpportunityStoredAssessment: Sendable {
    public let path: String
    public let sha256: String
    public let value: RecipeOpportunityAssessment
}

public struct OpportunityLedgerSnapshot: Sendable {
    public let observations: [OpportunityStoredObservation]
    public let assessments: [OpportunityStoredAssessment]
    public let events: [OpportunityStoredEvent]
    public let validationFailures: [OpportunityLedgerValidationFailure]
}

private struct OpportunityReportCounters {
    var categories: [String: Int] = [:]
    var recipeVersions: [String: Int] = [:]
    var planAssessments: [String: Int] = [:]
    var decisionIDs: [String: Int] = [:]
    var blockerText: [String: Int] = [:]
    var manualExtensionPoints: [String: Int] = [:]
}

public struct OpportunityLedger: Sendable {
    public let projectRoot: URL
    public let ledgerRoot: URL
    public let evidenceResolver: OpportunityEvidenceResolver

    public init(
        projectRoot: URL,
        evidenceResolver: OpportunityEvidenceResolver = OpportunityEvidenceResolver()
    ) {
        let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        self.projectRoot = root
        self.ledgerRoot = root.appendingPathComponent(
            ".swiftassist/opportunities",
            isDirectory: true
        )
        self.evidenceResolver = evidenceResolver
    }

    private var snapshotBuilder: OpportunityLedgerSnapshotBuilder {
        OpportunityLedgerSnapshotBuilder(
            projectRoot: projectRoot,
            ledgerRoot: ledgerRoot,
            evidenceResolver: evidenceResolver
        )
    }

    @discardableResult
    public func recordObservation(
        requestURL: URL,
        outputURL: URL? = nil,
        recordedAt: Date = Date()
    ) throws -> OpportunityStoredObservation {
        let request = try OpportunityObservationRequest.load(from: requestURL)
        let target = try observationOutputURL(id: request.id, explicit: outputURL)
        let before = try snapshot()
        let sameID = before.observations.first { $0.value.id == request.id }
        if let sameID, sameID.path != relative(target) {
            throw OpportunityDocumentError.ledgerConflict(
                "observation ID '\(request.id)' already exists at \(sameID.path)"
            )
        }
        let timestamp = sameID?.value.recordedAt ?? canonicalTimestamp(recordedAt)
        let evidence = try evidenceResolver.resolve(request: request, projectRoot: projectRoot)
        for superseded in request.supersedesObservationSHA256 {
            guard before.observations.contains(where: { $0.sha256 == superseded }) else {
                throw OpportunityDocumentError.invalidDocument(
                    "superseded observation \(superseded) is absent from the ledger"
                )
            }
        }
        let observation = RecipeOpportunityObservation(
            id: request.id,
            topic: request.topic,
            repositoryIdentity: repositoryIdentity(for: evidence.review),
            toolVersion: SwiftAssistVersion.current,
            recordedAt: timestamp,
            task: evidence.task,
            review: evidence.review,
            transformationRegistrySHA256: evidenceResolver.registry.fingerprint,
            scenarioCatalogSHA256: evidenceResolver.scenarioCatalog.fingerprint,
            gap: evidence.gap,
            change: evidence.change,
            suggestions: evidence.suggestions,
            plan: evidence.plan,
            proof: evidence.proof,
            supersedesObservationSHA256: request.supersedesObservationSHA256
        )
        try OpportunityDocumentLoader.validate(observation)
        let hash = try OpportunityDocumentLoader.canonicalSHA256(observation)
        guard !observation.supersedesObservationSHA256.contains(hash) else {
            throw OpportunityDocumentError.invalidDocument(
                "an observation cannot supersede its own content hash"
            )
        }
        let data = try OpportunityDocumentLoader.prettyData(observation)
        if let existing = sameID {
            guard existing.sha256 == hash else {
                throw OpportunityDocumentError.ledgerConflict(
                    "observation ID '\(request.id)' is already bound to different content"
                )
            }
            return existing
        }
        try writeNew(data, to: target)
        return OpportunityStoredObservation(
            path: relative(target),
            sha256: hash,
            value: observation
        )
    }

    @discardableResult
    public func recordAssessment(
        requestURL: URL,
        outputURL: URL? = nil,
        createdAt: Date = Date()
    ) throws -> OpportunityStoredAssessment {
        let request = try OpportunityAssessmentRequest.load(from: requestURL)
        let target = try assessmentOutputURL(
            id: request.id,
            version: request.version,
            explicit: outputURL
        )
        let before = try snapshot()
        guard before.validationFailures.isEmpty else {
            let paths = before.validationFailures.map(\.path).sorted().joined(separator: ", ")
            throw OpportunityDocumentError.invalidDocument(
                "assessment requires a fully valid ledger; repair or supersede invalid artifacts first: \(paths)"
            )
        }
        let topicObservations = before.observations.filter { $0.value.topic == request.topic }
        guard !topicObservations.isEmpty else {
            throw OpportunityDocumentError.invalidDocument(
                "topic '\(request.topic)' has no valid observations"
            )
        }
        let expectedHashes = topicObservations.map(\.sha256).sorted()
        let suppliedHashes = request.observationCoverage.map(\.observationSHA256).sorted()
        guard suppliedHashes == expectedHashes else {
            let missing = Set(expectedHashes).subtracting(suppliedHashes).sorted()
            let extra = Set(suppliedHashes).subtracting(expectedHashes).sorted()
            throw OpportunityDocumentError.invalidDocument(
                "assessment coverage is incomplete; missing=\(missing), extra=\(extra)"
            )
        }
        let existing = before.assessments.first {
            $0.value.id == request.id && $0.value.version == request.version
        }
        if let existing, existing.path != relative(target) {
            throw OpportunityDocumentError.ledgerConflict(
                "assessment \(request.id) v\(request.version) already exists at \(existing.path)"
            )
        }
        if let supersedes = request.supersedesAssessmentSHA256 {
            guard let prior = before.assessments.first(where: { $0.sha256 == supersedes }),
                  prior.value.topic == request.topic else {
                throw OpportunityDocumentError.invalidDocument(
                    "superseded assessment is absent or belongs to another topic"
                )
            }
        }
        try validateAssessmentMeaning(request)
        let timestamp = existing?.value.createdAt ?? canonicalTimestamp(createdAt)
        let assessment = makeAssessment(
            request: request,
            expectedHashes: expectedHashes,
            timestamp: timestamp
        )
        try OpportunityDocumentLoader.validate(assessment)
        let hash = try OpportunityDocumentLoader.canonicalSHA256(assessment)
        let data = try OpportunityDocumentLoader.prettyData(assessment)
        if let existing {
            guard existing.sha256 == hash else {
                throw OpportunityDocumentError.ledgerConflict(
                    "assessment \(request.id) v\(request.version) is bound to different content"
                )
            }
            return existing
        }
        let afterResolution = try snapshot().observations
            .filter { $0.value.topic == request.topic }
            .map(\.sha256).sorted()
        guard afterResolution == expectedHashes else {
            throw OpportunityDocumentError.staleAssessment
        }
        try writeNew(data, to: target)
        return OpportunityStoredAssessment(
            path: relative(target),
            sha256: hash,
            value: assessment
        )
    }

    @discardableResult
    public func recordEvent(
        _ event: OpportunityLedgerEvent,
        outputURL: URL? = nil,
        now: Date = Date()
    ) throws -> OpportunityStoredEvent {
        try OpportunityEventDocument.validate(event)
        let before = try snapshot()
        let target = try eventOutputURL(id: event.payload.id, explicit: outputURL)
        guard before.events.allSatisfy({ $0.value.payload.id != event.payload.id }) else {
            throw OpportunityDocumentError.ledgerConflict(
                "event ID '\(event.payload.id)' already exists"
            )
        }
        let (opportunityPolicy, _, _) = try OpportunityAuthorityPolicy.discover(in: projectRoot)
        let recipePolicy: RecipeTrustPolicy?
        if event.payload.role == .observer {
            recipePolicy = nil
        } else {
            recipePolicy = try RecipeTrustPolicy.discover(in: projectRoot).0
        }
        try OpportunityEventDocument.validateAuthority(
            event,
            opportunityPolicy: opportunityPolicy,
            recipePolicy: recipePolicy,
            now: now
        )
        try snapshotBuilder.validateNewEventReferences(event, snapshot: before)
        let hash = try OpportunityDocumentLoader.canonicalSHA256(event)
        if event.payload.supersedesEventSHA256 == hash {
            throw OpportunityDocumentError.invalidDocument("an event cannot supersede itself")
        }
        try writeNew(try OpportunityDocumentLoader.prettyData(event), to: target)
        return OpportunityStoredEvent(path: relative(target), sha256: hash, value: event)
    }

    private func makeAssessment(
        request: OpportunityAssessmentRequest,
        expectedHashes: [String],
        timestamp: Date
    ) -> RecipeOpportunityAssessment {
        RecipeOpportunityAssessment(
            id: request.id,
            version: request.version,
            topic: request.topic,
            toolVersion: SwiftAssistVersion.current,
            createdAt: timestamp,
            topicObservationSetSHA256: OpportunityDocumentLoader.observationSetSHA256(
                expectedHashes
            ),
            observationCoverage: request.observationCoverage.map {
                AssessmentObservationCoverage(
                    observationSHA256: $0.observationSHA256,
                    disposition: $0.disposition,
                    rationale: $0.rationale
                )
            },
            disposition: request.disposition,
            transformationClass: request.transformationClass,
            ownershipModes: request.ownershipModes,
            intentSchema: request.intentSchema,
            changeContract: request.changeContract,
            architectureBudgets: request.architectureBudgets,
            stableOperations: request.stableOperations,
            variableInputs: request.variableInputs,
            semanticDecisions: request.semanticDecisions,
            refusalConditions: request.refusalConditions,
            verificationRequirements: request.verificationRequirements,
            selectedExemplarSHA256: request.selectedExemplarSHA256,
            limitations: request.limitations,
            supersedesAssessmentSHA256: request.supersedesAssessmentSHA256
        )
    }

    public func snapshot() throws -> OpportunityLedgerSnapshot {
        try snapshotBuilder.build()
    }


    public func observation(identifier: String) throws -> OpportunityStoredObservation {
        let values = try snapshot().observations.filter {
            $0.value.id == identifier || $0.sha256 == identifier
        }
        guard values.count == 1, let value = values.first else {
            throw OpportunityDocumentError.invalidDocument(
                values.isEmpty
                    ? "no observation matches '\(identifier)'"
                    : "observation identifier '\(identifier)' is ambiguous"
            )
        }
        return value
    }

    public func assessment(identifier: String) throws -> OpportunityStoredAssessment {
        let values = try snapshot().assessments.filter {
            $0.value.id == identifier || $0.sha256 == identifier
        }
        guard values.count == 1, let value = values.first else {
            throw OpportunityDocumentError.invalidDocument(
                values.isEmpty
                    ? "no assessment matches '\(identifier)'"
                    : "assessment identifier '\(identifier)' is ambiguous; use its hash"
            )
        }
        return value
    }

    public func report(topic: String) throws -> OpportunityTopicReport {
        let snapshot = try snapshot()
        let observations = snapshot.observations.filter { $0.value.topic == topic }
        guard !observations.isEmpty else {
            throw OpportunityDocumentError.invalidDocument(
                "topic '\(topic)' has no valid observations"
            )
        }
        let hashes = observations.map(\.sha256).sorted()
        let observationSummaries = observations.map(OpportunityObservationSummary.init)
        let assessmentSummaries = snapshot.assessments
            .filter { $0.value.topic == topic }
            .map { stored in
                OpportunityAssessmentSummary(stored: stored, currentHashes: hashes)
            }
        let counters = reportCounters(observations)
        return OpportunityTopicReport(
            schemaVersion: 1,
            format: "swiftassist-recipe-opportunity-topic-report",
            topic: topic,
            observationSetSHA256: OpportunityDocumentLoader.observationSetSHA256(hashes),
            firstRecordedAt: OpportunityDocumentCodec.iso8601(
                observations.map { $0.value.recordedAt }.min() ?? Date(timeIntervalSince1970: 0)
            ),
            lastRecordedAt: OpportunityDocumentCodec.iso8601(
                observations.map { $0.value.recordedAt }.max() ?? Date(timeIntervalSince1970: 0)
            ),
            observations: observationSummaries,
            assessments: assessmentSummaries,
            events: snapshot.events.filter {
                $0.value.payload.topic == topic || $0.value.payload.targetTopic == topic ||
                    $0.value.payload.sourceTopics.contains(topic)
            }.map(OpportunityEventSummary.init),
            state: OpportunityIntelligence().state(topic: topic, snapshot: snapshot),
            reviewPassedCount: observations.filter { $0.value.review.passed }.count,
            planBackedCount: observations.filter { $0.value.plan != nil }.count,
            proofPassedCount: observations.filter { $0.value.proof?.status == .passed }.count,
            productPathCount: observations.reduce(0) {
                $0 + $1.value.change.productPathCount
            },
            governancePathCount: observations.reduce(0) {
                $0 + $1.value.change.governancePathCount
            },
            valueDimensions: valueDimensions(observations),
            categories: counters.categories,
            recipeVersions: counters.recipeVersions,
            planAssessments: counters.planAssessments,
            decisionIDs: counters.decisionIDs,
            blockerText: counters.blockerText,
            manualExtensionPoints: counters.manualExtensionPoints,
            limitations: reportLimitations(snapshot: snapshot, observations: observations)
        )
    }

    private func reportCounters(
        _ observations: [OpportunityStoredObservation]
    ) -> OpportunityReportCounters {
        var result = OpportunityReportCounters()
        for observation in observations {
            result.categories[observation.value.gap.category.rawValue, default: 0] += 1
            if let recipe = observation.value.gap.attemptedRecipe {
                result.recipeVersions[recipe, default: 0] += 1
            }
            guard let plan = observation.value.plan else { continue }
            result.planAssessments[plan.assessment.rawValue, default: 0] += 1
            for id in plan.decisionIDs { result.decisionIDs[id, default: 0] += 1 }
            for blocker in plan.blockers { result.blockerText[blocker, default: 0] += 1 }
            for point in plan.manualExtensionPoints {
                result.manualExtensionPoints[point, default: 0] += 1
            }
        }
        return result
    }

    private func valueDimensions(
        _ observations: [OpportunityStoredObservation]
    ) -> OpportunityValueDimensions {
        let metrics = observations.map { $0.value.change.reviewMetrics }
        return OpportunityValueDimensions(
            filesAdded: metrics.reduce(0) { $0 + $1.filesAdded },
            filesRemoved: metrics.reduce(0) { $0 + $1.filesRemoved },
            filesModified: metrics.reduce(0) { $0 + $1.filesModified },
            declarationsAdded: metrics.reduce(0) { $0 + $1.declarationsAdded },
            declarationsRemoved: metrics.reduce(0) { $0 + $1.declarationsRemoved },
            declarationsModified: metrics.reduce(0) { $0 + $1.declarationsModified },
            publicSymbolsAdded: metrics.reduce(0) { $0 + $1.publicSymbolsAdded },
            publicSymbolsRemoved: metrics.reduce(0) { $0 + $1.publicSymbolsRemoved },
            syntaxPublicAPIGrowth: metrics.reduce(0) { $0 + $1.syntaxPublicAPIGrowth },
            dependencyEdgesAdded: metrics.reduce(0) { $0 + $1.dependencyEdgesAdded },
            productionLineDelta: metrics.reduce(0) { $0 + $1.productionLineDelta },
            changedByteDelta: observations.reduce(0) { partial, observation in
                partial + observation.value.change.paths.reduce(0) { $0 + $1.byteDelta }
            }
        )
    }

    private func reportLimitations(
        snapshot: OpportunityLedgerSnapshot,
        observations: [OpportunityStoredObservation]
    ) -> [String] {
        var result = snapshot.validationFailures.map {
            "Invalid ledger artifact \($0.path): \($0.detail)"
        }
        result += [
            "Operational artifacts are excluded by change review and are not occurrence evidence.",
            "A topic is only a stable grouping label; it does not establish mechanical equivalence, recurrence, destination, or candidate status.",
        ]
        if observations.contains(where: { $0.value.change.overflow != nil }) {
            result.append(
                "Indexed byte delta includes only the bounded inline path indexes; full path and declaration evidence is retained in content-addressed overflow artifacts."
            )
        }
        return result.sorted()
    }

    public func writeReport(_ data: Data, to outputURL: URL) throws {
        let output = outputURL.standardizedFileURL
        let reportsRoot = reportsDirectory.standardizedFileURL
        guard output.path.hasPrefix(reportsRoot.path + "/"),
              ["json", "md"].contains(output.pathExtension.lowercased()) else {
            throw OpportunityDocumentError.unsafePath(output.path)
        }
        try OpportunityPathSecurity.ensureDirectory(
            output.deletingLastPathComponent(),
            projectRoot: projectRoot
        )
        let relative = WorkspaceLoader.relativePath(output, from: reportsRoot)
        let admitted: URL
        do {
            admitted = try AtomicWorkspaceTransaction.containedURL(
                relative,
                root: reportsRoot,
                allowMissing: true
            )
        } catch {
            throw OpportunityDocumentError.unsafePath(output.path)
        }
        if FileManager.default.fileExists(atPath: admitted.path) {
            try OpportunityPathSecurity.requireRegularNonSymlink(admitted)
        }
        try data.write(to: admitted, options: .atomic)
    }

    private var observationsDirectory: URL {
        ledgerRoot.appendingPathComponent("observations", isDirectory: true)
    }

    private var assessmentsDirectory: URL {
        ledgerRoot.appendingPathComponent("assessments", isDirectory: true)
    }

    private var eventsDirectory: URL {
        ledgerRoot.appendingPathComponent("events", isDirectory: true)
    }

    private var reportsDirectory: URL {
        ledgerRoot.appendingPathComponent("reports", isDirectory: true)
    }

    private func observationOutputURL(id: String, explicit: URL?) throws -> URL {
        try admittedOutput(
            explicit ?? observationsDirectory.appendingPathComponent("\(id).json"),
            root: observationsDirectory,
            expectedName: "\(id).json"
        )
    }

    private func assessmentOutputURL(
        id: String,
        version: Int,
        explicit: URL?
    ) throws -> URL {
        try admittedOutput(
            explicit ?? assessmentsDirectory.appendingPathComponent("\(id)-v\(version).json"),
            root: assessmentsDirectory,
            expectedName: "\(id)-v\(version).json"
        )
    }

    private func eventOutputURL(id: String, explicit: URL?) throws -> URL {
        try admittedOutput(
            explicit ?? eventsDirectory.appendingPathComponent("\(id).json"),
            root: eventsDirectory,
            expectedName: "\(id).json"
        )
    }

    private func admittedOutput(
        _ output: URL,
        root: URL,
        expectedName: String
    ) throws -> URL {
        let value = output.standardizedFileURL
        let admittedRoot = root.standardizedFileURL
        guard value.path.hasPrefix(admittedRoot.path + "/"),
              value.lastPathComponent == expectedName,
              value.pathExtension == "json" else {
            throw OpportunityDocumentError.unsafePath(value.path)
        }
        return value
    }

    private func writeNew(_ data: Data, to url: URL) throws {
        let fileManager = FileManager.default
        try OpportunityPathSecurity.ensureDirectory(
            url.deletingLastPathComponent(),
            projectRoot: projectRoot
        )
        guard !fileManager.fileExists(atPath: url.path) else {
            throw OpportunityDocumentError.ledgerConflict(
                "refusing to overwrite \(relative(url))"
            )
        }
        let staging = url.deletingLastPathComponent().appendingPathComponent(
            ".\(url.lastPathComponent).\(UUID().uuidString).staging"
        )
        defer {
            // best-effort: the unique staging inode is never an immutable ledger artifact
            try? fileManager.removeItem(at: staging)
        }
        try data.write(to: staging, options: .atomic)
        do {
            // A hard link publishes a fully written inode and fails if another writer
            // won the immutable destination between the existence check and this call.
            try fileManager.linkItem(at: staging, to: url)
        } catch CocoaError.fileWriteFileExists {
            throw OpportunityDocumentError.ledgerConflict(
                "refusing to overwrite \(relative(url))"
            )
        }
    }


    private func canonicalTimestamp(_ value: Date) -> Date {
        Date(timeIntervalSince1970: floor(value.timeIntervalSince1970))
    }

    private func repositoryIdentity(for review: OpportunityReviewBinding) -> String {
        if let policy = try? RecipeTrustPolicy.discover(in: projectRoot).0 {
            return policy.repositoryIdentity
        }
        let declaration = projectRoot.appendingPathComponent(".swiftassist/repository-identity")
        if let values = try? declaration.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
           values.isRegularFile == true, values.isSymbolicLink != true,
           let value = try? String(contentsOf: declaration, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty, value.utf8.count <= 256, !value.contains("\n") {
            return value
        }
        return "snapshot-lineage:\(review.baseTopologySHA256)"
    }


    private func validateAssessmentMeaning(_ request: OpportunityAssessmentRequest) throws {
        let recipeDisposition = request.disposition == .recipeEvolution ||
            request.disposition == .newRecipe || request.disposition == .newBuiltInRecipe
        if recipeDisposition {
            guard request.transformationClass != nil,
                  !request.stableOperations.isEmpty,
                  !request.refusalConditions.isEmpty,
                  !request.verificationRequirements.isEmpty else {
                throw OpportunityDocumentError.invalidDocument(
                    "recipe assessments require transformationClass, stableOperations, refusalConditions, and verificationRequirements"
                )
            }
        } else if request.transformationClass != nil {
            throw OpportunityDocumentError.invalidDocument(
                "non-recipe dispositions must not claim a transformation class"
            )
        }
        let coverage = Dictionary(uniqueKeysWithValues: request.observationCoverage.map {
            ($0.observationSHA256, $0.disposition)
        })
        guard request.selectedExemplarSHA256.allSatisfy({ coverage[$0] == .supporting }) else {
            throw OpportunityDocumentError.invalidDocument(
                "selected exemplars must be supporting covered observations"
            )
        }
    }

    private func relative(_ url: URL) -> String {
        WorkspaceLoader.relativePath(url.standardizedFileURL, from: projectRoot)
    }
}
