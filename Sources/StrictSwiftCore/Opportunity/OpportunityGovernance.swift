import Foundation

public enum OpportunityStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case observed
    case accumulating
    case candidate
    case approvedForDesign = "approved-for-design"
    case scaffolded
    case implementing
    case admitted
    case rejected
    case remainSemantic = "remain-semantic"
    case superseded
    case deprecated
}

public enum OpportunityEvidenceGrade: String, Codable, CaseIterable, Hashable, Sendable {
    case raw
    case buildVerified = "build-verified"
    case testVerified = "test-verified"
    case analysisVerified = "analysis-verified"
    case reviewed
    case exemplary
    case rejected
    case superseded
}

public enum OpportunityAuthorityRole: String, Codable, CaseIterable, Hashable, Sendable {
    case observer
    case reviewer
    case maintainer
}

public enum OpportunityPermission: String, Codable, CaseIterable, Hashable, Sendable {
    case recordObservation = "record-observation"
    case attachEvidence = "attach-evidence"
    case suggestIntent = "suggest-intent"
    case appendComment = "append-comment"
    case mergeOpportunities = "merge-opportunities"
    case splitOpportunity = "split-opportunity"
    case rejectOpportunity = "reject-opportunity"
    case classifyOpportunity = "classify-opportunity"
    case markExemplar = "mark-exemplar"
    case approveForDesign = "approve-for-design"
    case approveCandidateDesign = "approve-candidate-design"
    case scaffoldTrustedRecipe = "scaffold-trusted-recipe"
    case admitRecipe = "admit-recipe"
    case deprecateRecipe = "deprecate-recipe"
    case publishRegistry = "publish-registry"
}

public struct OpportunityRolePolicy: Codable, Hashable, Sendable {
    public let identities: [String]
    public let permissions: [OpportunityPermission]

    public init(identities: [String], permissions: [OpportunityPermission]) {
        self.identities = Array(Set(identities)).sorted()
        self.permissions = Array(Set(permissions)).sorted { $0.rawValue < $1.rawValue }
    }
}

public struct OpportunityPolicyRequirements: Codable, Hashable, Sendable {
    public let approveCandidateDesignReviewerSignatures: Int
    public let privilegedDecisionReviewerSignatures: Int
    public let privilegedDecisionMaintainerSignatures: Int
    public let maximumDecisionLifetimeSeconds: Int

    public init(
        approveCandidateDesignReviewerSignatures: Int = 1,
        privilegedDecisionReviewerSignatures: Int = 1,
        privilegedDecisionMaintainerSignatures: Int = 1,
        maximumDecisionLifetimeSeconds: Int = 2_592_000
    ) {
        self.approveCandidateDesignReviewerSignatures = approveCandidateDesignReviewerSignatures
        self.privilegedDecisionReviewerSignatures = privilegedDecisionReviewerSignatures
        self.privilegedDecisionMaintainerSignatures = privilegedDecisionMaintainerSignatures
        self.maximumDecisionLifetimeSeconds = maximumDecisionLifetimeSeconds
    }
}

