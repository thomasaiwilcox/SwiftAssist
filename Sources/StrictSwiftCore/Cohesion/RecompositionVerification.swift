import Foundation

public extension RecompositionEngine {
    /// Verifies selected families in an isolated workspace and publishes the
    /// exact planned operations only after every configured gate passes.
    ///
    /// Review approval authorizes the cohesion decision. It does not bypass
    /// hashes, parsing, topology, semantic-import, build, test, API, StrictSwift,
    /// diff, or idempotence checks.
    func verifyAndApply(
        _ plan: RecompositionPlan,
        projectRoot: URL,
        configuration: Configuration,
        familyIDs: Set<String>? = nil,
        approvedReviewFamilyIDs: Set<String> = [],
        approvalProvenance: [String: String] = [:],
        allowNetworkPackageResolution: Bool = false
    ) async throws -> RecompositionProofBundle {
        try await RecompositionVerifier().verifyAndApply(
            plan,
            projectRoot: projectRoot,
            configuration: configuration,
            familyIDs: familyIDs,
            approvedReviewFamilyIDs: approvedReviewFamilyIDs,
            approvalProvenance: approvalProvenance,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
    }

    /// Restores exact original bytes from an interrupted final publication.
    @discardableResult
    func recover(projectRoot: URL) throws -> Bool {
        try RecompositionTransaction.recover(projectRoot: projectRoot.standardizedFileURL)
    }
}
