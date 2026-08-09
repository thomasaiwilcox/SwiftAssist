struct MutationPhaseObservation: Equatable {
    let exitCode: Int32
    let timedOut: Bool
}

enum MutationOutcomeClassifier {
    /// Returns nil only when parsing and building succeeded but tests have not
    /// run yet. This keeps compiler failures out of the killed count.
    static func outcome(
        parseFailed: Bool,
        build: MutationPhaseObservation?,
        tests: [MutationPhaseObservation]?
    ) -> ReviewMutationOutcome? {
        if parseFailed { return .invalid }
        guard let build else { return nil }
        if build.timedOut { return .timedOut }
        if build.exitCode != 0 { return .invalid }
        guard let tests else { return nil }
        if tests.contains(where: \.timedOut) { return .timedOut }
        if tests.contains(where: { $0.exitCode != 0 }) { return .killed }
        return tests.isEmpty ? .unassessable : .survived
    }
}
