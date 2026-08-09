import Foundation

struct OpportunityLedgerSnapshotBuilder: Sendable {
    let projectRoot: URL
    let ledgerRoot: URL
    let evidenceResolver: OpportunityEvidenceResolver

    func build() throws -> OpportunityLedgerSnapshot {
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

    func validateNewEventReferences(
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
                  try SHA256Digest.hexDigest(contentsOf: url) == attachment.contentSHA256 else {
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
                invalidAssessmentDetail(
                    $0,
                    observationsByHash: observationsByHash,
                    assessmentHashes: hashes
                ) != nil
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

    private func duplicateValues(_ values: [String]) -> Set<String> {
        var seen: Set<String> = []
        var duplicates: Set<String> = []
        for value in values where !seen.insert(value).inserted {
            duplicates.insert(value)
        }
        return duplicates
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

    private func relative(_ url: URL) -> String {
        WorkspaceLoader.relativePath(url.standardizedFileURL, from: projectRoot)
    }
}
