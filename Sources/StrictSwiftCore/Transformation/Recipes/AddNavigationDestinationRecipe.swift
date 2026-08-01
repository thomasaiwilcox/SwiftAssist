import Foundation

struct AddNavigationDestinationRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "add-navigation-destination",
        version: 1,
        title: "Add a typed navigation destination",
        summary: "Propagates one explicit destination through uniquely anchored route, parser, router and platform presentation sites.",
        transformationClass: .explicitPolicy,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .review,
        supportedSourceRoles: [.production, .test],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("route", required: true, fields: [
                .string("name", required: true),
                .string("payload", required: true),
                .string("presentationTitle", required: true),
                .string("urlPattern", required: true),
            ]),
            .string("restoration", required: true, allowed: ["restorable", "ephemeral"]),
            .strings("platforms", required: true),
            .objects("sites", required: true, fields: [
                .string("anchor", required: true),
                .string("path", required: true),
                .string("role", required: true, allowed: ["route", "parser", "presentation"]),
                .string("symbol", required: true),
            ]),
            .string("ownership", required: true, allowed: ["in-place"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .additive,
            recipeVerifier: "navigation-propagation-sites",
            requiresBuild: true,
            requiresTests: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-review-route
        recipe: add-navigation-destination@1
        route: { name: taskReview, payload: Int, urlPattern: /tasks/:id/review, presentationTitle: Task }
        restoration: restorable
        platforms: [iPhone, Mac]
        sites:
          - { path: Sources/App/Route.swift, symbol: Route.taskReview, role: route, anchor: "    // swiftassist:routes" }
        ownership: in-place
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let route = intent.string("route.name"),
              let payload = intent.string("route.payload"),
              let pattern = intent.string("route.urlPattern"),
              let presentationTitle = intent.string("route.presentationTitle") else {
            throw TransformationError.invalidIntent("route.name and route.urlPattern are required")
        }
        try SyntaxRecipeSupport.validateIdentifier(route, field: "route.name")
        guard payload == "Int" else {
            throw TransformationError.invalidIntent("add-navigation-destination@1 supports an Int payload only")
        }
        let platforms = Set(intent.strings("platforms") ?? [])
        guard platforms == Set(["iPhone", "Mac"]) else {
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: .inPlace,
                operations: [],
                decisions: [.init(
                    id: "platform-presentation",
                    prompt: "Name both iPhone and Mac presentation sites for this route.",
                    allowedValues: ["iPhone and Mac"],
                    impact: "A route is incomplete until every supported platform has an explicit presentation site."
                )]
            )
        }
        let sites = try renderedSites(
            intent: intent,
            route: route,
            pattern: pattern,
            presentationTitle: presentationTitle
        )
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
                .init(id: "navigation-propagation", reason: "Route identity, URL shape, restoration and platform presentation are explicit.")
            ]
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
                route: intent.string("route.name") ?? "",
                pattern: intent.string("route.urlPattern") ?? "",
                presentationTitle: intent.string("route.presentationTitle") ?? ""
            ).map(\.insertion),
            projectRoot: projectRoot,
            checkName: "navigation-propagation-sites"
        )
    }

    private struct RenderedSite {
        let role: String
        let insertion: BoundedSourceInsertion
    }

    private func renderedSites(
        intent: TransformationIntent,
        route: String,
        pattern: String,
        presentationTitle: String
    ) throws -> [RenderedSite] {
        let components = pattern.split(separator: "/").map(String.init)
        guard pattern.hasPrefix("/"), components.count == 3,
              components[1].hasPrefix(":"), components[1].count > 1,
              components[0].range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil,
              components[2].range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil else {
            throw TransformationError.invalidIntent(
                "route.urlPattern must have the bounded form /static/:integer/static"
            )
        }
        let valueName = String(components[1].dropFirst())
        try SyntaxRecipeSupport.validateIdentifier(valueName, field: "route.urlPattern placeholder")
        guard let entries = intent.value("sites")?.array else {
            throw TransformationError.invalidIntent("sites are required")
        }
        let sites = try entries.enumerated().map { index, value -> RenderedSite in
            guard let object = value.object,
                  let path = object["path"]?.string,
                  let anchor = object["anchor"]?.string,
                  let symbol = object["symbol"]?.string,
                  let role = object["role"]?.string else {
                throw TransformationError.invalidIntent("sites[\(index)] is incomplete")
            }
            let insertion: String
            switch role {
            case "route":
                insertion = "\n    case \(route)(Int)"
            case "parser":
                insertion = "\n    let components = path.split(separator: \"/\")\n    if components.count == 3, components[0] == \"\(components[0])\", let \(valueName) = Int(components[1]), components[2] == \"\(components[2])\" { return .\(route)(\(valueName)) }"
            case "presentation":
                let escaped = presentationTitle.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                insertion = "\n    case .\(route)(let value): return \"\(escaped) \\(value)\""
            default:
                throw TransformationError.invalidIntent("unsupported navigation site role '\(role)'")
            }
            return RenderedSite(
                role: role,
                insertion: .init(path: path, anchor: anchor, insertion: insertion, affectedSymbol: symbol)
            )
        }
        guard Set(sites.map(\.role)) == Set(["route", "parser", "presentation"]),
              sites.count == 3 else {
            throw TransformationError.invalidIntent("navigation sites require unique route, parser and presentation roles")
        }
        return sites
    }
}