/// Repository policy for opportunity-ledger actions. It grants no source-writing
/// authority; cryptographic identities remain declared by RecipeTrustPolicy.
public struct OpportunityAuthorityPolicy: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-opportunity-policy"

    public let schema: Int
    public let format: String
    public let observer: OpportunityRolePolicy
    public let reviewer: OpportunityRolePolicy
    public let maintainer: OpportunityRolePolicy
    public let requirements: OpportunityPolicyRequirements

    public init(
        observer: OpportunityRolePolicy,
        reviewer: OpportunityRolePolicy,
        maintainer: OpportunityRolePolicy,
        requirements: OpportunityPolicyRequirements = OpportunityPolicyRequirements()
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.observer = observer
        self.reviewer = reviewer
        self.maintainer = maintainer
        self.requirements = requirements
    }

    public static func discover(in projectRoot: URL) throws -> (Self, Data, URL) {
        let candidates = [
            projectRoot.appendingPathComponent(".swiftassist/opportunity-policy.yml"),
            projectRoot.appendingPathComponent(".swiftassist/opportunity-policy.yaml"),
            projectRoot.appendingPathComponent(".swiftassist/opportunity-policy.json"),
        ]
        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let url = existing.first else {
            throw OpportunityDocumentError.artifactUnavailable(".swiftassist/opportunity-policy.yml")
        }
        guard existing.count == 1 else {
            throw OpportunityDocumentError.invalidDocument(
                "multiple opportunity policy files are present; retain exactly one of .yml, .yaml, or .json"
            )
        }
        try OpportunityPathSecurity.requireRegularNonSymlink(url)
        let raw = try OpportunityDocumentCodec.loadInputMapping(from: url)
        try OpportunityDocumentCodec.rejectUnknown(
            raw,
            allowed: ["schema", "format", "roles", "requirements"],
            context: "opportunity policy"
        )
        try OpportunityDocumentCodec.requireIdentity(
            raw,
            schema: currentSchema,
            format: formatIdentifier
        )
        guard let roles = raw["roles"]?.object else {
            throw OpportunityDocumentError.invalidDocument("opportunity policy requires roles")
        }
        try OpportunityDocumentCodec.rejectUnknown(
            roles,
            allowed: Set(OpportunityAuthorityRole.allCases.map(\.rawValue)),
            context: "opportunity policy roles"
        )
        let requirementsObject = raw["requirements"]?.object ?? [:]
        try OpportunityDocumentCodec.rejectUnknown(
            requirementsObject,
            allowed: [
                "approveCandidateDesignReviewerSignatures",
                "privilegedDecisionReviewerSignatures",
                "privilegedDecisionMaintainerSignatures",
                "maximumDecisionLifetimeSeconds",
            ],
            context: "opportunity policy requirements"
        )
        let policy = Self(
            observer: try role(.observer, from: roles),
            reviewer: try role(.reviewer, from: roles),
            maintainer: try role(.maintainer, from: roles),
            requirements: OpportunityPolicyRequirements(
                approveCandidateDesignReviewerSignatures: try integer(
                    requirementsObject["approveCandidateDesignReviewerSignatures"], default: 1
                ),
                privilegedDecisionReviewerSignatures: try integer(
                    requirementsObject["privilegedDecisionReviewerSignatures"], default: 1
                ),
                privilegedDecisionMaintainerSignatures: try integer(
                    requirementsObject["privilegedDecisionMaintainerSignatures"], default: 1
                ),
                maximumDecisionLifetimeSeconds: try integer(
                    requirementsObject["maximumDecisionLifetimeSeconds"], default: 2_592_000
                )
            )
        )
        try policy.validate()
        let recipePolicyURL = projectRoot.appendingPathComponent(
            ".swiftassist/recipe-trust-policy.json"
        )
        if FileManager.default.fileExists(atPath: recipePolicyURL.path) {
            let recipePolicy = try RecipeTrustPolicy.discover(in: projectRoot).0
            guard policy.requirements.approveCandidateDesignReviewerSignatures ==
                    recipePolicy.requirements.candidateReviewerSignatures else {
                throw OpportunityDocumentError.invalidDocument(
                    "candidate approval thresholds must match between opportunity and recipe trust policies"
                )
            }
        }
        return (policy, try Data(contentsOf: url), url)
    }

    public func validate() throws {
        guard schema == Self.currentSchema, format == Self.formatIdentifier else {
            throw OpportunityDocumentError.unsupportedSchema("invalid opportunity policy identity")
        }
        let all = [observer, reviewer, maintainer]
        guard all.allSatisfy({ Set($0.identities).count == $0.identities.count }) else {
            throw OpportunityDocumentError.invalidDocument("policy identities must be unique within each role")
        }
        guard requirements.approveCandidateDesignReviewerSignatures > 0,
              requirements.privilegedDecisionReviewerSignatures > 0,
              requirements.privilegedDecisionMaintainerSignatures > 0,
              (60...31_536_000).contains(requirements.maximumDecisionLifetimeSeconds) else {
            throw OpportunityDocumentError.invalidDocument("opportunity policy requirements are invalid")
        }
        guard reviewer.identities.count >= requirements.privilegedDecisionReviewerSignatures,
              reviewer.identities.count >= requirements.approveCandidateDesignReviewerSignatures,
              maintainer.identities.count >= requirements.privilegedDecisionMaintainerSignatures else {
            throw OpportunityDocumentError.invalidDocument("an opportunity signature threshold exceeds role membership")
        }
        for (role, policy) in [
            (OpportunityAuthorityRole.observer, observer),
            (.reviewer, reviewer),
            (.maintainer, maintainer),
        ] {
            guard policy.identities.allSatisfy(OpportunityGovernanceValidation.portableIdentifier) else {
                throw OpportunityDocumentError.invalidDocument("invalid \(role.rawValue) identity")
            }
            guard policy.permissions.allSatisfy(Self.allowedPermissions(for: role).contains) else {
                throw OpportunityDocumentError.invalidDocument(
                    "the \(role.rawValue) role contains a permission reserved for another authority level"
                )
            }
        }
    }

    public func rolePolicy(_ role: OpportunityAuthorityRole) -> OpportunityRolePolicy {
        switch role {
        case .observer: observer
        case .reviewer: reviewer
        case .maintainer: maintainer
        }
    }

    public func authorize(
        identity: String,
        role: OpportunityAuthorityRole,
        permission: OpportunityPermission
    ) throws {
        let policy = rolePolicy(role)
        guard policy.identities.contains(identity), policy.permissions.contains(permission) else {
            throw OpportunityDocumentError.invalidDocument(
                "identity '\(identity)' lacks \(permission.rawValue) as \(role.rawValue)"
            )
        }
    }

    public var sha256: String { (try? OpportunityDocumentLoader.canonicalSHA256(self)) ?? "" }

    private static func role(
        _ role: OpportunityAuthorityRole,
        from roles: [String: IntentValue]
    ) throws -> OpportunityRolePolicy {
        guard let object = roles[role.rawValue]?.object else {
            throw OpportunityDocumentError.invalidDocument("policy requires role '\(role.rawValue)'")
        }
        try OpportunityDocumentCodec.rejectUnknown(
            object,
            allowed: ["identities", "permissions"],
            context: "\(role.rawValue) role"
        )
        let identities = try OpportunityDocumentCodec.strings(
            object["identities"], path: "roles.\(role.rawValue).identities"
        )
        let permissionValues = try OpportunityDocumentCodec.strings(
            object["permissions"], path: "roles.\(role.rawValue).permissions"
        )
        guard Set(identities).count == identities.count,
              Set(permissionValues).count == permissionValues.count else {
            throw OpportunityDocumentError.invalidDocument(
                "the \(role.rawValue) role contains duplicate identities or permissions"
            )
        }
        let permissions = try permissionValues.map { value -> OpportunityPermission in
            guard let permission = OpportunityPermission(rawValue: value) else {
                throw OpportunityDocumentError.invalidDocument("unknown opportunity permission '\(value)'")
            }
            return permission
        }
        return OpportunityRolePolicy(identities: identities, permissions: permissions)
    }

    private static func allowedPermissions(
        for role: OpportunityAuthorityRole
    ) -> Set<OpportunityPermission> {
        switch role {
        case .observer:
            [.recordObservation, .attachEvidence, .suggestIntent, .appendComment]
        case .reviewer:
            [
                .mergeOpportunities, .splitOpportunity, .rejectOpportunity,
                .classifyOpportunity, .markExemplar, .approveForDesign,
                .approveCandidateDesign,
            ]
        case .maintainer:
            [.scaffoldTrustedRecipe, .admitRecipe, .deprecateRecipe, .publishRegistry]
        }
    }

    private static func integer(_ value: IntentValue?, default fallback: Int) throws -> Int {
        guard let value else { return fallback }
        guard case .integer(let result) = value else {
            throw OpportunityDocumentError.invalidDocument("opportunity policy requirement must be an integer")
        }
        return result
    }
}

