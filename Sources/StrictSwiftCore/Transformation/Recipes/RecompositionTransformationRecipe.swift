import Foundation

struct RecompositionTransformationRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "recompose-source-family",
        version: 1,
        title: "Source-family recomposition",
        summary: "Physically recomposes an explicitly configured source family without changing its declaration surface.",
        transformationClass: .equivalent,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .automatic,
        supportedSourceRoles: Set(SourceRole.allCases),
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .string("family"),
            .string("ownership", required: true, allowed: ["in-place"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .equivalent,
            requiresBuild: true,
            requiresTests: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: recompose-domain-family
        recipe: recompose-source-family@1
        ownership: in-place
        """,
        compatibilityAliases: ["strictswift-recompose@1"]
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        let plan = try RecompositionEngine().plan(
            sourceFiles: snapshot.sourceFiles,
            projectRoot: snapshot.projectRoot,
            configuration: configuration
        )
        let selectedFamily = intent.string("family")
        let families = selectedFamily.map { requested in
            plan.families.filter { $0.id == requested }
        } ?? plan.families
        if let selectedFamily, families.isEmpty {
            throw TransformationError.invalidIntent("recomposition family '\(selectedFamily)' was not found")
        }
        let familyIDs = Set(families.map(\.id))
        let operations = plan.operations.filter { familyIDs.contains($0.familyID) }.map { operation in
            TransformationDraftOperation(
                kind: operation.kind.transformationKind,
                path: operation.path,
                expectedSHA256: operation.expectedSHA256,
                newContent: operation.newContent,
                affectedSymbols: families.first(where: { $0.id == operation.familyID }).map { [$0.owner] } ?? []
            )
        }
        let blockers = families.flatMap(\.blockers)
        let hasReview = families.contains { $0.assessment == .review }
        let hasBlocked = families.contains { $0.assessment == .blocked || $0.assessment == .protected }
        let approvals = hasReview
            ? [TransformationApprovalRequirement(
                id: "recomposition-layout",
                reason: "At least one selected source family requires an explicit cohesion/layout judgement."
            )]
            : []
        return TransformationDraft(
            assessment: hasBlocked ? .blocked : (hasReview ? .review : .automatic),
            ownership: .inPlace,
            operations: operations,
            decisions: [],
            approvals: approvals,
            manualExtensionPoints: [],
            warnings: plan.warnings,
            blockers: blockers,
            introducedTypes: 0,
            introducedProtocols: 0
        )
    }
}

private extension RecompositionOperationKind {
    var transformationKind: TransformationOperationKind {
        switch self {
        case .create: .create
        case .replace: .replace
        case .delete: .delete
        }
    }
}
