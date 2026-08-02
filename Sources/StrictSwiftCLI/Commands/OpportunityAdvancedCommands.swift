import ArgumentParser
import Foundation
import SwiftAssistCore

struct OpportunitiesAttachEvidenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "attach-evidence",
        abstract: "Append an immutable observer evidence binding"
    )
    @Argument var observation: String
    @Option(name: .long) var artifact: String
    @Option(name: .long) var grade: String
    @Option(name: .long) var actor: String
    @Option(name: .long) var eventID: String
    @Option(name: .long) var rationale: String

    func run() throws {
        guard let evidenceGrade = OpportunityEvidenceGrade(rawValue: grade) else {
            throw ValidationError("--grade is not a supported evidence grade")
        }
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let stored = try ledger.observation(identifier: observation)
        let artifactURL = opportunityResolve(artifact, root: root).resolvingSymlinksInPath()
        let admittedRoot = root.resolvingSymlinksInPath()
        guard artifactURL.path.hasPrefix(admittedRoot.path + "/") else {
            throw OpportunityDocumentError.unsafePath(artifactURL.path)
        }
        let values = try artifactURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw OpportunityDocumentError.unsafePath(artifactURL.path)
        }
        let (policy, _, _) = try OpportunityAuthorityPolicy.discover(in: root)
        try policy.authorize(identity: actor, role: .observer, permission: .attachEvidence)
        let reference = OpportunityArtifactReference(
            repositoryRelativePath: WorkspaceLoader.relativePath(artifactURL, from: admittedRoot),
            contentSHA256: SHA256Digest.hexDigest(try Data(contentsOf: artifactURL))
        )
        let payload = OpportunityEventPayload(
            id: eventID,
            kind: .evidenceAttached,
            topic: stored.value.topic,
            actor: actor,
            role: .observer,
            occurredAt: Date(),
            opportunityPolicySHA256: policy.sha256,
            observationSHA256: [stored.sha256],
            evidenceGrade: evidenceGrade,
            attachment: reference,
            rationale: rationale
        )
        let event = try ledger.recordEvent(OpportunityLedgerEvent(payload: payload))
        print(try opportunityJSON(eventEnvelope(event)), terminator: "")
    }
}

struct OpportunitiesCommentCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "comment",
        abstract: "Append a bounded non-authoritative observer comment"
    )
    @Option(name: .long) var topic: String
    @Option(name: .long) var actor: String
    @Option(name: .long) var eventID: String
    @Option(name: .long) var message: String

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let snapshot = try ledger.snapshot()
        guard OpportunityIntelligence().state(topic: topic, snapshot: snapshot) != nil else {
            throw OpportunityDocumentError.invalidDocument("topic '\(topic)' does not exist")
        }
        let (policy, _, _) = try OpportunityAuthorityPolicy.discover(in: root)
        try policy.authorize(identity: actor, role: .observer, permission: .appendComment)
        let payload = OpportunityEventPayload(
            id: eventID,
            kind: .commentAppended,
            topic: topic,
            actor: actor,
            role: .observer,
            occurredAt: Date(),
            opportunityPolicySHA256: policy.sha256,
            rationale: message
        )
        let event = try ledger.recordEvent(OpportunityLedgerEvent(payload: payload))
        print(try opportunityJSON(eventEnvelope(event)), terminator: "")
    }
}

struct OpportunitiesMergeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "merge")
    @Option(name: .long, parsing: .unconditionalSingleValue) var source: [String] = []
    @Option(name: .long) var target: String
    @Option(name: .long) var eventID: String
    @Option(name: .long) var rationale: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []

    func run() throws {
        try recordSignedDecision(
            id: eventID, kind: .opportunitiesMerged, topic: target,
            sourceTopics: source, targetTopic: target, rationale: rationale, signerValues: signer
        )
    }
}

struct OpportunitiesSplitCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "split")
    @Option(name: .long) var topic: String
    @Option(name: .long, parsing: .unconditionalSingleValue, help: "OBSERVATION_ID_OR_SHA=TARGET_TOPIC; repeat for every assignment")
    var assignment: [String] = []
    @Option(name: .long) var eventID: String
    @Option(name: .long) var rationale: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let snapshot = try ledger.snapshot()
        let currentHashes = Set(
            OpportunityIntelligence().state(topic: topic, snapshot: snapshot)?.observationSHA256 ?? []
        )
        let values = try assignment.map { value -> OpportunityObservationAssignment in
            let pair = try splitPair(value, option: "--assignment")
            let observation = try ledger.observation(identifier: pair.value)
            guard currentHashes.contains(observation.sha256) else {
                throw OpportunityDocumentError.invalidDocument("split observation is not in topic '\(topic)'")
            }
            return OpportunityObservationAssignment(observationSHA256: observation.sha256, topic: pair.path)
        }
        try recordSignedDecision(
            id: eventID, kind: .opportunitySplit, topic: topic,
            assignments: values, rationale: rationale, signerValues: signer
        )
    }
}