public enum OpportunityEventKind: String, Codable, CaseIterable, Hashable, Sendable {
    case observationRecorded = "observation-recorded"
    case evidenceAttached = "evidence-attached"
    case candidateProposed = "candidate-proposed"
    case commentAppended = "comment-appended"
    case opportunitiesMerged = "opportunities-merged"
    case opportunitySplit = "opportunity-split"
    case implementationMarkedExemplary = "implementation-marked-exemplary"
    case candidateDesignApproved = "candidate-design-approved"
    case recipeScaffolded = "recipe-scaffolded"
    case recipeImplementationReviewed = "recipe-implementation-reviewed"
    case recipeAdmitted = "recipe-admitted"
    case recipeDeprecated = "recipe-deprecated"
    case recipeRevoked = "recipe-revoked"
    case opportunityRejected = "opportunity-rejected"
    case opportunityClassified = "opportunity-classified"
    case decisionSuperseded = "decision-superseded"
}

public struct OpportunityObservationAssignment: Codable, Hashable, Sendable {
    public let observationSHA256: String
    public let topic: String

    public init(observationSHA256: String, topic: String) {
        self.observationSHA256 = observationSHA256
        self.topic = topic
    }
}

public struct OpportunityEventPayload: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-opportunity-event-payload"

    public let schema: Int
    public let format: String
    public let id: String
    public let kind: OpportunityEventKind
    public let topic: String
    public let actor: String
    public let role: OpportunityAuthorityRole
    public let occurredAt: Date
    public let validUntil: Date?
    public let opportunityPolicySHA256: String?
    public let recipeTrustPolicySHA256: String?
    public let observationSHA256: [String]
    public let assessmentSHA256: String?
    public let sourceTopics: [String]
    public let targetTopic: String?
    public let assignments: [OpportunityObservationAssignment]
    public let classification: OpportunityDisposition?
    public let evidenceGrade: OpportunityEvidenceGrade?
    public let attachment: OpportunityArtifactReference?
    public let rationale: String
    public let supersedesEventSHA256: String?

    public init(
        id: String,
        kind: OpportunityEventKind,
        topic: String,
        actor: String,
        role: OpportunityAuthorityRole,
        occurredAt: Date,
        validUntil: Date? = nil,
        opportunityPolicySHA256: String? = nil,
        recipeTrustPolicySHA256: String? = nil,
        observationSHA256: [String] = [],
        assessmentSHA256: String? = nil,
        sourceTopics: [String] = [],
        targetTopic: String? = nil,
        assignments: [OpportunityObservationAssignment] = [],
        classification: OpportunityDisposition? = nil,
        evidenceGrade: OpportunityEvidenceGrade? = nil,
        attachment: OpportunityArtifactReference? = nil,
        rationale: String,
        supersedesEventSHA256: String? = nil
    ) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.id = id
        self.kind = kind
        self.topic = topic
        self.actor = actor
        self.role = role
        self.occurredAt = Date(timeIntervalSince1970: floor(occurredAt.timeIntervalSince1970))
        self.validUntil = validUntil.map { Date(timeIntervalSince1970: floor($0.timeIntervalSince1970)) }
        self.opportunityPolicySHA256 = opportunityPolicySHA256
        self.recipeTrustPolicySHA256 = recipeTrustPolicySHA256
        self.observationSHA256 = Array(Set(observationSHA256)).sorted()
        self.assessmentSHA256 = assessmentSHA256
        self.sourceTopics = Array(Set(sourceTopics)).sorted()
        self.targetTopic = targetTopic
        self.assignments = assignments.sorted {
            ($0.observationSHA256, $0.topic) < ($1.observationSHA256, $1.topic)
        }
        self.classification = classification
        self.evidenceGrade = evidenceGrade
        self.attachment = attachment
        self.rationale = rationale
        self.supersedesEventSHA256 = supersedesEventSHA256
    }
}

