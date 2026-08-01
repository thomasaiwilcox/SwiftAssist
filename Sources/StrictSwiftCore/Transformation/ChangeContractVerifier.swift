import Foundation

struct ChangeContractVerification {
    let checks: [TransformationCheck]
    let failed: Bool
}

enum ChangeContractVerifier {
    static func verifyManagedProvenance(
        plan: TransformationPlan,
        after: WorkspaceSnapshot
    ) -> ChangeContractVerification {
        guard plan.ownership == .managed else {
            return ChangeContractVerification(checks: [], failed: false)
        }
        let provenanceIsPresent = managedProvenanceIsPresent(plan: plan, after: after)
        return ChangeContractVerification(
            checks: [
                check(
                    "managed-provenance",
                    passed: provenanceIsPresent,
                    passedDetail: "Every generated source carries matching recipe and intent provenance.",
                    failedDetail: "A generated source lacks matching recipe or intent provenance."
                )
            ],
            failed: !provenanceIsPresent
        )
    }

    static func verify(
        plan: TransformationPlan,
        descriptor: TransformationDescriptor,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        policy: TransformationPolicy
    ) -> ChangeContractVerification {
        let beforeDeclarations = declarationHashes(in: before)
        let afterDeclarations = declarationHashes(in: after)
        let beforePublic = publicDeclarationHashes(in: before)
        let afterPublic = publicDeclarationHashes(in: after)

        switch descriptor.verificationContract.changeContract {
        case .equivalent:
            let declarationsMatch = beforeDeclarations == afterDeclarations
            let publicAPIMatches = beforePublic == afterPublic
            return ChangeContractVerification(
                checks: [
                    check(
                        "declaration-preservation",
                        passed: declarationsMatch,
                        passedDetail: "All non-import declaration bodies are preserved.",
                        failedDetail: "The source-location-independent declaration surface changed."
                    ),
                    check(
                        "public-api-equivalence",
                        passed: publicAPIMatches,
                        passedDetail: "The syntax-derived public declaration surface is unchanged.",
                        failedDetail: "The syntax-derived public declaration surface changed."
                    ),
                ],
                failed: !declarationsMatch || !publicAPIMatches
            )
        case .additive:
            let declarationsPreserved = beforeDeclarations.isSubset(of: afterDeclarations)
            let publicPreserved = beforePublic.isSubset(of: afterPublic)
            let growth = afterPublic.subtracting(beforePublic).count
            let withinBudget = growth <= policy.budgets.maximumPublicAPIGrowth
            return ChangeContractVerification(
                checks: [
                    check(
                        "additive-declarations",
                        passed: declarationsPreserved,
                        passedDetail: "Every pre-existing declaration remains unchanged.",
                        failedDetail: "A pre-existing declaration was removed or changed."
                    ),
                    check(
                        "additive-public-api",
                        passed: publicPreserved && withinBudget,
                        passedDetail: "Existing public API is preserved and growth is within budget.",
                        failedDetail: "Public API was removed, changed, or exceeded its growth budget."
                    ),
                ],
                failed: !declarationsPreserved || !publicPreserved || !withinBudget
            )
        case .managedGeneration:
            let provenanceIsPresent = managedProvenanceIsPresent(plan: plan, after: after)
            return ChangeContractVerification(
                checks: [
                    check(
                        "managed-provenance",
                        passed: provenanceIsPresent,
                        passedDetail: "Every generated source carries matching recipe and intent provenance.",
                        failedDetail: "A generated source lacks matching recipe or intent provenance."
                    )
                ],
                failed: !provenanceIsPresent
            )
        case .migration, .refactor:
            let explicitlyReviewed = plan.assessment != .automatic
            return ChangeContractVerification(
                checks: [
                    check(
                        "semantic-change-approval",
                        passed: explicitlyReviewed,
                        passedDetail: "The semantic change requires explicit review or approval.",
                        failedDetail: "Migration and refactor contracts cannot be applied automatically."
                    )
                ],
                failed: !explicitlyReviewed
            )
        }
    }

    private static func managedProvenanceIsPresent(
        plan: TransformationPlan,
        after: WorkspaceSnapshot
    ) -> Bool {
        plan.operations.allSatisfy { operation in
            guard operation.kind != .delete,
                  let file = after.sourceFiles.first(where: {
                      WorkspaceLoader.relativePath($0.url, from: after.projectRoot) == operation.path
                  }) else {
                return operation.kind == .delete
            }
            let source = file.source()
            return source.contains("Generated by SwiftAssist") &&
                source.contains("Recipe: \(plan.recipe)") &&
                source.contains("Intent: \(plan.intentID)")
        }
    }

    private static func declarationHashes(in snapshot: WorkspaceSnapshot) -> Set<String> {
        Set(snapshot.index.declarations.map {
            SHA256Digest.hexDigest("\($0.qualifiedName)|\($0.kind.rawValue)|\($0.signature)")
        })
    }

    private static func publicDeclarationHashes(in snapshot: WorkspaceSnapshot) -> Set<String> {
        Set(snapshot.index.declarations.compactMap { declaration in
            guard declaration.signature.contains("public ") ||
                    declaration.signature.contains("open ") else { return nil }
            return SHA256Digest.hexDigest(
                "\(declaration.qualifiedName)|\(declaration.kind.rawValue)|\(declaration.signature)"
            )
        })
    }

    private static func check(
        _ name: String,
        passed: Bool,
        passedDetail: String,
        failedDetail: String
    ) -> TransformationCheck {
        TransformationCheck(
            name: name,
            status: passed ? .passed : .failed,
            detail: passed ? passedDetail : failedDetail
        )
    }
}
