import Foundation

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
        for (value, field) in [(name, "intent.name"), (parameter, "parameter.name"), (command, "command.type"), (method, "command.method")] {
            try SyntaxRecipeSupport.validateIdentifier(value, field: field)
        }
        guard introduced.range(of: #"^[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
            throw TransformationError.invalidIntent("availability.introduced must be major.minor")
        }
        guard snapshot.index.declarations.contains(where: { $0.name == command }) else {
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: ownership,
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
            ownership: ownership,
            name: name,
            title: title,
            description: description,
            parameter: parameter,
            parameterType: parameterType,
            parameterTitle: parameterTitle,
            command: command,
            method: method,
            platform: platform,
            introduced: introduced
        )
        return try ManagedSourceSupport.draft(
            descriptor: descriptor,
            intent: intent,
            snapshot: snapshot,
            policy: policy,
            output: output,
            content: source,
            ownership: ownership,
            affectedSymbols: [name, command],
            approvalID: "app-intent-surface",
            approvalReason: "Intent metadata, availability, parameter and existing domain command delegation are explicit.",
            introducedTypes: 1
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
        ownership: SourceOwnershipMode,
        name: String,
        title: String,
        description: String,
        parameter: String,
        parameterType: String,
        parameterTitle: String,
        command: String,
        method: String,
        platform: String,
        introduced: String
    ) -> String {
        var lines = ManagedSourceSupport.header(
            descriptor: descriptor,
            intent: intent,
            ownership: ownership
        )
        lines += [
            "#if canImport(AppIntents)",
            "import AppIntents",
            "",
            "@available(\(platform) \(introduced), *)",
            "public struct \(name): AppIntent {",
            "    public static let title: LocalizedStringResource = \"\(escaped(title))\"",
            "    public static let description = IntentDescription(\"\(escaped(description))\")",
            "",
            "    @Parameter(title: \"\(escaped(parameterTitle))\")",
            "    public var \(parameter): \(parameterType)",
            "",
            "    public init() {}",
            "",
            "    public func perform() async throws -> some IntentResult {",
            "        try await \(command).\(method)(\(parameter))",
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
