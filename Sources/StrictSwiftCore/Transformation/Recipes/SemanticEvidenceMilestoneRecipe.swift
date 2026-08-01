import Foundation

/// A read-only recipe-shaped evidence packet for T3 scenarios. These entries are
/// deliberately registered so agents can obtain typed decisions from the same
/// plan interface, but they never emit source operations.
struct SemanticEvidenceMilestoneRecipe: TransformationRecipe {
    struct Decision: Sendable {
        let key: String
        let prompt: String
        let allowedValues: [String]
        let impact: String
    }

    let descriptor: TransformationDescriptor
    let decisions: [Decision]
    let admissionBlocker: String

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        let missing = decisions.filter {
            intent.string("decisions.\($0.key)")?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
        }
        if !missing.isEmpty {
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: .inPlace,
                operations: [],
                decisions: missing.map {
                    TransformationDecisionRequest(
                        id: $0.key,
                        prompt: $0.prompt,
                        allowedValues: $0.allowedValues,
                        impact: $0.impact
                    )
                },
                manualExtensionPoints: ["No source operation is authorised by this evidence-milestone recipe."]
            )
        }
        return TransformationDraft(
            assessment: .blocked,
            ownership: .inPlace,
            operations: [],
            manualExtensionPoints: ["The complete decision packet may be attached to a future recipe-specific verifier."],
            blockers: [admissionBlocker]
        )
    }
}

extension SemanticEvidenceMilestoneRecipe {
    static let callbackToAsync = make(
        id: "migrate-callback-to-async",
        title: "Inspect callback-to-async migration decisions",
        contract: .refactor,
        decisions: [
            d("continuationStrategy", "Select the exact checked-continuation and single-resume strategy.", ["checked-throwing", "checked-nonthrowing"]),
            d("cancellationPropagation", "Define how task cancellation reaches the callback operation.", ["explicit-cancel-handle", "operation-cancellation-handler"]),
            d("isolation", "Declare executor or actor isolation for callback and resumption.", ["explicit actor or executor"]),
            d("compatibilityLifetime", "Define how long the callback compatibility wrapper remains.", ["one release", "deprecated window", "permanent boundary"]),
            d("errorMapping", "Define preservation or mapping of callback errors.", ["preserve identity", "explicit mapping table"]),
            d("ordering", "State callback ordering and repeat-callback assumptions.", ["single terminal callback", "explicit multi-callback policy"]),
        ],
        blocker: "Continuation single-resume, cancellation and compiler-isolation verification are not yet sufficient for source mutation."
    )

    static let taskOwnership = make(
        id: "establish-task-ownership",
        title: "Inspect unstructured task ownership decisions",
        contract: .refactor,
        decisions: [
            d("lifecycleOwner", "Name the exact lifecycle owner.", ["type and stored task property"]),
            d("cancellationPoint", "Name the deterministic cancellation point.", ["deinit", "lifecycle method", "structured scope"]),
            d("resultHandling", "Define result and error consumption.", ["awaited result", "owned error handler"]),
            d("inheritance", "State whether actor, priority and task-local inheritance is required.", ["required", "not required"]),
            d("detachedIntent", "State whether detached execution is genuinely required.", ["no", "yes with justification"]),
        ],
        blocker: "Lifetime and cancellation completeness cannot yet be proven across the selected ownership boundary."
    )

    static let actorReentrancy = make(
        id: "harden-actor-reentrancy",
        title: "Inspect actor reentrancy strategy",
        contract: .refactor,
        decisions: [
            d("strategy", "Select the explicit consistency strategy.", ["immutable-capture", "generation-token", "post-await-revalidation", "phase-splitting", "non-suspending-helper"]),
            d("invalidatedResult", "Define behavior when state changes during suspension.", ["discard", "retry", "surface conflict"]),
        ],
        blocker: "The selected consistency strategy lacks recipe-specific control-flow and compiler validation."
    )

    static let concurrencyContract = make(
        id: "propagate-concurrency-contract",
        title: "Inspect concurrency-contract propagation",
        contract: .refactor,
        decisions: [
            d("boundary", "Name the exact Sendable or isolation boundary.", ["symbol identity and contract"]),
            d("isolation", "Choose the approved isolation contract.", ["Sendable", "actor", "global actor", "sending"]),
            d("uncheckedPolicy", "Define policy for every unchecked conformance.", ["forbidden", "individually approved"]),
            d("testDoublePolicy", "Define managed test-double propagation.", ["regenerate", "not applicable"]),
        ],
        blocker: "Compiler identity and complete conformer/closure propagation evidence are not yet bound to this plan."
    )