public struct OpportunityLedgerEvent: Codable, Hashable, Sendable {
    public static let currentSchema = 1
    public static let formatIdentifier = "swiftassist-opportunity-event"

    public let schema: Int
    public let format: String
    public let payload: OpportunityEventPayload
    public let signatures: [RecipeTrustSignature]

    public init(payload: OpportunityEventPayload, signatures: [RecipeTrustSignature] = []) {
        self.schema = Self.currentSchema
        self.format = Self.formatIdentifier
        self.payload = payload
        self.signatures = signatures.sorted { $0.signer < $1.signer }
    }
}

public struct OpportunityStoredEvent: Sendable {
    public let path: String
    public let sha256: String
    public let value: OpportunityLedgerEvent
}

public struct OpportunityEventSummary: Codable, Hashable, Sendable {
    public let id: String
    public let sha256: String
    public let kind: OpportunityEventKind
    public let topic: String
    public let actor: String
    public let role: OpportunityAuthorityRole
    public let occurredAt: Date
    public let validUntil: Date?
}

extension OpportunityEventSummary {
    init(_ stored: OpportunityStoredEvent) {
        self.init(
            id: stored.value.payload.id,
            sha256: stored.sha256,
            kind: stored.value.payload.kind,
            topic: stored.value.payload.topic,
            actor: stored.value.payload.actor,
            role: stored.value.payload.role,
            occurredAt: stored.value.payload.occurredAt,
            validUntil: stored.value.payload.validUntil
        )
    }
}

