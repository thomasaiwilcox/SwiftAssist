import Foundation

/// Semantic content for one privileged opportunity decision before authority,
/// policy hashes, timestamps, and signatures are attached.
package struct OpportunityDecisionIntent: Sendable {
    private enum Content: Sendable {
        case merged(
            id: String,
            sourceTopics: [String],
            targetTopic: String,
            rationale: String
        )
        case split(
            id: String,
            topic: String,
            assignments: [OpportunityObservationAssignment],
            rationale: String
        )
        case classified(
            id: String,
            topic: String,
            classification: OpportunityDisposition,
            rationale: String
        )
        case exemplar(
            id: String,
            topic: String,
            observationSHA256: String,
            rationale: String
        )
        case rejected(id: String, topic: String, rationale: String)
        case lifecycle(
            id: String,
            kind: OpportunityEventKind,
            topic: String,
            assessmentSHA256: String?,
            supersedesEventSHA256: String?,
            rationale: String
        )
    }

    private let content: Content

    package static func merged(
        id: String,
        sourceTopics: [String],
        targetTopic: String,
        rationale: String
    ) -> Self {
        Self(content: .merged(
            id: id,
            sourceTopics: sourceTopics,
            targetTopic: targetTopic,
            rationale: rationale
        ))
    }

    package static func split(
        id: String,
        topic: String,
        assignments: [OpportunityObservationAssignment],
        rationale: String
    ) -> Self {
        Self(content: .split(
            id: id,
            topic: topic,
            assignments: assignments,
            rationale: rationale
        ))
    }

    package static func classified(
        id: String,
        topic: String,
        classification: OpportunityDisposition,
        rationale: String
    ) -> Self {
        Self(content: .classified(
            id: id,
            topic: topic,
            classification: classification,
            rationale: rationale
        ))
    }

    package static func exemplar(
        id: String,
        topic: String,
        observationSHA256: String,
        rationale: String
    ) -> Self {
        Self(content: .exemplar(
            id: id,
            topic: topic,
            observationSHA256: observationSHA256,
            rationale: rationale
        ))
    }

    package static func rejected(id: String, topic: String, rationale: String) -> Self {
        Self(content: .rejected(id: id, topic: topic, rationale: rationale))
    }

    package static func lifecycle(
        id: String,
        kind: OpportunityEventKind,
        topic: String,
        assessmentSHA256: String?,
        supersedesEventSHA256: String?,
        rationale: String
    ) throws -> Self {
        let assessmentKinds: Set<OpportunityEventKind> = [
            .candidateDesignApproved,
            .recipeScaffolded,
            .recipeImplementationReviewed,
            .recipeAdmitted,
            .recipeDeprecated,
            .recipeRevoked,
        ]
        if assessmentKinds.contains(kind) {
            guard assessmentSHA256 != nil else {
                let detail = [.recipeAdmitted, .recipeDeprecated, .recipeRevoked].contains(kind)
                    ? "recipe lifecycle events require an assessment binding"
                    : "event requires an assessment binding"
                throw OpportunityDocumentError.invalidDocument(detail)
            }
        } else if kind == .decisionSuperseded {
            guard supersedesEventSHA256 != nil else {
                throw OpportunityDocumentError.invalidDocument(
                    "decision-superseded requires an event hash"
                )
            }
        } else {
            throw OpportunityDocumentError.invalidDocument(
                "\(kind.rawValue) is not a privileged lifecycle decision"
            )
        }
        return Self(content: .lifecycle(
            id: id,
            kind: kind,
            topic: topic,
            assessmentSHA256: assessmentSHA256,
            supersedesEventSHA256: supersedesEventSHA256,
            rationale: rationale
        ))
    }

    package var kind: OpportunityEventKind {
        switch content {
        case .merged: .opportunitiesMerged
        case .split: .opportunitySplit
        case .classified: .opportunityClassified
        case .exemplar: .implementationMarkedExemplary
        case .rejected: .opportunityRejected
        case .lifecycle(_, let kind, _, _, _, _): kind
        }
    }

    package var topic: String {
        switch content {
        case .merged(_, _, let targetTopic, _): targetTopic
        case .split(_, let topic, _, _),
             .classified(_, let topic, _, _),
             .exemplar(_, let topic, _, _),
             .rejected(_, let topic, _),
             .lifecycle(_, _, let topic, _, _, _): topic
        }
    }

    package var sourceTopics: [String] {
        guard case .merged(_, let sourceTopics, _, _) = content else { return [] }
        return sourceTopics
    }

    package func payload(authority: OpportunityDecisionAuthorityContext) -> OpportunityEventPayload {
        let role = OpportunityEventDocument.requiredRole(for: kind)
        switch content {
        case .merged(let id, let sourceTopics, let targetTopic, let rationale):
            return OpportunityEventPayload(
                id: id, kind: kind, topic: targetTopic,
                actor: authority.actor, role: role, occurredAt: authority.occurredAt,
                validUntil: authority.validUntil,
                opportunityPolicySHA256: authority.opportunityPolicySHA256,
                recipeTrustPolicySHA256: authority.recipeTrustPolicySHA256,
                sourceTopics: sourceTopics, targetTopic: targetTopic,
                rationale: rationale
            )
        case .split(let id, let topic, let assignments, let rationale):
            return OpportunityEventPayload(
                id: id, kind: kind, topic: topic,
                actor: authority.actor, role: role, occurredAt: authority.occurredAt,
                validUntil: authority.validUntil,
                opportunityPolicySHA256: authority.opportunityPolicySHA256,
                recipeTrustPolicySHA256: authority.recipeTrustPolicySHA256,
                assignments: assignments, rationale: rationale
            )
        case .classified(let id, let topic, let classification, let rationale):
            return OpportunityEventPayload(
                id: id, kind: kind, topic: topic,
                actor: authority.actor, role: role, occurredAt: authority.occurredAt,
                validUntil: authority.validUntil,
                opportunityPolicySHA256: authority.opportunityPolicySHA256,
                recipeTrustPolicySHA256: authority.recipeTrustPolicySHA256,
                classification: classification, rationale: rationale
            )
        case .exemplar(let id, let topic, let observationSHA256, let rationale):
            return OpportunityEventPayload(
                id: id, kind: kind, topic: topic,
                actor: authority.actor, role: role, occurredAt: authority.occurredAt,
                validUntil: authority.validUntil,
                opportunityPolicySHA256: authority.opportunityPolicySHA256,
                recipeTrustPolicySHA256: authority.recipeTrustPolicySHA256,
                observationSHA256: [observationSHA256], evidenceGrade: .exemplary,
                rationale: rationale
            )
        case .rejected(let id, let topic, let rationale):
            return OpportunityEventPayload(
                id: id, kind: kind, topic: topic,
                actor: authority.actor, role: role, occurredAt: authority.occurredAt,
                validUntil: authority.validUntil,
                opportunityPolicySHA256: authority.opportunityPolicySHA256,
                recipeTrustPolicySHA256: authority.recipeTrustPolicySHA256,
                rationale: rationale
            )
        case .lifecycle(
            let id,
            _,
            let topic,
            let assessmentSHA256,
            let supersedesEventSHA256,
            let rationale
        ):
            return OpportunityEventPayload(
                id: id, kind: kind, topic: topic,
                actor: authority.actor, role: role, occurredAt: authority.occurredAt,
                validUntil: authority.validUntil,
                opportunityPolicySHA256: authority.opportunityPolicySHA256,
                recipeTrustPolicySHA256: authority.recipeTrustPolicySHA256,
                assessmentSHA256: assessmentSHA256, rationale: rationale,
                supersedesEventSHA256: supersedesEventSHA256
            )
        }
    }
}

package struct OpportunityDecisionAuthorityContext: Sendable {
    package let actor: String
    package let occurredAt: Date
    package let validUntil: Date
    package let opportunityPolicySHA256: String
    package let recipeTrustPolicySHA256: String

    package init(
        actor: String,
        occurredAt: Date,
        validUntil: Date,
        opportunityPolicySHA256: String,
        recipeTrustPolicySHA256: String
    ) {
        self.actor = actor
        self.occurredAt = occurredAt
        self.validUntil = validUntil
        self.opportunityPolicySHA256 = opportunityPolicySHA256
        self.recipeTrustPolicySHA256 = recipeTrustPolicySHA256
    }
}