    static let swiftUIOwnership = make(
        id: "correct-swiftui-state-ownership",
        title: "Inspect SwiftUI state ownership",
        contract: .refactor,
        decisions: [
            d("sourceOfTruth", "Name the single source of truth.", ["exact symbol and owner"]),
            d("lifetimeOwner", "Name the lifetime owner.", ["view", "ancestor", "environment", "application"]),
            d("creationSite", "Name the sole creation site.", ["exact source location"]),
            d("identity", "State whether identity persists across view recreation.", ["persistent", "recreated"]),
            d("mutationRights", "Define child mutation rights.", ["read-only", "binding", "action-only"]),
        ],
        blocker: "SwiftUI lifecycle correctness is not independently proven by the generic verifier."
    )

    static let persistenceSchema = make(
        id: "evolve-persistence-schema",
        title: "Inspect persistence-schema migration",
        contract: .migration,
        decisions: [
            d("schemaVersions", "Bind old and new schema versions.", ["explicit version pair"]),
            d("optionality", "Define optionality and existing-store behavior.", ["optional", "required with derivation"]),
            d("derivation", "Define default or migration derivation.", ["exact deterministic derivation"]),
            d("relationships", "Define relationship delete and inverse behavior.", ["explicit relationship policy"]),
            d("cloudKit", "State CloudKit compatibility assumptions.", ["explicit constraint set", "not applicable"]),
            d("failurePolicy", "Define migration failure behavior.", ["abort and preserve store", "explicit recovery"]),
        ],
        blocker: "Old-store migration execution and CloudKit schema evidence are required before source mutation."
    )

    static let measuredHotPath = make(
        id: "optimize-measured-hot-path",
        title: "Inspect measured hot-path optimization",
        contract: .refactor,
        decisions: [
            d("workload", "Bind the representative workload and hot-path symbol.", ["benchmark ID and symbol"]),
            d("baseline", "Bind the baseline measurement artifact.", ["artifact path and SHA-256"]),
            d("behaviorFixture", "Bind accepted behavioral outputs.", ["fixture path and SHA-256"]),
            d("minimumImprovement", "Define the minimum admitted improvement.", ["percentage or absolute threshold"]),
            d("regressionPolicy", "Define variance and regression policy.", ["sample count and confidence policy"]),
        ],
        blocker: "A runtime benchmark verification hook and reproducible measurement evidence are required before an optimization claim."
    )

    private static func make(
        id: String,
        title: String,
        contract: ChangeContract,
        decisions: [Decision],
        blocker: String
    ) -> SemanticEvidenceMilestoneRecipe {
        let decisionFields = decisions.map { TransformationIntentField.string($0.key) }
        return SemanticEvidenceMilestoneRecipe(
            descriptor: TransformationDescriptor(
                id: id,
                version: 1,
                title: title,
                summary: "Produces a strict, read-only semantic decision packet and never emits source operations.",
                transformationClass: .semanticJudgement,
                requiredPlanningCapabilities: [.syntax],
                supportedOwnershipModes: [.inPlace],
                defaultAssessment: .decisionsRequired,
                supportedSourceRoles: [.production, .test],
                intentSchema: TransformationIntentSchemaDescriptor(fields: [
                    .object("target", required: true, fields: [.string("symbol", required: true)]),
                    .object("decisions", required: true, fields: decisionFields),
                    .strings("evidence"),
                    .string("ownership", required: true, allowed: ["in-place"]),
                ]),
                verificationContract: VerificationContractDescriptor(
                    changeContract: contract,
                    requiresParse: false,
                    requiresBuild: false,
                    requiresTests: false,
                    requiresIdempotence: true
                ),
                architectureBudgets: ArchitectureBudgets(
                    maximumFilesCreated: 0,
                    maximumTypesIntroduced: 0,
                    maximumProtocolsIntroduced: 0,
                    maximumGeneratedLines: 0,
                    maximumGeneratedBytes: 0,
                    maximumPublicAPIGrowth: 0
                ),
                intentExample: """
                schema: 1
                format: swiftassist-transformation-intent
                id: inspect-\(id)
                recipe: \(id)@1
                target: { symbol: ExactTarget }
                decisions: {}
                evidence: []
                ownership: in-place
                """
            ),
            decisions: decisions,
            admissionBlocker: blocker
        )
    }

    private static func d(
        _ key: String,
        _ prompt: String,
        _ allowed: [String],
        impact: String = "This semantic decision must be explicit before evidence-specific verification can be designed."
    ) -> Decision {
        Decision(key: key, prompt: prompt, allowedValues: allowed, impact: impact)
    }
}