public struct RecipeOpportunityState: Codable, Hashable, Sendable {
    public let schema: Int
    public let format: String
    public let topic: String
    public let title: String
    public let status: OpportunityStatus
    public let classification: OpportunityDisposition?
    public let observationSHA256: [String]
    public let assessmentSHA256: [String]
    public let eventSHA256: [String]
    public let evidenceGrades: [String: Int]
    public let createdAt: Date
    public let updatedAt: Date
}

public enum OpportunityEventDocument {
    public static func load(from url: URL) throws -> OpportunityLedgerEvent {
        let value: OpportunityLedgerEvent = try OpportunityDocumentCodec.strictJSONDecode(from: url)
        try validate(value)
        return value
    }

    public static func validate(_ event: OpportunityLedgerEvent) throws {
        guard event.schema == OpportunityLedgerEvent.currentSchema,
              event.format == OpportunityLedgerEvent.formatIdentifier,
              event.payload.schema == OpportunityEventPayload.currentSchema,
              event.payload.format == OpportunityEventPayload.formatIdentifier,
              OpportunityGovernanceValidation.portableIdentifier(event.payload.id),
              OpportunityGovernanceValidation.topic(event.payload.topic),
              OpportunityGovernanceValidation.portableIdentifier(event.payload.actor),
              OpportunityGovernanceValidation.boundedText(event.payload.rationale),
              event.payload.observationSHA256.count <= 512,
              event.payload.sourceTopics.count <= 64,
              event.payload.assignments.count <= 512,
              event.signatures.count <= 16 else {
            throw OpportunityDocumentError.invalidDocument("opportunity event fields are invalid or exceed bounds")
        }
        try validateHashes(event)
        try validateCanonicalCollections(event)
        guard event.payload.role == requiredRole(for: event.payload.kind) else {
            throw OpportunityDocumentError.invalidDocument(
                "\(event.payload.kind.rawValue) requires the \(requiredRole(for: event.payload.kind).rawValue) role"
            )
        }
        if let validUntil = event.payload.validUntil {
            guard validUntil > event.payload.occurredAt else {
                throw OpportunityDocumentError.invalidDocument("event validity must end after occurrence")
            }
        }
        try validateKindRequirements(event.payload)
        let privileged = event.payload.role != .observer
        guard privileged == !event.signatures.isEmpty else {
            throw OpportunityDocumentError.invalidDocument(
                privileged ? "privileged events require signatures" : "observer events must not carry authority signatures"
            )
        }
    }

    private static func validateKindRequirements(
        _ payload: OpportunityEventPayload
    ) throws {
        switch payload.kind {
        case .observationRecorded:
            try require(!payload.observationSHA256.isEmpty, "observation-recorded requires an observation")
        case .candidateProposed, .candidateDesignApproved, .recipeScaffolded,
             .recipeImplementationReviewed:
            try require(payload.assessmentSHA256 != nil, "event requires an assessment binding")
        case .evidenceAttached:
            try validateEvidenceAttachment(payload)
        case .commentAppended:
            break
        case .opportunitiesMerged:
            try require(!payload.sourceTopics.isEmpty && payload.targetTopic != nil,
                        "opportunities-merged requires source and target topics")
        case .opportunitySplit:
            try require(!payload.assignments.isEmpty,
                        "opportunity-split requires observation assignments")
        case .implementationMarkedExemplary:
            try require(!payload.observationSHA256.isEmpty && payload.evidenceGrade == .exemplary,
                        "mark-exemplar requires observations and the exemplary grade")
        case .opportunityClassified:
            try require(payload.classification != nil, "classification event requires a destination")
        case .decisionSuperseded:
            try require(payload.supersedesEventSHA256 != nil,
                        "decision-superseded requires an event hash")
        case .recipeAdmitted, .recipeDeprecated, .recipeRevoked:
            try require(payload.assessmentSHA256 != nil,
                        "recipe lifecycle events require an assessment binding")
        case .opportunityRejected:
            break
        }
    }

