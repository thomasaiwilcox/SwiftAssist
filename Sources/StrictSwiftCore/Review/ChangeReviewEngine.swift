import Foundation

public struct ChangeReviewRequest: Sendable {
    public let projectRoot: URL
    public let baseRevision: String?
    public let beforeDirectory: URL?
    public let policy: ReviewPolicy?
    public let specification: FeatureSpecification?
    public let benchmarkRuns: [ReviewBenchmarkReference]
    public let evaluationDate: String

    public init(
        projectRoot: URL,
        baseRevision: String? = "HEAD",
        beforeDirectory: URL? = nil,
        policy: ReviewPolicy? = nil,
        specification: FeatureSpecification? = nil,
        benchmarkRuns: [ReviewBenchmarkReference] = [],
        evaluationDate: String = ReviewEvaluationClock.todayUTC()
    ) {
        self.projectRoot = projectRoot
        self.baseRevision = baseRevision
        self.beforeDirectory = beforeDirectory
        self.policy = policy
        self.specification = specification
        self.benchmarkRuns = benchmarkRuns
        self.evaluationDate = evaluationDate
    }
}
public struct ChangeReviewEngine: Sendable {
    public init() {}

    public func repositoryContentSHA256(at projectRoot: URL) throws -> String {
        try ChangeReviewPipeline().repositoryContentSHA256(at: projectRoot)
    }

    public func review(_ request: ChangeReviewRequest) async throws -> ChangeReviewReport {
        try await ChangeReviewPipeline().review(request)
    }

    public static func compare(
        baseline: RepositoryHealthReport,
        candidate: RepositoryHealthReport,
        baselineChallenge: TestChallengeReport? = nil,
        candidateChallenge: TestChallengeReport? = nil
    ) throws -> RepositoryHealthComparison {
        guard baseline.scopeIdentitySHA256 == candidate.scopeIdentitySHA256 else {
            throw ReviewError.invalidRequest("repository-health scope identities are incompatible")
        }
        guard baseline.policySHA256 == candidate.policySHA256 else {
            throw ReviewError.invalidRequest("repository-health policy identities are incompatible")
        }
        guard baseline.configurationSHA256 == candidate.configurationSHA256 else {
            throw ReviewError.invalidRequest("repository-health configuration identities are incompatible")
        }
        guard baseline.registrySHA256 == candidate.registrySHA256 else {
            throw ReviewError.invalidRequest("repository-health registry identities are incompatible")
        }
        func percent(_ before: Int, _ after: Int) -> Double {
            before == 0 ? (after == 0 ? 0 : 100) : Double(after - before) / Double(before) * 100
        }
        let loc = percent(baseline.productionLines, candidate.productionLines)
        let files = percent(baseline.sourceFiles, candidate.sourceFiles)
        var interpretation: [String] = []
        if files > loc + 10 {
            interpretation.append("Source-file growth materially exceeds production-line growth; fragmentation review is recommended.")
        }
        if candidate.singleConformerProtocols > baseline.singleConformerProtocols {
            interpretation.append("Single-conformer protocol count increased; confirm each new seam is intentional.")
        }
        var dimensions = compatibleMetricChanges(baseline: baseline, candidate: candidate)
        switch (baselineChallenge, candidateChallenge) {
        case (.none, .none): break
        case let (.some(before), .some(after)):
            guard before.operatorRegistrySHA256 == after.operatorRegistrySHA256,
                  before.testMode == after.testMode,
                  before.testScopeSHA256 == after.testScopeSHA256 else {
                throw ReviewError.invalidRequest("mutation challenge registry and test scope are incompatible")
            }
            dimensions += mutationDimensionChanges(baseline: before, candidate: after)
        default:
            throw ReviewError.invalidRequest("mutation comparison requires both baseline and candidate challenge artifacts")
        }
        dimensions.sort { $0.id < $1.id }
        return RepositoryHealthComparison(
            schemaVersion: 1,
            format: "swiftassist-repository-health-comparison",
            proposalReference: ReviewProposalReference(relevantSections: ["§13 Longitudinal repository health"]),
            baseline: baseline,
            candidate: candidate,
            productionLinePercentChange: loc,
            sourceFilePercentChange: files,
            declarationPercentChange: percent(baseline.declarations, candidate.declarations),
            publicSymbolPercentChange: percent(baseline.publicSymbols, candidate.publicSymbols),
            dimensions: dimensions,
            interpretation: interpretation
        )
    }

    private static func compatibleMetricChanges(
        baseline: RepositoryHealthReport,
        candidate: RepositoryHealthReport
    ) -> [RepositoryHealthDimensionChange] {
        let old = Dictionary(uniqueKeysWithValues: baseline.metrics.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: candidate.metrics.map { ($0.id, $0) })
        return Set(old.keys).intersection(new.keys).sorted().compactMap { id in
            guard let before = old[id], let after = new[id], before.unit == after.unit,
                  before.sourceScope == after.sourceScope,
                  before.completeness == after.completeness else { return nil }
            let percent = before.value == 0
                ? (after.value == 0 ? 0 : 100)
                : (after.value - before.value) / before.value * 100
            return RepositoryHealthDimensionChange(
                id: id, unit: before.unit, baseline: before.value,
                candidate: after.value, absoluteChange: after.value - before.value,
                percentChange: percent
            )
        }
    }

    private static func mutationDimensionChanges(
        baseline: TestChallengeReport,
        candidate: TestChallengeReport
    ) -> [RepositoryHealthDimensionChange] {
        func counts(_ report: TestChallengeReport) -> [String: Double] {
            var values: [String: Double] = [:]
            for mutation in report.mutations {
                let id = "mutation.\(report.testMode).\(mutation.operatorID).\(mutation.outcome.rawValue)"
                values[id, default: 0] += 1
            }
            return values
        }
        let old = counts(baseline), new = counts(candidate)
        return Set(old.keys).union(new.keys).sorted().map { id in
            let before = old[id] ?? 0, after = new[id] ?? 0
            let percent = before == 0 ? (after == 0 ? 0 : 100) : (after - before) / before * 100
            return RepositoryHealthDimensionChange(
                id: id, unit: "mutations", baseline: before, candidate: after,
                absoluteChange: after - before, percentChange: percent
            )
        }
    }
}
