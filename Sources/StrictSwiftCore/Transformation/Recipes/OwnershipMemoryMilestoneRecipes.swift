import Foundation

/// Registered, typed admission boundaries for ownership-memory transformations
/// whose semantics or evidence cannot yet be proven by a bounded source edit.
/// They make the portfolio discoverable without granting mutation authority.
struct OwnershipMemoryMilestoneRecipe: TransformationRecipe {
    struct Decision: Sendable {
        let key: String
        let prompt: String
        let allowedValues: [String]
    }

    let descriptor: TransformationDescriptor
    let decisions: [Decision]
    let evidenceRequired: [String]
    let blocker: String

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let symbol = intent.string("target.symbol") else {
            throw TransformationError.invalidIntent("target.symbol is required")
        }
        let matches = snapshot.index.declarations.filter {
            $0.name == symbol || $0.qualifiedName == symbol
        }
        guard !matches.isEmpty else {
            return blocked(
                blocker: "Exact target '\(symbol)' was not found in the selected source snapshot.",
                missingEvidence: ["exact-target-identity"]
            )
        }
        guard matches.count == 1 else {
            return blocked(
                blocker: "Target '\(symbol)' is ambiguous across \(matches.count) declarations.",
                missingEvidence: ["semantic-declaration-identity"]
            )
        }

        let missing = decisions.filter {
            intent.string("decisions.\($0.key)")?
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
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
                        impact: "Ownership, lifetime, allocation timing, API compatibility, or unsafe scope may change."
                    )
                },
                manualExtensionPoints: [
                    "This admission milestone is read-only and cannot emit source operations."
                ],
                gaps: [gap(
                    summary: "Semantic ownership decisions remain incomplete.",
                    missingEvidence: []
                )]
            )
        }

        let suppliedEvidence = intent.strings("evidence") ?? []
        let missingEvidence = evidenceRequired.filter { requirement in
            !suppliedEvidence.contains(where: { $0.hasPrefix(requirement + ":") })
        }
        let reason = missingEvidence.isEmpty
            ? blocker
            : "Required governed evidence is missing: \(missingEvidence.joined(separator: ", "))."
        return blocked(blocker: reason, missingEvidence: missingEvidence)
    }

    private func blocked(
        blocker reason: String,
        missingEvidence: [String]
    ) -> TransformationDraft {
        TransformationDraft(
            assessment: .blocked,
            ownership: .inPlace,
            operations: [],
            manualExtensionPoints: [
                "Admit a narrower recipe only after its verifier and positive, negative, and refusal scenarios are governed."
            ],
            blockers: [reason],
            gaps: [gap(summary: reason, missingEvidence: missingEvidence)]
        )
    }

    private func gap(
        summary: String,
        missingEvidence: [String]
    ) -> TransformationGap {
        TransformationGap(
            id: "\(descriptor.id)-admission-boundary",
            category: missingEvidence.isEmpty ? .verificationUnavailable : .missingPlanningCapability,
            source: .recipe,
            summary: summary,
            potentiallyRecipeAddressable: true,
            supported: ["typed intent", "exact syntax snapshot", "explicit semantic decisions"],
            unsupported: ["generic source mutation", "unmatched performance claims"],
            missingEvidence: missingEvidence,
            recommendedAction: .recordOpportunity
        )
    }
}

extension OwnershipMemoryMilestoneRecipe {
    static let captureRequiredValues = make(
        id: "capture-required-values",
        title: "Inspect narrow closure capture",
        decisions: [
            d("captureValues", "Name the exact dependencies or immutable values to capture.", ["exact symbol list"]),
            d("snapshotSemantics", "Define snapshot versus live-read semantics.", ["snapshot", "live read through declared owner"]),
            d("requiredWork", "State whether work must keep its owner alive.", ["yes", "no"]),
        ],
        evidence: ["semantic-call-sites", "retention-chain", "behavior-tests"],
        blocker: "Capture-context rewriting is not admitted until snapshot semantics and closure behavior are independently verified."
    )

    static let autoreleaseBoundary = make(
        id: "introduce-autorelease-boundary",
        title: "Inspect autorelease batch boundary",
        decisions: [
            d("batchScope", "Name the exact Objective-C-heavy batch scope.", ["exact source range"]),
            d("survivingObjects", "Name objects that must survive the boundary.", ["exact owned values", "none"]),
        ],
        evidence: ["runtime-memory", "behavior-tests"],
        blocker: "A generic autorelease-pool insertion cannot prove object survival or runtime benefit."
    )

    static let ownershipParameter = make(
        id: "adopt-ownership-parameter-contract",
        title: "Inspect borrowing or consuming API contract",
        decisions: [
            d("parameter", "Name the exact parameter declaration.", ["exact parameter identity"]),
            d("ownership", "Choose the public ownership contract.", ["borrowing", "consuming"]),
            d("compatibility", "Declare source/API/ABI migration policy.", ["internal-only", "explicit consumer migration"]),
        ],
        evidence: ["semantic-call-sites", "compiler-ownership", "consumer-build"],
        blocker: "Ownership-modifier propagation is not admitted without complete call sites and matched compiler verification."
    )

    static let noncopyableResource = make(
        id: "adopt-noncopyable-resource",
        title: "Inspect noncopyable unique resource",
        decisions: [
            d("terminalOperations", "Declare every terminal operation.", ["exact operation list"]),
            d("destructionFallback", "Declare destruction fallback behavior.", ["exact fallback", "none with rationale"]),
            d("transfer", "Declare transfer policy.", ["transferable", "nontransferable"]),
            d("compatibility", "Declare consumer migration policy.", ["internal-only", "explicit consumer migration"]),
        ],
        evidence: ["resource-policy", "semantic-call-sites", "compiler-ownership", "behavior-tests"],
        blocker: "Noncopyable propagation is not admitted until all copies, terminal paths, and consumer constraints are proven."
    )