struct OpportunitiesClassifyCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "classify")
    @Option(name: .long) var topic: String
    @Option(name: .long) var destination: String
    @Option(name: .long) var eventID: String
    @Option(name: .long) var rationale: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []

    func run() throws {
        guard let disposition = OpportunityDisposition(rawValue: destination) else {
            throw ValidationError("--destination is not a supported institutional destination")
        }
        try recordSignedDecision(
            id: eventID, kind: .opportunityClassified, topic: topic,
            classification: disposition, rationale: rationale, signerValues: signer
        )
    }
}

struct OpportunitiesMarkExemplarCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "mark-exemplar")
    @Argument var observation: String
    @Option(name: .long) var eventID: String
    @Option(name: .long) var rationale: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []

    func run() throws {
        let root = opportunityCurrentRoot()
        let stored = try opportunityLedger(root).observation(identifier: observation)
        try recordSignedDecision(
            id: eventID, kind: .implementationMarkedExemplary, topic: stored.value.topic,
            observationSHA256: [stored.sha256], evidenceGrade: .exemplary,
            rationale: rationale, signerValues: signer
        )
    }
}

struct OpportunitiesRejectCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "reject")
    @Option(name: .long) var topic: String
    @Option(name: .long) var eventID: String
    @Option(name: .long) var rationale: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []

    func run() throws {
        try recordSignedDecision(
            id: eventID, kind: .opportunityRejected, topic: topic,
            rationale: rationale, signerValues: signer
        )
    }
}

struct OpportunitiesClusterCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cluster",
        abstract: "Suggest deterministic, non-mutating topic clusters"
    )
    @Option(name: .long) var format = "json"
    @Option(name: .long) var budgetBytes = 12_000

    func run() throws {
        let root = opportunityCurrentRoot()
        let value = OpportunityIntelligence().cluster(snapshot: try opportunityLedger(root).snapshot())
        try emitAdvanced(value, format: format, budgetBytes: budgetBytes, root: root)
    }
}

struct OpportunitiesCompareCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "compare")
    @Option(name: .long, parsing: .unconditionalSingleValue) var topic: [String] = []
    @Option(name: .long, parsing: .unconditionalSingleValue, help: "Additional repository root; repeat for cross-repository comparison")
    var repository: [String] = []
    @Option(name: .long) var format = "json"
    @Option(name: .long) var budgetBytes = 12_000

    func run() throws {
        let root = opportunityCurrentRoot()
        let roots = [root] + repository.map { opportunityResolve($0, root: root) }
        let snapshots = try roots.map { candidate in
            (
                repository: candidate.path,
                snapshot: try OpportunityLedger(projectRoot: candidate).snapshot()
            )
        }
        let value = OpportunityIntelligence().compare(snapshots: snapshots, topics: topic)
        try emitAdvanced(value, format: format, budgetBytes: budgetBytes, root: root)
    }
}

struct OpportunitiesGapsCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "gaps")
    @Option(name: .long) var format = "json"
    @Option(name: .long) var budgetBytes = 12_000
    func run() throws {
        let root = opportunityCurrentRoot()
        try emitAdvanced(
            OpportunityIntelligence().gaps(snapshot: try opportunityLedger(root).snapshot()),
            format: format, budgetBytes: budgetBytes, root: root
        )
    }
}

struct OpportunitiesValueCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "value")
    @Option(name: .long) var format = "json"
    @Option(name: .long) var budgetBytes = 12_000
    func run() throws {
        let root = opportunityCurrentRoot()
        try emitAdvanced(
            OpportunityIntelligence().value(snapshot: try opportunityLedger(root).snapshot()),
            format: format, budgetBytes: budgetBytes, root: root
        )
    }
}

struct OpportunitiesUnresolvedCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "unresolved")
    @Option(name: .long) var format = "json"
    @Option(name: .long) var budgetBytes = 12_000
    func run() throws {
        let root = opportunityCurrentRoot()
        try emitAdvanced(
            OpportunityIntelligence().unresolved(snapshot: try opportunityLedger(root).snapshot()),
            format: format, budgetBytes: budgetBytes, root: root
        )
    }
}

