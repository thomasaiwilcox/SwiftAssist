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
        try validateNewEventReferences(event, snapshot: before)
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
        let observationsResult = try loadDocuments(
            directory: observationsDirectory,
            loader: OpportunityDocumentLoader.loadObservation,
            hash: OpportunityDocumentLoader.canonicalSHA256
        )
        let assessmentsResult = try loadDocuments(
            directory: assessmentsDirectory,
            loader: OpportunityDocumentLoader.loadAssessment,
            hash: OpportunityDocumentLoader.canonicalSHA256
        )
        let eventsResult = try loadDocuments(
            directory: eventsDirectory,
            loader: OpportunityEventDocument.load,
            hash: OpportunityDocumentLoader.canonicalSHA256
        )
        var validationFailures = observationsResult.failures + assessmentsResult.failures +
            eventsResult.failures
        var observations = validateObservations(
            observationsResult.values,
            failures: &validationFailures
        )
        var assessments = validateAssessments(
            assessmentsResult.values,
            observations: observations,
            failures: &validationFailures
        )
        var events = validateEvents(
            eventsResult.values,
            observations: observations,
            assessments: assessments,
            failures: &validationFailures
        )
        observations.sort {
            ($0.value.recordedAt, $0.value.id) < ($1.value.recordedAt, $1.value.id)
        }
        assessments.sort {
            ($0.value.topic, $0.value.id, $0.value.version) <
                ($1.value.topic, $1.value.id, $1.value.version)
        }
        events.sort {
            ($0.value.payload.occurredAt, $0.value.payload.id) <
                ($1.value.payload.occurredAt, $1.value.payload.id)
        }
        return OpportunityLedgerSnapshot(
            observations: observations,
            assessments: assessments,
            events: events,
            validationFailures: validationFailures.sorted {
                ($0.path, $0.detail) < ($1.path, $1.detail)
            }
        )
    }

    private func validateEvents(
        _ loaded: [LoadedDocument<OpportunityLedgerEvent>],
        observations: [OpportunityStoredObservation],
        assessments: [OpportunityStoredAssessment],
        failures: inout [OpportunityLedgerValidationFailure]
    ) -> [OpportunityStoredEvent] {
        var values = loaded.map {
            OpportunityStoredEvent(path: $0.path, sha256: $0.sha256, value: $0.value)
        }.filter { stored in
            let expected = ".swiftassist/opportunities/events/\(stored.value.payload.id).json"
            guard stored.path == expected else {
                failures.append(.init(path: stored.path, detail: "event filename must be \(expected)"))
                return false
            }
            return true
        }
        let duplicates = duplicateValues(values.map { $0.value.payload.id })
        failures.append(contentsOf: duplicates.map {
            .init(path: ".swiftassist/opportunities/events", detail: "event ID '\($0)' appears more than once")
        })
        values.removeAll { duplicates.contains($0.value.payload.id) }
        let observationsByHash = Dictionary(uniqueKeysWithValues: observations.map { ($0.sha256, $0) })
        let assessmentsByHash = Dictionary(uniqueKeysWithValues: assessments.map { ($0.sha256, $0) })
        let opportunityPolicy = try? OpportunityAuthorityPolicy.discover(in: projectRoot).0
        let recipePolicy = try? RecipeTrustPolicy.discover(in: projectRoot).0
        values.removeAll { stored in
            do {
                guard let opportunityPolicy else {
                    throw OpportunityDocumentError.artifactUnavailable(".swiftassist/opportunity-policy.yml")
                }
                try OpportunityEventDocument.validateAuthority(
                    stored.value,
                    opportunityPolicy: opportunityPolicy,
                    recipePolicy: recipePolicy,
                    now: stored.value.payload.occurredAt
                )
                return false
            } catch {
                failures.append(.init(path: stored.path, detail: error.localizedDescription))
                return true
            }
        }
        while true {
            let eventsByHash = Dictionary(uniqueKeysWithValues: values.map { ($0.sha256, $0) })
            let invalid = values.compactMap { stored -> (OpportunityStoredEvent, Error)? in
                do {
                    try validateEventReferences(
                        stored.value,
                        observationsByHash: observationsByHash,
                        assessmentsByHash: assessmentsByHash,
                        eventsByHash: eventsByHash
                    )
                    return nil
                } catch {
                    return (stored, error)
                }
            }
            guard !invalid.isEmpty else { return values }
            failures.append(contentsOf: invalid.map {
                .init(path: $0.0.path, detail: $0.1.localizedDescription)
            })
            let invalidHashes = Set(invalid.map { $0.0.sha256 })
            values.removeAll { invalidHashes.contains($0.sha256) }
        }
    }

    private func validateNewEventReferences(
        _ event: OpportunityLedgerEvent,
        snapshot: OpportunityLedgerSnapshot
    ) throws {
        try validateEventReferences(
            event,
            observationsByHash: Dictionary(
                uniqueKeysWithValues: snapshot.observations.map { ($0.sha256, $0) }
            ),
            assessmentsByHash: Dictionary(
                uniqueKeysWithValues: snapshot.assessments.map { ($0.sha256, $0) }
            ),
            eventsByHash: Dictionary(
                uniqueKeysWithValues: snapshot.events.map { ($0.sha256, $0) }
            )
        )
    }

    private func validateEventReferences(
        _ event: OpportunityLedgerEvent,
        observationsByHash: [String: OpportunityStoredObservation],
        assessmentsByHash: [String: OpportunityStoredAssessment],
        eventsByHash: [String: OpportunityStoredEvent]
    ) throws {
        let payload = event.payload
        let referencedObservations = payload.observationSHA256 +
            payload.assignments.map(\.observationSHA256)
        try validateObservationReferences(
            referencedObservations,
            payload: payload,
            observationsByHash: observationsByHash
        )
        try validateAssessmentReference(payload, assessmentsByHash: assessmentsByHash)
        try validateTopicReference(
            payload,
            observationsByHash: observationsByHash,
            eventsByHash: eventsByHash
        )
        try validateSupersessionReference(payload, eventsByHash: eventsByHash)
        try validateAttachmentReference(payload.attachment)
    }

    private func validateObservationReferences(
        _ referencedObservations: [String],
        payload: OpportunityEventPayload,
        observationsByHash: [String: OpportunityStoredObservation]
    ) throws {
        guard referencedObservations.allSatisfy({ observationsByHash[$0] != nil }) else {
            throw OpportunityDocumentError.artifactMismatch("event references an absent observation")
        }
        guard [.observationRecorded, .evidenceAttached, .implementationMarkedExemplary]
            .contains(payload.kind) else { return }
        guard referencedObservations.allSatisfy({
            observationsByHash[$0]?.value.topic == payload.topic
        }) else {
            throw OpportunityDocumentError.artifactMismatch(
                "event observation belongs to a different topic"
            )
        }
    }

    private func validateAssessmentReference(
        _ payload: OpportunityEventPayload,
        assessmentsByHash: [String: OpportunityStoredAssessment]
    ) throws {
        if let assessment = payload.assessmentSHA256 {
            guard let stored = assessmentsByHash[assessment] else {
                throw OpportunityDocumentError.artifactMismatch("event references an absent assessment")
            }
            guard stored.value.topic == payload.topic else {
                throw OpportunityDocumentError.artifactMismatch(
                    "event assessment belongs to a different topic"
                )
            }
        }
    }

    private func validateTopicReference(
        _ payload: OpportunityEventPayload,
        observationsByHash: [String: OpportunityStoredObservation],
        eventsByHash: [String: OpportunityStoredEvent]
    ) throws {
        let knownTopics = Set(observationsByHash.values.map { $0.value.topic })
            .union(eventsByHash.values.compactMap { $0.value.payload.targetTopic })
            .union(eventsByHash.values.flatMap { $0.value.payload.assignments.map(\.topic) })
        switch payload.kind {
        case .opportunitiesMerged:
            guard payload.topic == payload.targetTopic,
                  payload.sourceTopics.allSatisfy(knownTopics.contains) else {
                throw OpportunityDocumentError.artifactMismatch(
                    "merge source or target topic is inconsistent"
                )
            }
        case .opportunitySplit:
            guard knownTopics.contains(payload.topic) else {
                throw OpportunityDocumentError.artifactMismatch("split source topic is absent")
            }
        default:
            guard knownTopics.contains(payload.topic) else {
                throw OpportunityDocumentError.artifactMismatch("event topic is absent")
            }
        }
    }

    private func validateSupersessionReference(
        _ payload: OpportunityEventPayload,
        eventsByHash: [String: OpportunityStoredEvent]
    ) throws {
        if let superseded = payload.supersedesEventSHA256 {
            guard let prior = eventsByHash[superseded] else {
                throw OpportunityDocumentError.artifactMismatch("event supersedes an absent event")
            }
            guard prior.value.payload.occurredAt <= payload.occurredAt,
                  prior.value.payload.role != .maintainer else {
                throw OpportunityDocumentError.artifactMismatch(
                    "reviewer supersession cannot target a later or maintainer decision"
                )
            }
        }
    }

    private func validateAttachmentReference(
        _ attachment: OpportunityArtifactReference?
    ) throws {
        guard let attachment, let path = attachment.repositoryRelativePath else { return }
        try TransformationPathValidator.validate(path)
        let url = projectRoot.appendingPathComponent(path).standardizedFileURL
        try OpportunityPathSecurity.requireConfinement(of: url, projectRoot: projectRoot)
        if FileManager.default.fileExists(atPath: url.path) {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  SHA256Digest.hexDigest(try Data(contentsOf: url)) == attachment.contentSHA256 else {
                throw OpportunityDocumentError.artifactMismatch("attached evidence bytes changed")
            }
        }
    }

    private func validateObservations(
        _ loaded: [LoadedDocument<RecipeOpportunityObservation>],
        failures: inout [OpportunityLedgerValidationFailure]
    ) -> [OpportunityStoredObservation] {
        var values = loaded.map {
            OpportunityStoredObservation(path: $0.path, sha256: $0.sha256, value: $0.value)
        }.filter { stored in
            let expected = ".swiftassist/opportunities/observations/\(stored.value.id).json"
            guard stored.path == expected else {
                failures.append(.init(
                    path: stored.path,
                    detail: "observation filename must be \(expected)"
                ))
                return false
            }
            return true
        }
        let duplicates = duplicateValues(values.map { $0.value.id })
        failures.append(contentsOf: duplicates.map {
            .init(
                path: ".swiftassist/opportunities/observations",
                detail: "observation ID '\($0)' appears more than once"
            )
        })
        values.removeAll { duplicates.contains($0.value.id) }
        values.removeAll { stored in
            do {
                try evidenceResolver.validateEvidenceBindings(
                    stored.value,
                    projectRoot: projectRoot
                )
                return false
            } catch {
                failures.append(.init(path: stored.path, detail: error.localizedDescription))
                return true
            }
        }
        while true {
            let hashes = Set(values.map(\.sha256))
            let invalid = values.filter { stored in
                stored.value.supersedesObservationSHA256.contains { !hashes.contains($0) }
            }
            guard !invalid.isEmpty else { return values }
            failures.append(contentsOf: invalid.map { stored in
                let missing = stored.value.supersedesObservationSHA256
                    .filter { !hashes.contains($0) }.sorted().joined(separator: ", ")
                return .init(
                    path: stored.path,
                    detail: "supersedes absent observation hash(es): \(missing)"
                )
            })
            let invalidHashes = Set(invalid.map(\.sha256))
            values.removeAll { invalidHashes.contains($0.sha256) }
        }
    }

    private func validateAssessments(
        _ loaded: [LoadedDocument<RecipeOpportunityAssessment>],
        observations: [OpportunityStoredObservation],
        failures: inout [OpportunityLedgerValidationFailure]
    ) -> [OpportunityStoredAssessment] {
        var values = loaded.map {
            OpportunityStoredAssessment(path: $0.path, sha256: $0.sha256, value: $0.value)
        }.filter { stored in
            let expected = ".swiftassist/opportunities/assessments/\(stored.value.id)-v\(stored.value.version).json"
            guard stored.path == expected else {
                failures.append(.init(
                    path: stored.path,
                    detail: "assessment filename must be \(expected)"
                ))
                return false
            }
            return true
        }
        let identities = values.map { "\($0.value.id)@\($0.value.version)" }
        let duplicates = duplicateValues(identities)
        failures.append(contentsOf: duplicates.map {
            .init(
                path: ".swiftassist/opportunities/assessments",
                detail: "assessment identity '\($0)' appears more than once"
            )
        })
        values.removeAll {
            duplicates.contains("\($0.value.id)@\($0.value.version)")
        }
        let observationsByHash = Dictionary(uniqueKeysWithValues: observations.map {
            ($0.sha256, $0)
        })
        while true {
            let hashes = Set(values.map(\.sha256))
            let invalid = values.filter {
                hasInvalidAssessmentReference(
                    $0,
                    observationsByHash: observationsByHash,
                    assessmentHashes: hashes
                )
            }
            guard !invalid.isEmpty else { return values }
            failures.append(contentsOf: invalid.map { stored in
                .init(
                    path: stored.path,
                    detail: invalidAssessmentDetail(
                        stored,
                        observationsByHash: observationsByHash,
                        assessmentHashes: hashes
                    ) ?? "invalid assessment reference"
                )
            })
            let invalidHashes = Set(invalid.map(\.sha256))
            values.removeAll { invalidHashes.contains($0.sha256) }
        }
    }

    private func hasInvalidAssessmentReference(
        _ stored: OpportunityStoredAssessment,
        observationsByHash: [String: OpportunityStoredObservation],
        assessmentHashes: Set<String>
    ) -> Bool {
        invalidAssessmentDetail(
            stored,
            observationsByHash: observationsByHash,
            assessmentHashes: assessmentHashes
        ) != nil
    }

    private func invalidAssessmentDetail(
        _ stored: OpportunityStoredAssessment,
        observationsByHash: [String: OpportunityStoredObservation],
        assessmentHashes: Set<String>
    ) -> String? {
        let invalidCoverage = stored.value.observationCoverage.contains { coverage in
            guard let observation = observationsByHash[coverage.observationSHA256] else {
                return true
            }
            return observation.value.topic != stored.value.topic
        }
        if invalidCoverage { return "references an absent observation or a different topic" }
        let invalidSupersession = stored.value.supersedesAssessmentSHA256.map {
            !assessmentHashes.contains($0)
        } ?? false
        return invalidSupersession ? "supersedes an absent assessment hash" : nil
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
        defer { try? fileManager.removeItem(at: staging) }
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

    private func duplicateValues(_ values: [String]) -> Set<String> {
        var seen: Set<String> = []
        var duplicates: Set<String> = []
        for value in values where !seen.insert(value).inserted {
            duplicates.insert(value)
        }
        return duplicates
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

    private struct LoadedDocument<T> {
        let path: String
        let sha256: String
        let value: T
    }

    private func loadDocuments<T: Encodable>(
        directory: URL,
        loader: (URL) throws -> T,
        hash: (T) throws -> String
    ) throws -> (values: [LoadedDocument<T>], failures: [OpportunityLedgerValidationFailure]) {
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return ([], [])
        }
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var values: [LoadedDocument<T>] = []
        var failures: [OpportunityLedgerValidationFailure] = []
        for url in urls {
            do {
                let resource = try url.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
                )
                guard resource.isRegularFile == true, resource.isSymbolicLink != true else {
                    throw OpportunityDocumentError.unsafePath(relative(url))
                }
                let value = try loader(url)
                values.append(
                    LoadedDocument(path: relative(url), sha256: try hash(value), value: value)
                )
            } catch {
                failures.append(
                    OpportunityLedgerValidationFailure(
                        path: relative(url),
                        detail: error.localizedDescription
                    )
                )
            }
        }
        return (values, failures)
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
