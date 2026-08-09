import Foundation

/// Turns a bounded clone match into review evidence. Keeping this policy out of
/// the matching engine prevents similarity mechanics from silently acquiring
/// recommendation or semantic-authority responsibilities.
struct DuplicationPacketBuilder {
    typealias Candidate = DuplicationAnalyzer.Candidate
    typealias Match = DuplicationAnalyzer.Match

    private struct ConfidenceAssessment {
        let value: Double
        let band: DuplicationConfidenceBand
    }

    private let context: AnalysisContext

    init(context: AnalysisContext) {
        self.context = context
    }

    func makePacket(
        for candidates: [Candidate],
        match: Match
    ) async -> DuplicationDecisionPacket {
        let semantic = await semanticEvidence(for: candidates)
        let confidence = confidenceAssessment(match: match, semanticScore: semantic.score)
        let regions = candidates.map(makeRegion)
        let differences = describeDifferences(candidates)
        let sharedContractWitness = isSharedContractWitness(candidates: candidates, match: match)
        let renamedTestScaffolding = isRenamedTestScaffolding(
            candidates: candidates,
            match: match
        )
        let cautions = cautionSignals(
            candidates: candidates,
            match: match,
            sharedContractWitness: sharedContractWitness,
            renamedTestScaffolding: renamedTestScaffolding
        )
        let limitations = limitationSignals(
            candidateCount: candidates.count,
            match: match,
            semanticCoverage: semantic.coverage
        )

        return DuplicationDecisionPacket(
            groupId: groupIdentity(candidates),
            classification: match.classification,
            confidence: confidence.value,
            confidenceBand: confidence.band,
            evidence: DuplicationSimilarityEvidence(
                syntax: match.syntax,
                structure: match.structure,
                controlFlow: match.controlFlow,
                calls: match.calls,
                types: semantic.score,
                semanticResolutionCoverage: semantic.coverage
            ),
            analysisLayersUsed: semantic.coverage > 0 ? [.syntax, .semantic] : [.syntax],
            regions: regions,
            differences: differences,
            extractionSignals: [
                "\(regions.count) occurrences share a repeated extraction candidate.",
                "Control-flow similarity is \(percentage(match.controlFlow)).",
                "Call-surface similarity is \(percentage(match.calls))."
            ],
            cautionSignals: cautions,
            limitations: limitations,
            recommendation: recommendation(
                confidence: confidence.value,
                differences: differences,
                cautions: cautions,
                sharedContractWitness: sharedContractWitness,
                renamedTestScaffolding: renamedTestScaffolding
            ),
            validationGuidance: [
                "Run tests covering every enclosing symbol before and after extraction.",
                "Preserve evaluation order, throwing behavior, and actor isolation.",
                "Review differing calls and literals before selecting parameters."
            ]
        )
    }

    private func semanticEvidence(
        for candidates: [Candidate]
    ) async -> (score: Double?, coverage: Double) {
        guard context.capabilities.contains(.semantic),
              context.allowsAdvisorySemanticEnrichment(forRule: "code-duplication"),
              let resolver = context.semanticResolver else {
            return (nil, 0)
        }
        let references = Array(Set(candidates.flatMap(\.calls).map(\.location)))
        guard !references.isEmpty else { return (nil, 0) }

        let resolved = await resolver.resolveTypes(at: references)
        let coverage = Double(resolved.count) / Double(references.count)
        let identitiesByCandidate: [Set<String>] = candidates.map { candidate in
            Set<String>(candidate.calls.compactMap { call in
                guard let type = resolved[call.location] else { return nil }
                return type.declarationUSR ?? type.fullyQualifiedName
            })
        }
        guard let first = identitiesByCandidate.first else { return (nil, coverage) }
        let comparisons = identitiesByCandidate.dropFirst().map {
            duplicationSetSimilarity(first, $0)
        }
        guard !comparisons.isEmpty else { return (nil, coverage) }
        return (comparisons.reduce(0, +) / Double(comparisons.count), coverage)
    }

    private func confidenceAssessment(
        match: Match,
        semanticScore: Double?
    ) -> ConfidenceAssessment {
        let base = 0.35 * match.structure + 0.25 * match.controlFlow +
            0.20 * match.calls + 0.20 * match.syntax
        let value = min(1, max(0, semanticScore.map { base * 0.85 + $0 * 0.15 } ?? base * 0.92))
        let band: DuplicationConfidenceBand
        if value >= 0.90 {
            band = .high
        } else if value >= 0.78 {
            band = .medium
        } else {
            band = .low
        }
        return ConfidenceAssessment(value: value, band: band)
    }

    private func groupIdentity(_ candidates: [Candidate]) -> String {
        Candidate.hex(Candidate.hash(
            candidates.map(\.stableRegionIdentity).sorted().joined(separator: "|")
        ))
    }

