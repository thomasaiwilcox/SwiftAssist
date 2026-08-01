import Foundation

struct EvolveCodableModelRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "evolve-codable-model",
        version: 1,
        title: "Evolve a Codable model compatibly",
        summary: "Adds one optional same-key property to an exact Codable struct, bound to historical payload fixtures and repository tests.",
        transformationClass: .explicitPolicy,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .review,
        supportedSourceRoles: [.production],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("target", required: true, fields: [
                .string("symbol", required: true),
            ]),
            .object("property", required: true, fields: [
                .string("access", allowed: ["internal", "package", "public"]),
                .string("codingKey", required: true),
                .string("name", required: true),
                .string("type", required: true),
            ]),
            .strings("historicalFixtures", required: true),
            .string("unknownEnumPolicy", required: true, allowed: ["not-applicable", "reject", "preserve-unknown"]),
            .string("ownership", required: true, allowed: ["in-place"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .migration,
            recipeVerifier: "codable-historical-fixtures",
            requiresBuild: true,
            requiresTests: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-note-evolution
        recipe: evolve-codable-model@1
        target: { symbol: Task }
        property: { name: note, type: String?, codingKey: note, access: public }
        historicalFixtures: [Tests/Fixtures/task-v1.json]
        unknownEnumPolicy: not-applicable
        ownership: in-place
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let symbol = intent.string("target.symbol"),
              let name = intent.string("property.name"),
              let type = intent.string("property.type"),
              let codingKey = intent.string("property.codingKey") else {
            throw TransformationError.invalidIntent("target and property fields are required")
        }
        try SyntaxRecipeSupport.validateIdentifier(name, field: "property.name")
        guard type.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") else {
            return decision(
                id: "missing-key-policy",
                prompt: "This bounded recipe admits only optional fields whose synthesized decoder uses decodeIfPresent.",
                impact: "A non-optional field requires explicit defaulting and custom decoder verification."
            )
        }
        guard codingKey == name else {
            return decision(
                id: "coding-key-migration",
                prompt: "The v1 recipe requires a same-name stable coding key.",
                impact: "Renamed coding keys require an explicit custom Codable implementation and fixture verifier."
            )
        }
        let fixtures = intent.strings("historicalFixtures") ?? []
        guard !fixtures.isEmpty else {
            return decision(
                id: "historical-payloads",
                prompt: "Provide at least one retained old payload fixture.",
                impact: "Compilation alone cannot prove old payload decoding."
            )
        }
        for fixture in fixtures {
            try TransformationPathValidator.validate(fixture)
            guard FileManager.default.fileExists(atPath: snapshot.projectRoot.appendingPathComponent(fixture).path) else {
                return TransformationDraft(
                    assessment: .blocked,
                    ownership: .inPlace,
                    operations: [],
                    blockers: ["Historical payload fixture '\(fixture)' does not exist."]
                )
            }
        }
        let (file, nominal) = try SyntaxRecipeSupport.exactSource(
            symbol: symbol,
            snapshot: snapshot,
            allowedKinds: [.struct]
        )
        let path = WorkspaceLoader.relativePath(file.url, from: snapshot.projectRoot)
        guard !policy.isProtected(path) else {
            return TransformationDraft(
                assessment: .protected,
                ownership: .inPlace,
                operations: [],
                blockers: ["Target '\(path)' is protected."]
            )
        }
        guard file.source().contains("\(symbol): Codable") ||
                file.source().contains("\(symbol): Decodable") else {
            return TransformationDraft(
                assessment: .blocked,
                ownership: .inPlace,
                operations: [],
                blockers: ["'\(symbol)' is not a directly declared Codable or Decodable struct in the selected source."]
            )
        }
        let existing = snapshot.index.declarations.filter {
            $0.path == path && $0.kind == .variable && $0.name == name &&
                $0.qualifiedName.hasSuffix("\(symbol).\(name)")
        }
        if !existing.isEmpty {
            let satisfied = existing.count == 1 && existing[0].returnTypeSpelling == type
            return TransformationDraft(
                assessment: satisfied ? .automatic : .blocked,
                ownership: .inPlace,
                operations: [],
                warnings: satisfied ? ["The compatible optional property is already present."] : [],
                blockers: satisfied ? [] : ["A same-name property exists with an incompatible type."]
            )
        }
        let access = intent.string("property.access") ?? "internal"
        let prefix = access == "internal" ? "" : "\(access) "
        let insertion = "\n    \(prefix)var \(name): \(type)\n"
        let content = try SyntaxRecipeSupport.inserting(
            insertion,
            atUTF8Offset: nominal.insertionOffset,
            in: file.source()
        )
        return TransformationDraft(
            assessment: .review,
            ownership: .inPlace,
            operations: [.init(
                kind: .replace,
                path: path,
                expectedSHA256: file.contentSHA256,
                newContent: content,
                affectedSymbols: [symbol, "\(symbol).\(name)"]
            )],
            approvals: [.init(
                id: "codable-evolution",
                reason: "The optional missing-key behavior, stable key, unknown-enum policy and historical fixtures are explicit."
            )]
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
        let symbol = intent.string("target.symbol") ?? ""
        let name = intent.string("property.name") ?? ""
        let declarationPresent = after.index.declarations.contains {
            $0.kind == .variable && $0.name == name && $0.qualifiedName.hasSuffix("\(symbol).\(name)")
        }
        let passed = missing.isEmpty && !fixtures.isEmpty && declarationPresent
        return TransformationRecipeVerification(
            checks: [.init(
                name: "codable-historical-fixtures",
                status: passed ? .passed : .failed,
                detail: passed
                    ? "The optional property and retained historical fixtures are present; post-tests exercise compatibility."
                    : "Codable declaration or historical fixture evidence is incomplete."
            )],
            failed: !passed
        )
    }

    private func decision(id: String, prompt: String, impact: String) -> TransformationDraft {
        TransformationDraft(
            assessment: .decisionsRequired,
            ownership: .inPlace,
            operations: [],
            decisions: [.init(id: id, prompt: prompt, allowedValues: ["supply explicit compatible policy"], impact: impact)]
        )
    }
}
