import Foundation

struct AddEnumCaseRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "add-enum-case",
        version: 1,
        title: "Add an enum case",
        summary: "Adds one syntax-validated enum case and reports unproven switch consequences.",
        transformationClass: .explicitPolicy,
        requiredPlanningCapabilities: [.syntax],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .review,
        supportedSourceRoles: Set(SourceRole.allCases),
        contextApplicability: TransformationContextApplicability(subjectKinds: [.enum]),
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
            recipeVerifier: "exact-enum-case-declaration",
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
        let request = try Request(intent: intent)
        let (file, nominal) = try SyntaxRecipeSupport.exactSource(
            symbol: request.symbol,
            snapshot: snapshot,
            allowedKinds: [.enum]
        )
        let path = WorkspaceLoader.relativePath(file.url, from: snapshot.projectRoot)
        if policy.isProtected(path) {
            return blockedDraft("Target source '\(path)' is protected by transformation policy.")
        }
        let existingCases = nominal.directEnumCases.filter { $0.name == request.enumCase.name }
        if !existingCases.isEmpty {
            let exact = existingCases.count == 1 &&
                existingCases[0].canonicalElementSpelling == request.enumCase.canonicalElementSpelling
            return TransformationDraft(
                assessment: exact ? .automatic : .blocked,
                ownership: .inPlace,
                operations: [],
                warnings: exact
                    ? ["The exact enum case '\(request.enumCase.name)' already exists; the intent is idempotently satisfied."]
                    : [],
                blockers: exact
                    ? []
                    : ["A same-name case exists in '\(request.symbol)' but does not match the requested associated-value shape."]
            )
        }

        let content = try SyntaxRecipeSupport.inserting(
            "\n    \(request.enumCase.source)\n",
            atUTF8Offset: nominal.insertionOffset,
            in: file.source()
        )
        let switches = snapshot.index.switches.filter { !$0.hasDefault }
        let extensionPoints = switches.map { "Review switch at \($0.path):\($0.line)" }
        let warnings = switches.isEmpty ? [] : [
            "Switch identity is syntax-derived and not proven complete without compiler/index evidence."
        ]
        if !switches.isEmpty && request.unprovenPolicy == nil {
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: .inPlace,
                operations: [],
                decisions: [.init(
                    id: "unproven-switch-completeness",
                    prompt: "Syntax-only inspection found \(switches.count) switch statement(s) without default clauses. How should unproven enum-switch completeness be handled?",
                    allowedValues: ["review", "block"],
                    impact: "The enum declaration can be changed mechanically, but exact semantic switch identity requires compiler/index evidence."
                )],
                manualExtensionPoints: extensionPoints,
                warnings: warnings
            )
        }
        if request.unprovenPolicy == "block" {
            return TransformationDraft(
                assessment: .blocked,
                ownership: .inPlace,
                operations: [],
                manualExtensionPoints: extensionPoints,
                warnings: warnings,
                blockers: ["Intent requires blocking when switch completeness is unproven."]
            )
        }
        return TransformationDraft(
            assessment: .review,
            ownership: .inPlace,
            operations: [.init(
                kind: .replace,
                path: path,
                expectedSHA256: file.contentSHA256,
                newContent: content,
                affectedSymbols: [request.symbol, "\(request.symbol).\(request.enumCase.name)"]
            )],
            approvals: [.init(
                id: "enum-case-policy",
                reason: "Adding the exact validated case changes behaviour and exhaustive-switch obligations as declared by intent."
            )],
            manualExtensionPoints: extensionPoints,
            warnings: warnings
        )
    }

    func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification {
        let request = try Request(intent: intent)
        let target = try? SyntaxRecipeSupport.exactSource(
            symbol: request.symbol,
            snapshot: after,
            allowedKinds: [.enum]
        )
        let matches = target?.1.directEnumCases.filter { $0.name == request.enumCase.name } ?? []
        let passed = matches.count == 1 &&
            matches[0].canonicalElementSpelling == request.enumCase.canonicalElementSpelling
        return TransformationRecipeVerification(
            checks: [.init(
                name: "exact-enum-case-declaration",
                status: passed ? .passed : .failed,
                detail: passed
                    ? "The target enum contains exactly the requested case and associated-value shape."
                    : "The target enum does not contain exactly one case with the requested associated-value shape."
            )],
            failed: !passed
        )
    }

    private struct Request {
        let symbol: String
        let enumCase: ValidatedEnumCaseDeclaration
        let unprovenPolicy: String?

        init(intent: TransformationIntent) throws {
            guard let symbol = intent.string("target.symbol") else {
                throw TransformationError.invalidIntent("target.symbol is required")
            }
            guard let caseName = intent.string("enumCase.name") else {
                throw TransformationError.invalidIntent("enumCase.name is required")
            }
            self.symbol = symbol
            enumCase = try SyntaxRecipeSupport.enumCaseDeclaration(
                name: caseName,
                associatedValues: intent.strings("enumCase.associatedValues") ?? []
            )
            unprovenPolicy = intent.string("switchPolicy.unprovenCompleteness")
        }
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
