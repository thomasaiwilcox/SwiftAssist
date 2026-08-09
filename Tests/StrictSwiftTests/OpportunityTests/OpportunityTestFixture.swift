import Foundation
@testable import SwiftAssistCore

final class OpportunityFixture {
    enum Destination {
        case root
        case before
        case candidate
    }

    let root: URL
    let before: URL
    let candidate: URL

    struct ObservationGap {
        var category = "near-fit-recipe"
        var attemptedRecipe = "add-stored-property@1"
    }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("swiftassist-opportunity-tests-\(UUID().uuidString)")
        before = root.appendingPathComponent("before", isDirectory: true)
        candidate = root.appendingPathComponent("candidate", isDirectory: true)
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: true)
        _ = try write("Sources/App/Value.swift", in: .before, contents: "struct Value {}\n")
        _ = try write(
            "Sources/App/Value.swift",
            in: .candidate,
            contents: "struct Value { let count: Int }\n"
        )
    }

    func makeReview() async throws -> String {
        let report = try await ChangeReviewEngine().review(ChangeReviewRequest(
            projectRoot: candidate,
            baseRevision: nil,
            beforeDirectory: before,
            evaluationDate: "2026-08-02"
        ))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let path = ".swiftassist/reviews/opportunity/review.json"
        _ = try write(path, in: .candidate, data: encoder.encode(report))
        return path
    }

    func writeOpportunityPolicy() throws -> OpportunityAuthorityPolicy {
        _ = try write(
            ".swiftassist/opportunity-policy.yml",
            in: .candidate,
            contents: """
            schema: 1
            format: swiftassist-opportunity-policy
            roles:
              observer:
                identities: [routine-agent]
                permissions: [record-observation, attach-evidence, suggest-intent, append-comment]
              reviewer:
                identities: [reviewer]
                permissions: [merge-opportunities, split-opportunity, reject-opportunity, classify-opportunity, mark-exemplar, approve-for-design, approve-candidate-design]
              maintainer:
                identities: [maintainer]
                permissions: [scaffold-trusted-recipe, admit-recipe, deprecate-recipe, publish-registry]
            requirements:
              approveCandidateDesignReviewerSignatures: 1
              privilegedDecisionReviewerSignatures: 1
              privilegedDecisionMaintainerSignatures: 1
              maximumDecisionLifetimeSeconds: 3600
            """ + "\n"
        )
        return try OpportunityAuthorityPolicy.discover(in: candidate).0
    }

    func writeObservationRequest(
        id: String,
        review: String,
        rationale: String,
        filename: String = "observation.yml",
        plan: String? = nil,
        proof: String? = nil,
        gap: ObservationGap = ObservationGap(),
        supersedes: [String] = []
    ) throws -> URL {
        try write(
            "Requests/\(filename)",
            in: .candidate,
            contents: observationRequestSource(
                id: id,
                review: review,
                rationale: rationale,
                plan: plan,
                proof: proof,
                gap: gap,
                supersedes: supersedes
            )
        )
    }

    func observationRequestSource(
        id: String,
        review: String,
        rationale: String,
        semanticInputs: [String] = ["user-facing-title"],
        plan: String? = nil,
        proof: String? = nil,
        gap: ObservationGap = ObservationGap(),
        supersedes: [String] = []
    ) -> String {
        let semantic = semanticInputs.map { "  - \($0)" }.joined(separator: "\n")
        let transformationBindings = [
            plan.map { "plan: \($0)" },
            proof.map { "proof: \($0)" },
        ].compactMap { $0 }.joined(separator: "\n")
        let supersession = supersedes.isEmpty
            ? ""
            : "supersedesObservationSHA256:\n" + supersedes.map { "  - \($0)" }.joined(separator: "\n")
        return """
        schema: 1
        format: swiftassist-recipe-opportunity-request
        id: \(id)
        topic: selection-command-propagation
        review: \(review)
        \(transformationBindings)
        gap:
          category: \(gap.category)
          attemptedRecipe: \(gap.attemptedRecipe)
          recipesConsidered:
            - \(gap.attemptedRecipe)
          rationale: \(rationale)
        recurrenceRationale: This bounded surface is likely to recur.
        semanticInputs:
        \(semantic)
        candidateIntentFields:
          - command.title
        stableOperations:
          - add-command-surface
        verificationIdeas:
          - exact-declared-surface-coverage
        refusalIdeas:
          - ambiguous-command-anchor
        possibleDestination: recipe-evolution
        \(supersession)
        """ + "\n"
    }

    func writeAssessmentRequest(
        id: String,
        version: Int,
        coverage: [(String, String, String)],
        selectedExemplars: [String] = [],
        disposition: String = "recipe-evolution",
        transformationClass: String? = "T1-explicit-policy",
        supersedes: String? = nil
    ) throws -> URL {
        let coverageYAML = coverage.map { hash, disposition, rationale in
            """
              - observationSHA256: \(hash)
                disposition: \(disposition)
                rationale: \(rationale)
            """
        }.joined(separator: "\n")
        let exemplars = selectedExemplars.isEmpty
            ? " []"
            : "\n" + selectedExemplars.map { "  - \($0)" }.joined(separator: "\n")
        let transformationClassLine = transformationClass.map {
            """
            transformationClass: \($0)
            ownershipModes: [in-place]
            changeContract: additive
            intentSchema:
              version: 1
              rejectsUnknownKeys: true
              fields:
                - name: command
                  kind: object
                  required: true
                  allowedStringValues: []
                  fields:
                    - name: title
                      kind: string
                      required: true
                      allowedStringValues: []
                      fields: []
            architectureBudgets:
              maximumFilesCreated: 4
              maximumTypesIntroduced: 2
              maximumProtocolsIntroduced: 0
              maximumGeneratedLines: 400
              maximumGeneratedBytes: 32000
              maximumPublicAPIGrowth: 2
            """
        } ?? ""
        let supersessionLine = supersedes.map {
            "supersedesAssessmentSHA256: \($0)"
        } ?? ""
        let source = """
        schema: 1
        format: swiftassist-recipe-opportunity-assessment-request
        id: \(id)
        version: \(version)
        topic: selection-command-propagation
        observationCoverage:
        \(coverageYAML.isEmpty ? "  []" : coverageYAML)
        disposition: \(disposition)
        \(transformationClassLine)
        stableOperations:
          - add-command-surface
        variableInputs:
          - command.title
        semanticDecisions:
          - product-title
        refusalConditions:
          - ambiguous-command-anchor
        verificationRequirements:
          - exact-declared-surface-coverage
        selectedExemplarSHA256:\(exemplars)
        limitations:
          - The assessment does not grant transformation authority.
        \(supersessionLine)
        """ + "\n"
        return try write("Requests/assessment-\(id)-v\(version).yml", in: .candidate, contents: source)
    }

    @discardableResult
    func write(_ path: String, in destination: Destination, contents: String) throws -> URL {
        try write(path, in: destination, data: Data(contents.utf8))
    }

    @discardableResult
    func write(_ path: String, in destination: Destination, data: Data) throws -> URL {
        let url = directory(for: destination).appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
        return url
    }

    func removeRootFile(_ path: String) throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent(path))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }

    private func directory(for destination: Destination) -> URL {
        switch destination {
        case .root:
            return root
        case .before:
            return before
        case .candidate:
            return candidate
        }
    }
}
