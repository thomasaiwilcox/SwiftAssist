import Foundation

private struct AdapterField {
    let domain: String
    let representation: String
    let policy: String
}

struct DeriveRepresentationAdapterRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "derive-representation-adapter",
        version: 1,
        title: "Derive a representation adapter",
        summary: "Generates a complete bidirectional adapter for explicitly direct or renamed fields and abstains from lossy or transformed policy.",
        transformationClass: .constrainedSynthesis,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.managed, .oneShot],
        defaultAssessment: .review,
        supportedSourceRoles: [.production, .test],
        managedOutputRoots: ["Sources", "Tests"],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("types", required: true, fields: [
                .string("domain", required: true),
                .string("representation", required: true),
            ]),
            .objects("fields", required: true, fields: [
                .string("domain", required: true),
                .string("policy", required: true, allowed: ["direct", "renamed", "transformed", "defaulted", "omitted", "lossy"]),
                .string("representation", required: true),
            ]),
            .strings("historicalFixtures", required: true),
            .strings("imports"),
            .string("output", required: true),
            .string("ownership", required: true, allowed: ["managed", "one-shot"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .managedGeneration,
            recipeVerifier: "adapter-historical-fixtures",
            requiresBuild: true,
            requiresTests: true,
            requiresManagedDriftCheck: true
        ),
        architectureBudgets: ArchitectureBudgets(
            maximumFilesCreated: 1,
            maximumTypesIntroduced: 0,
            maximumProtocolsIntroduced: 0,
            maximumGeneratedLines: 160,
            maximumGeneratedBytes: 12_000,
            maximumPublicAPIGrowth: 2
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-persistence-adapter
        recipe: derive-representation-adapter@1
        types: { domain: Task, representation: PersistedTask }
        fields:
          - { domain: id, representation: id, policy: direct }
          - { domain: title, representation: storedTitle, policy: renamed }
        historicalFixtures: [Tests/Fixtures/task-v1.json]
        imports: [Foundation]
        output: Sources/Adapters/Task+PersistedTask.swift
        ownership: managed
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let domain = intent.string("types.domain"),
              let representation = intent.string("types.representation"),
              let output = intent.string("output"),
              let ownership = intent.ownership else {
            throw TransformationError.invalidIntent("types, output and ownership are required")
        }
        try SyntaxRecipeSupport.validateIdentifier(domain, field: "types.domain")
        try SyntaxRecipeSupport.validateIdentifier(representation, field: "types.representation")
        let fields = try mappingFields(intent)
        let unsupported = fields.filter { !["direct", "renamed"].contains($0.policy) }
        guard unsupported.isEmpty else {
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: ownership,
                operations: [],
                decisions: [.init(
                    id: "non-lossless-field-policy",
                    prompt: "Provide product-specific transformation, default, omission or loss evidence outside this bounded v1 recipe.",
                    allowedValues: ["use a lossless direct/renamed mapping", "defer to a reviewed future recipe"],
                    impact: "The v1 recipe generates only independently round-trippable field mappings."
                )]
            )
        }
        let imports = intent.strings("imports") ?? []
        for module in imports { try SyntaxRecipeSupport.validateIdentifier(module, field: "imports") }
        let source = render(
            intent: intent,
            domain: domain,
            representation: representation,
            fields: fields,
            imports: imports,
            ownership: ownership
        )
        return try ManagedSourceSupport.draft(
            descriptor: descriptor,
            intent: intent,
            snapshot: snapshot,
            policy: policy,
            output: ManagedSourceOutput(
                path: output,
                content: source,
                ownership: ownership,
                affectedSymbols: [domain, representation],
                introducedTypes: 0
            ),
            approval: TransformationApprovalRequirement(
                id: "representation-adapter",
                reason: "Every field mapping and historical compatibility fixture is explicit."
            )
        )
    }

    func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification {
        let fixtures = intent.strings("historicalFixtures") ?? []
        let missing = fixtures.filter {
            !FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent($0).path)
        }
        return TransformationRecipeVerification(
            checks: [.init(
                name: "adapter-historical-fixtures",
                status: missing.isEmpty && !fixtures.isEmpty ? .passed : .failed,
                detail: missing.isEmpty && !fixtures.isEmpty
                    ? "Historical fixtures are present; repository tests independently exercise the generated adapter."
                    : "Missing historical fixtures: \(missing.sorted().joined(separator: ", "))."
            )],
            failed: !missing.isEmpty || fixtures.isEmpty
        )
    }

    private func mappingFields(_ intent: TransformationIntent) throws -> [AdapterField] {
        guard let values = intent.value("fields")?.array, !values.isEmpty else {
            throw TransformationError.invalidIntent("fields must not be empty")
        }
        let fields = try values.enumerated().map { index, value -> AdapterField in
            guard let object = value.object,
                  let domain = object["domain"]?.string,
                  let representation = object["representation"]?.string,
                  let policy = object["policy"]?.string else {
                throw TransformationError.invalidIntent("fields[\(index)] is incomplete")
            }
            try SyntaxRecipeSupport.validateIdentifier(domain, field: "fields.domain")
            try SyntaxRecipeSupport.validateIdentifier(representation, field: "fields.representation")
            return AdapterField(domain: domain, representation: representation, policy: policy)
        }
        guard Set(fields.map(\.domain)).count == fields.count,
              Set(fields.map(\.representation)).count == fields.count else {
            throw TransformationError.invalidIntent("adapter field names must be unique on both sides")
        }
        return fields
    }

    private func render(
        intent: TransformationIntent,
        domain: String,
        representation: String,
        fields: [AdapterField],
        imports: [String],
        ownership: SourceOwnershipMode
    ) -> String {
        var lines = ManagedSourceSupport.header(
            descriptor: descriptor,
            intent: intent,
            ownership: ownership
        )
        lines += imports.sorted().map { "import \($0)" }
        if !imports.isEmpty { lines.append("") }
        lines += [
            "public extension \(domain) {",
            "    init(representation: \(representation)) {",
            "        self.init(",
        ]
        lines.append(fields.map { "            \($0.domain): representation.\($0.representation)" }.joined(separator: ",\n"))
        lines += ["        )", "    }", "}", "", "public extension \(representation) {", "    init(domain: \(domain)) {", "        self.init("]
        lines.append(fields.map { "            \($0.representation): domain.\($0.domain)" }.joined(separator: ",\n"))
        lines += ["        )", "    }", "}", ""]
        return lines.joined(separator: "\n")
    }
}
