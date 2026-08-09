import Foundation

private struct AppIntentSpecification {
    let name: String
    let title: String
    let description: String
    let parameter: String
    let parameterType: String
    let parameterTitle: String
    let command: String
    let method: String
    let platform: String
    let introduced: String
    let output: String
    let ownership: SourceOwnershipMode

    init(intent: TransformationIntent) throws {
        guard let name = intent.string("intent.name"),
              let title = intent.string("intent.title"),
              let description = intent.string("intent.description"),
              let parameter = intent.string("parameter.name"),
              let parameterType = intent.string("parameter.type"),
              let parameterTitle = intent.string("parameter.title"),
              let command = intent.string("command.type"),
              let method = intent.string("command.method"),
              let platform = intent.string("availability.platform"),
              let introduced = intent.string("availability.introduced"),
              let output = intent.string("output"),
              let ownership = intent.ownership else {
            throw TransformationError.invalidIntent("all App Intent fields are required")
        }
        for (value, field) in [
            (name, "intent.name"),
            (parameter, "parameter.name"),
            (command, "command.type"),
            (method, "command.method"),
        ] {
            try SyntaxRecipeSupport.validateIdentifier(value, field: field)
        }
        guard introduced.range(
            of: #"^[0-9]+\.[0-9]+$"#,
            options: .regularExpression
        ) != nil else {
            throw TransformationError.invalidIntent("availability.introduced must be major.minor")
        }
        self.name = name
        self.title = title
        self.description = description
        self.parameter = parameter
        self.parameterType = parameterType
        self.parameterTitle = parameterTitle
        self.command = command
        self.method = method
        self.platform = platform
        self.introduced = introduced
        self.output = output
        self.ownership = ownership
    }
}

struct AddAppIntentRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "add-app-intent",
        version: 1,
        title: "Add an App Intent",
        summary: "Generates a bounded App Intent that delegates to one exact existing static async domain command.",
        transformationClass: .constrainedSynthesis,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.managed, .oneShot],
        defaultAssessment: .review,
        supportedSourceRoles: [.production],
        managedOutputRoots: ["Sources"],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("intent", required: true, fields: [
                .string("description", required: true),
                .string("name", required: true),
                .string("title", required: true),
            ]),
            .object("parameter", required: true, fields: [
                .string("name", required: true),
                .string("title", required: true),
                .string("type", required: true),
            ]),
            .object("command", required: true, fields: [
                .string("method", required: true),
                .string("type", required: true),
            ]),
            .object("availability", required: true, fields: [
                .string("introduced", required: true),
                .string("platform", required: true, allowed: ["iOS", "macOS", "watchOS", "visionOS"]),
            ]),
            .string("output", required: true),
            .string("ownership", required: true, allowed: ["managed", "one-shot"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .additive,
            recipeVerifier: "app-intent-domain-delegation",
            requiresBuild: true,
            requiresTests: true,
            requiresManagedDriftCheck: true
        ),
        architectureBudgets: ArchitectureBudgets(
            maximumFilesCreated: 1,
            maximumTypesIntroduced: 1,
            maximumProtocolsIntroduced: 0,
            maximumGeneratedLines: 70,
            maximumGeneratedBytes: 7_000,
            maximumPublicAPIGrowth: 1
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: complete-task-intent
        recipe: add-app-intent@1
        intent: { name: CompleteTaskIntent, title: Complete Task, description: Completes an existing task. }
        parameter: { name: taskID, type: String, title: Task }
        command: { type: CompleteTaskCommand, method: perform }
        availability: { platform: macOS, introduced: "14.0" }
        output: Sources/AppIntents/CompleteTaskIntent.swift
        ownership: managed
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        let specification = try AppIntentSpecification(intent: intent)
        guard snapshot.index.declarations.contains(where: { $0.name == specification.command }) else {
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: specification.ownership,
                operations: [],
                decisions: [.init(
                    id: "existing-domain-command",
                    prompt: "Name an existing domain command present in the selected repository.",
                    allowedValues: ["exact command symbol"],
                    impact: "Generated intents cannot own or duplicate domain behavior."
                )]
            )
        }
        let source = render(
            intent: intent,
            specification: specification
        )
        return try ManagedSourceSupport.draft(
            descriptor: descriptor,
            intent: intent,
            snapshot: snapshot,
            policy: policy,
            output: ManagedSourceOutput(
                path: specification.output,
                content: source,
                ownership: specification.ownership,
                affectedSymbols: [specification.name, specification.command],
                introducedTypes: 1
            ),
            approval: TransformationApprovalRequirement(
                id: "app-intent-surface",
                reason: "Intent metadata, availability, parameter and existing domain command delegation are explicit."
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
        let output = intent.string("output") ?? ""
        let command = intent.string("command.type") ?? ""
        let method = intent.string("command.method") ?? ""
        let source = try String(contentsOf: projectRoot.appendingPathComponent(output), encoding: .utf8)
        let call = "try await \(command).\(method)("
        let passed = source.components(separatedBy: call).count == 2
        return TransformationRecipeVerification(
            checks: [.init(
                name: "app-intent-domain-delegation",
                status: passed ? .passed : .failed,
                detail: passed
                    ? "The generated intent delegates exactly once to the declared domain command."
                    : "The generated intent does not contain exactly one declared domain-command delegation."
            )],
            failed: !passed
        )
    }

    private func render(
        intent: TransformationIntent,
        specification: AppIntentSpecification
    ) -> String {
        var lines = ManagedSourceSupport.header(
            descriptor: descriptor,
            intent: intent,
            ownership: specification.ownership
        )
        lines += [
            "#if canImport(AppIntents)",
            "import AppIntents",
            "",
            "@available(\(specification.platform) \(specification.introduced), *)",
            "public struct \(specification.name): AppIntent {",
            "    public static let title: LocalizedStringResource = \"\(escaped(specification.title))\"",
            "    public static let description = IntentDescription(\"\(escaped(specification.description))\")",
            "",
            "    @Parameter(title: \"\(escaped(specification.parameterTitle))\")",
            "    public var \(specification.parameter): \(specification.parameterType)",
            "",
            "    public init() {}",
            "",
            "    public func perform() async throws -> some IntentResult {",
            "        try await \(specification.command).\(specification.method)(\(specification.parameter))",
            "        return .result()",
            "    }",
            "}",
            "#endif",
            "",
        ]
        return lines.joined(separator: "\n")
    }

    private func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