struct OpportunitiesStateCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "state")
    @Option(name: .long) var topic: String?
    @Option(name: .long) var format = "json"
    @Option(name: .long) var budgetBytes = 12_000
    func run() throws {
        let root = opportunityCurrentRoot()
        let snapshot = try opportunityLedger(root).snapshot()
        let intelligence = OpportunityIntelligence()
        let states = intelligence.states(snapshot: snapshot).filter { topic == nil || $0.topic == topic }
        try emitAdvanced(states, format: format, budgetBytes: budgetBytes, root: root)
    }
}

struct OpportunitiesPolicyTemplateCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "policy-template",
        abstract: "Render a strict local-first opportunity authority policy template"
    )
    @Option(name: .long, parsing: .unconditionalSingleValue) var observer: [String] = []
    @Option(name: .long, parsing: .unconditionalSingleValue) var reviewer: [String] = []
    @Option(name: .long, parsing: .unconditionalSingleValue) var maintainer: [String] = []
    @Option(name: .long) var output: String?

    func validate() throws {
        guard !reviewer.isEmpty, !maintainer.isEmpty else {
            throw ValidationError("at least one --reviewer and --maintainer are required")
        }
        guard (observer + reviewer + maintainer).allSatisfy({ !$0.contains("\n") && !$0.contains("\r") }) else {
            throw ValidationError("policy identities must be single-line values")
        }
    }

    func run() throws {
        let text = policyYAML(observer: observer, reviewer: reviewer, maintainer: maintainer)
        guard let output else { print(text, terminator: ""); return }
        let root = opportunityCurrentRoot()
        let url = opportunityResolve(output, root: root)
        let expected = root.appendingPathComponent(".swiftassist/opportunity-policy.yml")
        guard url == expected, !FileManager.default.fileExists(atPath: url.path) else {
            throw OpportunityDocumentError.ledgerConflict(
                "policy output must be a new .swiftassist/opportunity-policy.yml"
            )
        }
        try opportunityWriteImmutableData(Data(text.utf8), to: url, projectRoot: root)
        print("Wrote \(url.path)")
    }
}

struct OpportunitiesTransitionCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "transition",
        abstract: "Append a signed lifecycle or supersession event"
    )
    @Option(name: .long) var kind: String
    @Option(name: .long) var topic: String
    @Option(name: .long) var assessment: String?
    @Option(name: .long) var supersedesEvent: String?
    @Option(name: .long) var eventID: String
    @Option(name: .long) var rationale: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var signer: [String] = []

    func run() throws {
        guard let eventKind = OpportunityEventKind(rawValue: kind), [
            .candidateDesignApproved, .recipeScaffolded, .recipeImplementationReviewed,
            .recipeAdmitted, .recipeDeprecated, .recipeRevoked, .decisionSuperseded,
        ].contains(eventKind) else {
            throw ValidationError("--kind is not a supported explicit lifecycle transition")
        }
        let ledger = try opportunityLedger(opportunityCurrentRoot())
        let assessmentHash = try assessment.map { try ledger.assessment(identifier: $0).sha256 }
        let eventHash = try supersedesEvent.map { identifier -> String in
            let matches = try ledger.snapshot().events.filter {
                $0.value.payload.id == identifier || $0.sha256 == identifier
            }
            guard matches.count == 1, let value = matches.first else {
                throw OpportunityDocumentError.invalidDocument("superseded event is absent or ambiguous")
            }
            return value.sha256
        }
        try recordSignedDecision(
            id: eventID, kind: eventKind, topic: topic,
            assessmentSHA256: assessmentHash, rationale: rationale,
            supersedesEventSHA256: eventHash, signerValues: signer
        )
    }
}

private struct OpportunityEventEnvelope: Codable {
    let schema: Int
    let format: String
    let canonicalSHA256: String
    let path: String
    let event: OpportunityLedgerEvent
}

private func eventEnvelope(_ event: OpportunityStoredEvent) -> OpportunityEventEnvelope {
    OpportunityEventEnvelope(
        schema: 1, format: "swiftassist-opportunity-event-envelope",
        canonicalSHA256: event.sha256, path: event.path, event: event.value
    )
}