    private func makeRegion(_ candidate: Candidate) -> DuplicationRegion {
        DuplicationRegion(
            id: candidate.regionIdentity,
            range: candidate.range,
            enclosingSymbol: candidate.symbol,
            module: candidate.module,
            role: candidate.role,
            tokenCount: candidate.tokenCount
        )
    }

    private func cautionSignals(
        candidates: [Candidate],
        match: Match,
        sharedContractWitness: Bool,
        renamedTestScaffolding: Bool
    ) -> [String] {
        var cautions: [String] = []
        if sharedContractWitness {
            cautions.append(
                "Occurrences implement the same inherited contract witness; structural similarity may be required interface scaffolding."
            )
        }
        if renamedTestScaffolding {
            cautions.append(
                "Identifier-renamed regions belong to separate test entry points; repeated arrange/act/assert scaffolding is expected."
            )
        }
        if Set(candidates.map(\.effects)).count > 1 {
            cautions.append("Effect or concurrency markers differ between occurrences.")
        }
        if Set(candidates.map(\.module)).count > 1 {
            cautions.append("Occurrences cross module boundaries; ownership must be chosen deliberately.")
        }
        if candidates.contains(where: { $0.literals.count > 2 }) && match.classification != .exact {
            cautions.append("Literal differences may encode distinct business policy.")
        }
        return cautions
    }

    private func limitationSignals(
        candidateCount: Int,
        match: Match,
        semanticCoverage: Double
    ) -> [String] {
        var limitations: [String] = []
        if semanticCoverage == 0 {
            limitations.append(
                "SourceKit/index identities were unavailable; confidence uses syntax and control-flow evidence only."
            )
        } else if semanticCoverage < 1 {
            limitations.append("Only part of the referenced API surface resolved semantically.")
        }
        if candidateCount > 2 &&
            (match.classification == .structural || match.classification == .behavioral) {
            limitations.append(
                "The clone group is transitively clustered; review pairwise differences before extracting it."
            )
        }
        limitations.append("Similarity is a review signal, not proof of behavioral equivalence.")
        return limitations
    }

    private func recommendation(
        confidence: Double,
        differences: [DuplicationDifference],
        cautions: [String],
        sharedContractWitness: Bool,
        renamedTestScaffolding: Bool
    ) -> DuplicationRecommendation {
        if sharedContractWitness || renamedTestScaffolding {
            return .likelyIntentional
        }
        if !cautions.isEmpty && confidence < 0.86 {
            return .likelyIntentional
        }
        if differences.contains(where: { $0.kind == "literal" || $0.kind == "call" }) {
            return .reviewParameterization
        }
        return .reviewExtraction
    }

    private func isRenamedTestScaffolding(
        candidates: [Candidate],
        match: Match
    ) -> Bool {
        match.classification == .renamed && candidates.allSatisfy {
            $0.role == .test && $0.isTestEntryPoint
        }
    }

    private func isSharedContractWitness(candidates: [Candidate], match: Match) -> Bool {
        guard match.classification != .exact,
              Set(candidates.map(\.symbol)).count == 1,
              let first = candidates.first else {
            return false
        }
        let sharedContracts = candidates.dropFirst().reduce(first.declaredContracts) { shared, candidate in
            shared.intersection(candidate.declaredContracts)
        }
        return !sharedContracts.isEmpty
    }

    private func describeDifferences(_ candidates: [Candidate]) -> [DuplicationDifference] {
        guard let first = candidates.first else { return [] }
        var result: [DuplicationDifference] = []
        if candidates.dropFirst().contains(where: { $0.callNames != first.callNames }) {
            result.append(DuplicationDifference(
                kind: "call",
                summary: "Referenced call names differ between occurrences."
            ))
        }
        if candidates.dropFirst().contains(where: { $0.literals != first.literals }) {
            result.append(DuplicationDifference(
                kind: "literal",
                summary: "Literal values or literal positions differ."
            ))
        }
        if candidates.dropFirst().contains(where: { $0.effects != first.effects }) {
            result.append(DuplicationDifference(
                kind: "effect",
                summary: "async/await, throwing, mutation, or isolation-related tokens differ."
            ))
        }
        if candidates.dropFirst().contains(where: { $0.controlFlow != first.controlFlow }) {
            result.append(DuplicationDifference(
                kind: "control-flow",
                summary: "Control-flow token sequences differ."
            ))
        }
        if result.isEmpty,
           candidates.dropFirst().contains(where: { $0.exactTokens != first.exactTokens }) {
            result.append(DuplicationDifference(
                kind: "syntax",
                summary: "Token structure differs outside the tracked calls, literals, effects, and control flow."
            ))
        }
        return result
    }

    private func percentage(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }
}
