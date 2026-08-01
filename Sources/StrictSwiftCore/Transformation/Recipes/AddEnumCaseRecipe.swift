import Foundation

struct AddEnumCaseRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "add-enum-case",
        version: 1,
        title: "Add an enum case",
        summary: "Adds one explicitly declared enum case and reports unproven switch consequences.",
        transformationClass: .explicitPolicy,
        requiredPlanningCapabilities: [.syntax],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .review,
        supportedSourceRoles: Set(SourceRole.allCases),
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("target", required: true, fields: [
                .string("symbol", required: true),
            ]),
            .object("enumCase", required: true, fields: [
                .strings("associatedValues"),
                .string("name", required: true),
            ]),
            .object("switchPolicy", fields: [
                .string("unprovenCompleteness", allowed: ["block", "review"]),
            ]),
            .string("ownership", required: true, allowed: ["in-place"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .additive,
            requiresBuild: true,
            requiresTests: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: add-archived-status
        recipe: add-enum-case@1
        target:
          symbol: Status
        enumCase:
          name: archived
        switchPolicy:
          unprovenCompleteness: review
        ownership: in-place
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let symbol = intent.string("target.symbol") else {
            throw TransformationError.invalidIntent("target.symbol is required")
        }
        guard let caseName = intent.string("enumCase.name") else {
            throw TransformationError.invalidIntent("enumCase.name is required")
        }
        try SyntaxRecipeSupport.validateIdentifier(caseName, field: "enumCase.name")
        let (file, nominal) = try SyntaxRecipeSupport.exactSource(
            symbol: symbol,
            snapshot: snapshot,
            allowedKinds: [.enum]
        )
        let path = WorkspaceLoader.relativePath(file.url, from: snapshot.projectRoot)
        if policy.isProtected(path) {
            return blockedDraft("Target source '\(path)' is protected by transformation policy.")
        }
        if file.symbols.contains(where: {
            $0.kind == .case && $0.parentID != nil && $0.name == caseName
        }) {
            return TransformationDraft(
                assessment: .automatic,
                ownership: .inPlace,
                operations: [],
                decisions: [],
                approvals: [],
                manualExtensionPoints: [],
                warnings: ["Enum case '\(caseName)' already exists; the intent is idempotently satisfied."],
                blockers: [],
                introducedTypes: 0,
                introducedProtocols: 0
            )
        }

        let associatedValues = intent.strings("enumCase.associatedValues") ?? []
        let payload = associatedValues.isEmpty
            ? ""
            : "(" + associatedValues.joined(separator: ", ") + ")"
        let insertion = "\n    case \(caseName)\(payload)\n"
        let content = try SyntaxRecipeSupport.inserting(
            insertion,
            atUTF8Offset: nominal.insertionOffset,
            in: file.source()
        )
        let unprovenPolicy = intent.string("switchPolicy.unprovenCompleteness")
        let switches = snapshot.index.switches.filter { !$0.hasDefault }
        let missingPolicy = !switches.isEmpty && unprovenPolicy == nil
        let decisions = missingPolicy ? [
            TransformationDecisionRequest(
                id: "unproven-switch-completeness",
                prompt: "Syntax-only inspection found \(switches.count) switch statement(s) without default clauses. How should unproven enum-switch completeness be handled?",
                allowedValues: ["review", "block"],
                impact: "The enum declaration can be changed mechanically, but exact semantic switch identity requires compiler/index evidence."
            )
        ] : []
        let blocked = unprovenPolicy == "block"
        return TransformationDraft(
            assessment: blocked ? .blocked : (decisions.isEmpty ? .review : .decisionsRequired),
            ownership: .inPlace,
            operations: decisions.isEmpty && !blocked ? [
                TransformationDraftOperation(
                    kind: .replace,
                    path: path,
                    expectedSHA256: file.contentSHA256,
                    newContent: content,
                    affectedSymbols: [symbol, "\(symbol).\(caseName)"]
                )
            ] : [],
            decisions: decisions,
            approvals: decisions.isEmpty && !blocked ? [
                TransformationApprovalRequirement(
                    id: "enum-case-policy",
                    reason: "Adding a case changes behaviour and exhaustive-switch obligations exactly as declared by intent."
                )
            ] : [],
            manualExtensionPoints: switches.map { "Review switch at \($0.path):\($0.line)" },
            warnings: switches.isEmpty ? [] : [
                "Switch identity is syntax-derived and not proven complete without compiler/index evidence."
            ],
            blockers: blocked ? ["Intent requires blocking when switch completeness is unproven."] : [],
            introducedTypes: 0,
            introducedProtocols: 0
        )
    }

    private func blockedDraft(_ reason: String) -> TransformationDraft {
        TransformationDraft(
            assessment: .protected,
            ownership: .inPlace,
            operations: [],
            decisions: [],
            approvals: [],
            manualExtensionPoints: [],
            warnings: [],
            blockers: [reason],
            introducedTypes: 0,
            introducedProtocols: 0
        )
    }
}