    private static func validateEvidenceAttachment(
        _ payload: OpportunityEventPayload
    ) throws {
        try require(payload.attachment != nil && payload.evidenceGrade != nil,
                    "evidence-attached requires an attachment and grade")
        let privilegedGrades: Set<OpportunityEvidenceGrade> = [.exemplary, .rejected, .superseded]
        try require(
            payload.evidenceGrade.map { !privilegedGrades.contains($0) } ?? false,
            "observer evidence attachments cannot establish exemplary, rejected, or superseded status"
        )
    }

    public static func permission(for kind: OpportunityEventKind) -> OpportunityPermission {
        switch kind {
        case .observationRecorded: .recordObservation
        case .evidenceAttached: .attachEvidence
        case .candidateProposed: .suggestIntent
        case .commentAppended: .appendComment
        case .opportunitiesMerged: .mergeOpportunities
        case .opportunitySplit: .splitOpportunity
        case .implementationMarkedExemplary: .markExemplar
        case .candidateDesignApproved: .approveCandidateDesign
        case .recipeScaffolded: .scaffoldTrustedRecipe
        case .recipeImplementationReviewed: .approveForDesign
        case .recipeAdmitted: .admitRecipe
        case .recipeDeprecated, .recipeRevoked: .deprecateRecipe
        case .opportunityRejected: .rejectOpportunity
        case .opportunityClassified: .classifyOpportunity
        case .decisionSuperseded: .approveForDesign
        }
    }

    public static func requiredRole(
        for kind: OpportunityEventKind
    ) -> OpportunityAuthorityRole {
        switch kind {
        case .observationRecorded, .evidenceAttached, .candidateProposed, .commentAppended:
            .observer
        case .opportunitiesMerged, .opportunitySplit, .implementationMarkedExemplary,
             .candidateDesignApproved, .recipeImplementationReviewed, .opportunityRejected,
             .opportunityClassified, .decisionSuperseded:
            .reviewer
        case .recipeScaffolded, .recipeAdmitted, .recipeDeprecated, .recipeRevoked:
            .maintainer
        }
    }

    public static func validateAuthority(
        _ event: OpportunityLedgerEvent,
        opportunityPolicy: OpportunityAuthorityPolicy,
        recipePolicy: RecipeTrustPolicy?,
        now: Date = Date()
    ) throws {
        try validate(event)
        let payload = event.payload
        try opportunityPolicy.authorize(
            identity: payload.actor,
            role: payload.role,
            permission: permission(for: payload.kind)
        )
        guard payload.opportunityPolicySHA256 == opportunityPolicy.sha256 else {
            throw OpportunityDocumentError.artifactMismatch("event opportunity policy binding is stale")
        }
        guard now >= payload.occurredAt else {
            throw OpportunityDocumentError.artifactMismatch("event occurrence time is in the future")
        }
        if let validUntil = payload.validUntil {
            guard now <= validUntil,
                  validUntil.timeIntervalSince(payload.occurredAt) <=
                    Double(opportunityPolicy.requirements.maximumDecisionLifetimeSeconds) else {
                throw OpportunityDocumentError.artifactMismatch("event approval is expired or exceeds policy lifetime")
            }
        } else if payload.role != .observer {
            throw OpportunityDocumentError.invalidDocument("privileged events require a signed expiry")
        }
        guard payload.role != .observer else { return }
        guard let recipePolicy else {
            throw RecipeTrustError.missingPolicy
        }
        guard payload.recipeTrustPolicySHA256 == recipePolicy.sha256 else {
            throw OpportunityDocumentError.artifactMismatch("event recipe trust policy binding is stale")
        }
        let role: RecipeTrustRole = payload.role == .maintainer ? .maintainer : .reviewer
        let threshold = payload.role == .maintainer
            ? opportunityPolicy.requirements.privilegedDecisionMaintainerSignatures
            : (payload.kind == .candidateDesignApproved
                ? opportunityPolicy.requirements.approveCandidateDesignReviewerSignatures
                : opportunityPolicy.requirements.privilegedDecisionReviewerSignatures)
        try RecipeTrustSigner.verify(
            event.signatures,
            payload: payload,
            namespace: "swiftassist-opportunity-decision",
            requiredRole: role,
            minimumSignatures: threshold,
            policy: recipePolicy,
            verificationDate: payload.occurredAt
        )
        guard event.signatures.contains(where: { $0.signer == payload.actor }) else {
            throw OpportunityDocumentError.invalidDocument("event actor must be one of its signers")
        }
    }