    static let span = make(
        id: "replace-pointer-count-with-span",
        title: "Inspect pointer-count to Span migration",
        decisions: [
            d("backingStorage", "Name the exact backing storage owner.", ["exact symbol"]),
            d("bounds", "Declare bounds and failure semantics.", ["precondition", "throw", "validated by caller"]),
            d("compatibility", "Declare migration boundary.", ["internal", "compatibility wrapper"]),
        ],
        evidence: ["toolchain-capability", "semantic-call-sites", "strict-memory-safety", "behavior-tests"],
        blocker: "Span migration is not admitted without exact lifetime containment and consumer-toolchain capability."
    )

    static let inlineArray = make(
        id: "replace-fixed-buffer-with-inline-array",
        title: "Inspect fixed buffer to InlineArray migration",
        decisions: [
            d("count", "Declare the compile-time element-count invariant.", ["positive compile-time count"]),
            d("initialization", "Declare complete initialization behavior.", ["exact initialization policy"]),
            d("representation", "Declare public representation policy.", ["internal", "public migration"]),
        ],
        evidence: ["toolchain-capability", "semantic-call-sites", "compiler-ownership", "runtime-memory"],
        blocker: "InlineArray migration is not admitted without a proven fixed-count invariant and matched evidence."
    )

    static let cowStorage = make(
        id: "introduce-copy-on-write-storage",
        title: "Inspect custom copy-on-write storage",
        decisions: [
            d("valueSemantics", "Declare observable value semantics.", ["exact invariant set"]),
            d("mutation", "Declare uniqueness and mutation behavior.", ["exact mutation policy"]),
            d("sendability", "Declare isolation and Sendable behavior.", ["value Sendable", "isolated", "not Sendable"]),
        ],
        evidence: ["semantic-alias-flow", "compiler-ownership", "runtime-memory", "behavior-tests"],
        blocker: "Custom COW synthesis is not admitted without measured copy cost and complete aliasing semantics."
    )

    static let workingBuffer = make(
        id: "reuse-working-buffer",
        title: "Inspect reusable working buffer",
        decisions: [
            d("owner", "Name the buffer owner and isolation boundary.", ["exact owner and isolation"]),
            d("reset", "Declare reset behavior between uses.", ["exact reset operation"]),
            d("retainedCapacity", "Declare maximum retained capacity and exceptional shrink policy.", ["explicit byte/count bound"]),
        ],
        evidence: ["compiler-ownership", "runtime-memory", "concurrency-tests", "behavior-tests"],
        blocker: "Working-buffer reuse is not admitted until concurrency, state reset, and retained peak capacity are proven."
    )

    static let intermediateCollections = make(
        id: "eliminate-intermediate-collections",
        title: "Inspect intermediate collection elimination",
        decisions: [
            d("evaluation", "Declare evaluation order and side-effect policy.", ["pure and order-preserving", "explicit equivalence fixture"]),
            d("laziness", "Declare eager versus lazy semantics.", ["preserve eager", "adopt lazy explicitly"]),
            d("errors", "Declare error and cancellation behavior.", ["preserve exact behavior"]),
        ],
        evidence: ["compiler-ownership", "runtime-memory", "behavior-tests"],
        blocker: "Pipeline rewriting is not admitted until evaluation, ordering, and side-effect equivalence are proven."
    )

    static let unsafeBoundary = make(
        id: "isolate-unsafe-memory-boundary",
        title: "Inspect unsafe memory boundary isolation",
        decisions: [
            d("preconditions", "Declare every safe API precondition.", ["exact precondition list"]),
            d("owner", "Name the boundary owner and review authority.", ["exact symbol and approval"]),
            d("publicSurface", "Declare permitted unsafe public surface.", ["none", "explicitly approved"]),
        ],
        evidence: ["strict-memory-safety", "compiler-ownership", "behavior-tests", "fuzz-or-property-tests"],
        blocker: "Unsafe-boundary movement is not admitted until the safe contract and strict-memory-safety delta are verified."
    )

    private static func make(
        id: String,
        title: String,
        decisions: [Decision],
        evidence: [String],
        blocker: String
    ) -> OwnershipMemoryMilestoneRecipe {
        OwnershipMemoryMilestoneRecipe(
            descriptor: TransformationDescriptor(
                id: id,
                version: 1,
                title: title,
                summary: "Produces a strict ownership-memory admission packet and deliberately performs no source mutation.",
                transformationClass: .constrainedSynthesis,
                requiredPlanningCapabilities: [.syntax],
                supportedOwnershipModes: [.inPlace],
                defaultAssessment: .decisionsRequired,
                supportedSourceRoles: [.production, .test],
                intentSchema: TransformationIntentSchemaDescriptor(fields: [
                    .object("target", required: true, fields: [.string("symbol", required: true)]),
                    .object("decisions", required: true, fields: decisions.map {
                        .string($0.key)
                    }),
                    .strings("evidence"),
                    .string("ownership", required: true, allowed: ["in-place"]),
                ]),
                verificationContract: VerificationContractDescriptor(
                    changeContract: .refactor,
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
            evidenceRequired: evidence,
            blocker: blocker
        )
    }

    private static func d(
        _ key: String,
        _ prompt: String,
        _ allowedValues: [String]
    ) -> Decision {
        Decision(key: key, prompt: prompt, allowedValues: allowedValues)
    }
}