func recordSignedDecision(
    id: String,
    kind: OpportunityEventKind,
    topic: String,
    observationSHA256: [String] = [],
    assessmentSHA256: String? = nil,
    sourceTopics: [String] = [],
    targetTopic: String? = nil,
    assignments: [OpportunityObservationAssignment] = [],
    classification: OpportunityDisposition? = nil,
    evidenceGrade: OpportunityEvidenceGrade? = nil,
    rationale: String,
    supersedesEventSHA256: String? = nil,
    signerValues: [String]
) throws {
    let root = opportunityCurrentRoot()
    let ledger = try opportunityLedger(root)
    let snapshot = try ledger.snapshot()
    let intelligence = OpportunityIntelligence()
    guard intelligence.state(topic: topic, snapshot: snapshot) != nil || kind == .opportunitiesMerged else {
        throw OpportunityDocumentError.invalidDocument("topic '\(topic)' does not exist")
    }
    for source in sourceTopics where intelligence.state(topic: source, snapshot: snapshot) == nil {
        throw OpportunityDocumentError.invalidDocument("source topic '\(source)' does not exist")
    }
    let (opportunityPolicy, _, _) = try OpportunityAuthorityPolicy.discover(in: root)
    let (recipePolicy, _, _) = try RecipeTrustPolicy.discover(in: root)
    try recipePolicy.validateGitTrust(in: root)
    let parsed = try signerValues.map { try splitPair($0, option: "--signer") }
    guard let actor = parsed.first?.value else {
        throw ValidationError("at least one --signer identity=SSH_PRIVATE_KEY_PATH is required")
    }
    let role: OpportunityAuthorityRole = [.recipeAdmitted, .recipeDeprecated, .recipeRevoked,
                                           .recipeScaffolded].contains(kind) ? .maintainer : .reviewer
    let permission = OpportunityEventDocument.permission(for: kind)
    for signer in parsed {
        try opportunityPolicy.authorize(identity: signer.value, role: role, permission: permission)
    }
    let now = Date()
    let payload = OpportunityEventPayload(
        id: id,
        kind: kind,
        topic: topic,
        actor: actor,
        role: role,
        occurredAt: now,
        validUntil: now.addingTimeInterval(
            Double(opportunityPolicy.requirements.maximumDecisionLifetimeSeconds)
        ),
        opportunityPolicySHA256: opportunityPolicy.sha256,
        recipeTrustPolicySHA256: recipePolicy.sha256,
        observationSHA256: observationSHA256,
        assessmentSHA256: assessmentSHA256,
        sourceTopics: sourceTopics,
        targetTopic: targetTopic,
        assignments: assignments,
        classification: classification,
        evidenceGrade: evidenceGrade,
        rationale: rationale,
        supersedesEventSHA256: supersedesEventSHA256
    )
    let signatures = try parsed.map {
        try RecipeTrustSigner.sign(
            payload,
            namespace: "swiftassist-opportunity-decision",
            identity: $0.value,
            keyURL: opportunityResolve($0.path, root: root)
        )
    }
    let stored = try ledger.recordEvent(
        OpportunityLedgerEvent(payload: payload, signatures: signatures), now: now
    )
    print(try opportunityJSON(eventEnvelope(stored)), terminator: "")
}

func splitPair(_ value: String, option: String) throws -> (value: String, path: String) {
    guard let separator = value.firstIndex(of: "="),
          separator != value.startIndex,
          separator != value.index(before: value.endIndex) else {
        throw ValidationError("\(option) must be VALUE=PATH")
    }
    return (
        String(value[..<separator]),
        String(value[value.index(after: separator)...])
    )
}

private func emitAdvanced<T: Encodable>(
    _ value: T,
    format: String,
    budgetBytes: Int,
    root: URL
) throws {
    guard budgetBytes >= 256 else { throw ValidationError("--budget-bytes must be at least 256") }
    switch format.lowercased() {
    case "json": print(try opportunityJSON(value), terminator: "")
    case "agent":
        print(
            try BoundedReportWriter().render(
                value, budgetBytes: budgetBytes, projectRoot: root
            ),
            terminator: ""
        )
    default: throw ValidationError("--format must be json or agent")
    }
}

private func policyYAML(observer: [String], reviewer: [String], maintainer: [String]) -> String {
    func values(_ values: [String]) -> String {
        values.sorted().map { "      - '\($0.replacingOccurrences(of: "'", with: "''"))'" }
            .joined(separator: "\n")
    }
    return """
    schema: 1
    format: swiftassist-opportunity-policy
    roles:
      observer:
        identities:
    \(values(observer))
        permissions:
          - record-observation
          - attach-evidence
          - suggest-intent
          - append-comment
      reviewer:
        identities:
    \(values(reviewer))
        permissions:
          - merge-opportunities
          - split-opportunity
          - reject-opportunity
          - classify-opportunity
          - mark-exemplar
          - approve-for-design
          - approve-candidate-design
      maintainer:
        identities:
    \(values(maintainer))
        permissions:
          - scaffold-trusted-recipe
          - admit-recipe
          - deprecate-recipe
          - publish-registry
    requirements:
      approveCandidateDesignReviewerSignatures: 1
      privilegedDecisionReviewerSignatures: 1
      privilegedDecisionMaintainerSignatures: 1
      maximumDecisionLifetimeSeconds: 2592000
    """ + "\n"
}