    private static func validateHashes(_ event: OpportunityLedgerEvent) throws {
        let hashes = event.payload.observationSHA256 + event.payload.assignments.map(\.observationSHA256) +
            [event.payload.assessmentSHA256, event.payload.supersedesEventSHA256,
             event.payload.attachment?.contentSHA256].compactMap { $0 }
        guard hashes.allSatisfy({ $0.count == 64 && $0.allSatisfy(\.isHexDigit) }) else {
            throw OpportunityDocumentError.invalidDocument("event contains an invalid SHA-256 binding")
        }
    }

    private static func validateCanonicalCollections(_ event: OpportunityLedgerEvent) throws {
        let payload = event.payload
        guard payload.observationSHA256 == Array(Set(payload.observationSHA256)).sorted(),
              payload.sourceTopics == Array(Set(payload.sourceTopics)).sorted(),
              payload.assignments == payload.assignments.sorted(by: {
                  ($0.observationSHA256, $0.topic) < ($1.observationSHA256, $1.topic)
              }),
              Set(payload.assignments.map(\.observationSHA256)).count == payload.assignments.count,
              payload.sourceTopics.allSatisfy(OpportunityGovernanceValidation.topic),
              payload.targetTopic.map(OpportunityGovernanceValidation.topic) ?? true,
              payload.assignments.allSatisfy({ OpportunityGovernanceValidation.topic($0.topic) }),
              event.signatures == event.signatures.sorted(by: { $0.signer < $1.signer }) else {
            throw OpportunityDocumentError.invalidDocument(
                "opportunity event collections are duplicated, unsorted, or contain invalid topics"
            )
        }
        if payload.kind == .opportunitiesMerged,
           let target = payload.targetTopic {
            guard !payload.sourceTopics.contains(target) else {
                throw OpportunityDocumentError.invalidDocument(
                    "a merge target must differ from every source topic"
                )
            }
        }
    }

    private static func require(_ condition: Bool, _ detail: String) throws {
        guard condition else { throw OpportunityDocumentError.invalidDocument(detail) }
    }
}

enum OpportunityGovernanceValidation {
    static func portableIdentifier(_ value: String) -> Bool {
        guard (1...128).contains(value.utf8.count),
              let first = value.utf8.first,
              let last = value.utf8.last,
              alphaNumeric(first), alphaNumeric(last) else { return false }
        return value.utf8.allSatisfy { alphaNumeric($0) || $0 == 45 || $0 == 46 || $0 == 95 || $0 == 58 }
    }

    static func boundedText(_ value: String, maximum: Int = 4_096) -> Bool {
        let bytes = value.utf8
        let lower = value.lowercased()
        let prohibited = [
            "begin openssh private key", "begin private key", "authorization: bearer",
            "password=", "passwd=", "api_key=", "apikey=", "access_token=",
            "secret_access_key=", "akia",
        ]
        return !bytes.isEmpty && bytes.count <= maximum && !bytes.contains(0) &&
            !prohibited.contains(where: lower.contains) &&
            !value.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0) && $0.value != 10 && $0.value != 9
            }
    }

    static func topic(_ value: String) -> Bool {
        value.utf8.count <= 128 &&
            value.range(
                of: "^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$",
                options: .regularExpression
            ) != nil
    }

    private static func alphaNumeric(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }
}
