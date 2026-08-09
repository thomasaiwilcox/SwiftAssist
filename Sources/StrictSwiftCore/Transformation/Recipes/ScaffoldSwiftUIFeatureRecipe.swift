import Foundation

struct ScaffoldSwiftUIFeatureRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "scaffold-swiftui-feature",
        version: 1,
        title: "Scaffold a cohesive SwiftUI feature",
        summary: "Creates one cohesive view-and-state-owner source with an injected async action and no generated domain behavior or protocol.",
        transformationClass: .constrainedSynthesis,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.managed, .oneShot],
        defaultAssessment: .review,
        supportedSourceRoles: [.production],
        managedOutputRoots: ["Sources"],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("feature", required: true, fields: [
                .string("name", required: true),
                .string("title", required: true),
            ]),
            .object("action", required: true, fields: [
                .string("label", required: true),
                .string("name", required: true),
            ]),
            .string("domainCommand"),
            .string("output", required: true),
            .string("ownership", required: true, allowed: ["managed", "one-shot"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .additive,
            recipeVerifier: "swiftui-cohesion-budget",
            requiresBuild: true,
            requiresTests: true,
            requiresManagedDriftCheck: true
        ),
        architectureBudgets: ArchitectureBudgets(
            maximumFilesCreated: 1,
            maximumTypesIntroduced: 2,
            maximumProtocolsIntroduced: 0,
            maximumGeneratedLines: 90,
            maximumGeneratedBytes: 8_000,
            maximumPublicAPIGrowth: 2
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-progress-feature
        recipe: scaffold-swiftui-feature@1
        feature: { name: TaskProgress, title: Task Progress }
        action: { name: refresh, label: Refresh }
        output: Sources/Features/TaskProgressFeature.swift
        ownership: one-shot
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let name = intent.string("feature.name"),
              let title = intent.string("feature.title"),
              let action = intent.string("action.name"),
              let label = intent.string("action.label"),
              let output = intent.string("output"),
              let ownership = intent.ownership else {
            throw TransformationError.invalidIntent("feature, action, output and ownership are required")
        }
        try SyntaxRecipeSupport.validateIdentifier(name, field: "feature.name")
        try SyntaxRecipeSupport.validateIdentifier(action, field: "action.name")
        guard let domainCommand = intent.string("domainCommand") else {
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: ownership,
                operations: [],
                decisions: [.init(
                    id: "existing-domain-command",
                    prompt: "Name the existing domain command represented by the injected action closure.",
                    allowedValues: ["exact existing symbol"],
                    impact: "The scaffold must not become a second source of domain behavior."
                )]
            )
        }
        guard snapshot.index.declarations.contains(where: { $0.name == domainCommand }) else {
            return TransformationDraft(
                assessment: .blocked,
                ownership: ownership,
                operations: [],
                blockers: ["Existing domain command '\(domainCommand)' was not found."]
            )
        }
        let source = render(
            intent: intent,
            ownership: ownership,
            name: name,
            title: title,
            action: action,
            label: label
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
                affectedSymbols: ["\(name)Model", "\(name)View"],
                introducedTypes: 2
            ),
            approval: TransformationApprovalRequirement(
                id: "swiftui-feature-scaffold",
                reason: "The source-of-truth lifetime, injected domain action, title and UI action are explicit."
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
        let source = try String(contentsOf: projectRoot.appendingPathComponent(output), encoding: .utf8)
        let name = intent.string("feature.name") ?? ""
        let forbidden = ["protocol ", "ServiceLocator", "Factory", "Repository"]
        let valid = source.contains("@MainActor") &&
            source.contains("@Observable") &&
            source.contains("struct \(name)View") &&
            forbidden.allSatisfy { !source.contains($0) }
        return TransformationRecipeVerification(
            checks: [.init(
                name: "swiftui-cohesion-budget",
                status: valid ? .passed : .failed,
                detail: valid
                    ? "The scaffold contains two cohesive concrete types and no protocol, locator, factory or repository."
                    : "The generated feature violates its admitted cohesive shape."
            )],
            failed: !valid
        )
    }

    private func render(
        intent: TransformationIntent,
        ownership: SourceOwnershipMode,
        name: String,
        title: String,
        action: String,
        label: String
    ) -> String {
        var lines = ManagedSourceSupport.header(
            descriptor: descriptor,
            intent: intent,
            ownership: ownership
        )
        lines += [
            "import Observation",
            "import SwiftUI",
            "",
            "@MainActor",
            "@Observable",
            "public final class \(name)Model {",
            "    public private(set) var isRunning = false",
            "    private let performAction: @Sendable () async -> Void",
            "",
            "    public init(performAction: @escaping @Sendable () async -> Void) {",
            "        self.performAction = performAction",
            "    }",
            "",
            "    public func \(action)() async {",
            "        guard !isRunning else { return }",
            "        isRunning = true",
            "        defer { isRunning = false }",
            "        await performAction()",
            "    }",
            "}",
            "",
            "public struct \(name)View: View {",
            "    @State private var model: \(name)Model",
            "",
            "    public init(model: \(name)Model) {",
            "        _model = State(initialValue: model)",
            "    }",
            "",
            "    public var body: some View {",
            "        VStack {",
            "            Text(\"\(escaped(title))\")",
            "            Button(\"\(escaped(label))\") {",
            "                Task { await model.\(action)() }",
            "            }",
            "            .disabled(model.isRunning)",
            "        }",
            "    }",
            "}",
            "",
        ]
        return lines.joined(separator: "\n")
    }

    private func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
