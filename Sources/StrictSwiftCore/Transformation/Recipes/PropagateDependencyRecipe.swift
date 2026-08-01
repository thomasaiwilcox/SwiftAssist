import Foundation

struct PropagateDependencyRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "propagate-dependency",
        version: 1,
        title: "Propagate a dependency through declared roots",
        summary: "Applies exact, uniquely anchored dependency insertions at explicitly declared composition and forwarding sites.",
        transformationClass: .explicitPolicy,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .review,
        supportedSourceRoles: [.production, .test],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("dependency", required: true, fields: [
                .string("name", required: true),
                .string("type", required: true),
            ]),
            .object("providers", required: true, fields: [
                .string("live", required: true),
                .string("preview", required: true),
                .string("test", required: true),
            ]),
            .objects("sites", required: true, fields: [
                .string("anchor", required: true),
                .string("path", required: true),
                .string("role", required: true, allowed: ["owner", "live", "test", "preview"]),
                .string("symbol", required: true),
            ]),
            .string("ownership", required: true, allowed: ["in-place"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .refactor,
            recipeVerifier: "dependency-propagation-sites",
            requiresBuild: true,
            requiresTests: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: weather-service-propagation
        recipe: propagate-dependency@1
        dependency: { name: weatherService, type: WeatherService }
        providers: { live: LiveWeatherService, test: StubWeatherService, preview: PreviewWeatherService }
        sites:
          - { path: Sources/App/AppDependencies.swift, symbol: AppDependencies.weatherService, role: owner, anchor: "    // swiftassist:dependencies" }
        ownership: in-place
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let name = intent.string("dependency.name"),
              let type = intent.string("dependency.type") else {
            throw TransformationError.invalidIntent("dependency.name and dependency.type are required")
        }
        try SyntaxRecipeSupport.validateIdentifier(name, field: "dependency.name")
        try SyntaxRecipeSupport.validateIdentifier(type, field: "dependency.type")
        let providerNames = ["live", "test", "preview"].compactMap { intent.string("providers.\($0)") }
        guard providerNames.count == 3 else {
            throw TransformationError.invalidIntent("live, test and preview providers are required")
        }
        for provider in providerNames {
            try SyntaxRecipeSupport.validateIdentifier(provider, field: "providers")
        }
        let sites = try renderedSites(intent: intent, dependencyName: name, dependencyType: type)
        guard Set(sites.map(\.role)) == Set(["owner", "live", "test", "preview"]) else {
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: .inPlace,
                operations: [],
                decisions: [.init(
                    id: "composition-sites",
                    prompt: "Declare the owner plus live, test and preview propagation sites.",
                    allowedValues: ["exactly one owner, live, test and preview role"],
                    impact: "Partial dependency propagation would leave composition roots inconsistent."
                )]
            )
        }
        let operations = try BoundedSourceEditSupport.plan(
            insertions: sites.map(\.insertion),
            snapshot: snapshot,
            policy: policy
        )
        return TransformationDraft(
            assessment: operations.isEmpty ? .automatic : .review,
            ownership: .inPlace,
            operations: operations,
            approvals: operations.isEmpty ? [] : [
                .init(
                    id: "dependency-propagation",
                    reason: "The dependency owner, providers, and every forwarding site are explicit semantic policy."
                )
            ],
            warnings: ["SwiftAssist does not infer or introduce a dependency-injection architecture."]
        )
    }

    func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification {
        try BoundedSourceEditSupport.verify(
            insertions: try renderedSites(
                intent: intent,
                dependencyName: intent.string("dependency.name") ?? "",
                dependencyType: intent.string("dependency.type") ?? ""
            ).map(\.insertion),
            projectRoot: projectRoot,
            checkName: "dependency-propagation-sites"
        )
    }

    private struct RenderedSite {
        let role: String
        let insertion: BoundedSourceInsertion
    }

    private func renderedSites(
        intent: TransformationIntent,
        dependencyName: String,
        dependencyType: String
    ) throws -> [RenderedSite] {
        guard let entries = intent.value("sites")?.array else {
            throw TransformationError.invalidIntent("sites are required")
        }
        let providers = [
            "live": intent.string("providers.live") ?? "",
            "test": intent.string("providers.test") ?? "",
            "preview": intent.string("providers.preview") ?? "",
        ]
        let sites = try entries.enumerated().map { index, value -> RenderedSite in
            guard let object = value.object,
                  let path = object["path"]?.string,
                  let anchor = object["anchor"]?.string,
                  let symbol = object["symbol"]?.string,
                  let role = object["role"]?.string else {
                throw TransformationError.invalidIntent("sites[\(index)] is incomplete")
            }
            let insertion: String
            if role == "owner" {
                guard let liveProvider = providers["live"] else {
                    throw TransformationError.invalidIntent("providers.live is required")
                }
                insertion = "\n    public let \(dependencyName): any \(dependencyType) = \(liveProvider)()"
            } else {
                guard let provider = providers[role] else {
                    throw TransformationError.invalidIntent("provider for site role '\(role)' is required")
                }
                insertion = "\n    _ = \(provider)()"
            }
            return RenderedSite(
                role: role,
                insertion: .init(path: path, anchor: anchor, insertion: insertion, affectedSymbol: symbol)
            )
        }
        guard Set(sites.map(\.role)).count == sites.count else {
            throw TransformationError.invalidIntent("dependency site roles must be unique")
        }
        return sites
    }
}
