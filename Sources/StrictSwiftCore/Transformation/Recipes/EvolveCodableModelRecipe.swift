import Foundation

struct EvolveCodableModelRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "evolve-codable-model",
        version: 1,
        title: "Evolve a Codable model compatibly",
        summary: "Adds one optional same-key property to an exact synthesized-Codable struct, bound to old/new JSON payloads and explicit compatibility tests.",
        transformationClass: .explicitPolicy,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .review,
        supportedSourceRoles: [.production],
        contextApplicability: TransformationContextApplicability(
            subjectKinds: [.struct],
            subjectSourceRoles: [.production],
            requiredInheritedTypesAnyOf: ["Codable", "Decodable"]
        ),
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("target", required: true, fields: [
                .string("symbol", required: true),
            ]),
            .object("property", required: true, fields: [
                .string("access", allowed: ["internal", "package", "public"]),
                .string("codingKey", required: true),
                .string("missingKeyDefault", required: true),
                .string("name", required: true),
                .string("type", required: true),
            ]),
            .strings("compatibilityTests", required: true),
            .string("encodingPolicy", required: true, allowed: ["custom", "synthesized-omit-nil"]),
            .strings("historicalFixtures", required: true),
            .strings("newPayloadFixtures", required: true),
            .string("unknownEnumPolicy", required: true, allowed: ["not-applicable", "reject", "preserve-unknown"]),
            .string("ownership", required: true, allowed: ["in-place"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .migration,
            recipeVerifier: "codable-payload-compatibility",
            requiresBuild: true,
            requiresTests: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-note-evolution
        recipe: evolve-codable-model@1
        target: { symbol: Task }
        property: { name: note, type: String?, codingKey: note, missingKeyDefault: 'nil', access: public }
        encodingPolicy: synthesized-omit-nil
        historicalFixtures: [Tests/Fixtures/task-v1.json]
        newPayloadFixtures: [Tests/Fixtures/task-v2.json]
        compatibilityTests: [Tests/TaskCodableCompatibilityTests.swift]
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
        let request = try request(from: intent)
        if let requiredDecision = boundedPolicyDecision(for: request) {
            return requiredDecision
        }
        if let blocker = try evidenceBlocker(request, snapshot: snapshot) {
            return blockedDraft(blocker)
        }
        let (file, nominal) = try SyntaxRecipeSupport.exactSource(
            symbol: request.symbol,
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
        guard hasEncodingAndDecodingConformance(nominal.inheritedTypeSpellings) else {
            return blockedDraft(
                "'\(request.symbol)' must directly declare Codable, or both Encodable and Decodable, for synthesized compatibility."
            )
        }
        if let customShape = customCodableShape(for: request.symbol, snapshot: snapshot) {
            return decision(id: customShape.id, prompt: customShape.prompt, impact: customShape.impact)
        }
        let existing = snapshot.index.declarations.filter {
            $0.kind == .variable && $0.name == request.name &&
                ($0.qualifiedName == "\(request.symbol).\(request.name)" ||
                    $0.qualifiedName.hasSuffix(".\(request.symbol).\(request.name)"))
        }
        if !existing.isEmpty {
            let satisfied = existing.count == 1 && existing[0].path == path &&
                nominal.directVariableNames.contains(request.name) &&
                canonicalSpelling(existing[0].signature) == canonicalSpelling(request.declaration)
            return TransformationDraft(
                assessment: satisfied ? .automatic : .blocked,
                ownership: .inPlace,
                operations: [],
                warnings: satisfied ? ["The exact compatible optional property is already present."] : [],
                blockers: satisfied ? [] : ["A same-name property exists but is not the exact requested stored declaration."]
            )
        }
        let content = try SyntaxRecipeSupport.inserting(
            "\n    \(request.declaration)\n",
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
                affectedSymbols: [request.symbol, "\(request.symbol).\(request.name)"]
            )],
            approvals: [.init(
                id: "codable-evolution",
                reason: "The nil missing-key behavior, stable key, synthesized encoding policy, old/new payloads, compatibility tests, and unknown-enum policy are explicit."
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
        let request = try request(from: intent)
        let evidenceFailure = try evidenceBlocker(request, snapshot: after)
        let target = try? SyntaxRecipeSupport.exactSource(
            symbol: request.symbol,
            snapshot: after,
            allowedKinds: [.struct]
        )
        let declarationPresent = target.map { target in
            let (file, nominal) = target
            let path = WorkspaceLoader.relativePath(file.url, from: after.projectRoot)
            return hasEncodingAndDecodingConformance(nominal.inheritedTypeSpellings) &&
                customCodableShape(for: request.symbol, snapshot: after) == nil &&
                nominal.directVariableNames.contains(request.name) &&
                after.index.declarations.contains {
                    $0.path == path && $0.kind == .variable && $0.name == request.name &&
                        canonicalSpelling($0.signature) == canonicalSpelling(request.declaration)
                }
        } ?? false
        let passed = evidenceFailure == nil && declarationPresent
        return TransformationRecipeVerification(
            checks: [.init(
                name: "codable-payload-compatibility",
                status: passed ? .passed : .failed,
                detail: passed
                    ? "The exact optional property, old/new JSON payload shapes, and compatibility-test bindings are present."
                    : evidenceFailure ?? "The exact synthesized Codable declaration is absent."
            )],
            failed: !passed
        )
    }

    private struct Request {
        let symbol: String
        let name: String
        let type: String
        let codingKey: String
        let missingKeyDefault: String
        let access: String
        let encodingPolicy: String
        let unknownEnumPolicy: String
        let historicalFixtures: [String]
        let newPayloadFixtures: [String]
        let compatibilityTests: [String]
        let declaration: String

        var payloadFixtures: [String] { historicalFixtures + newPayloadFixtures }
    }

    private struct CustomCodableShape {
        let id: String
        let prompt: String
        let impact: String
    }

    private func boundedPolicyDecision(for request: Request) -> TransformationDraft? {
        if !request.type.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") {
            return decision(
                id: "missing-key-policy",
                prompt: "This bounded recipe admits only optional fields whose synthesized decoder uses decodeIfPresent.",
                impact: "A non-optional field requires explicit defaulting and custom decoder verification."
            )
        }
        if request.codingKey != request.name {
            return decision(
                id: "coding-key-migration",
                prompt: "The v1 recipe requires a same-name stable coding key.",
                impact: "Renamed coding keys require an explicit custom Codable implementation and fixture verifier."
            )
        }
        if request.missingKeyDefault != "nil" {
            return decision(
                id: "missing-key-default",
                prompt: "The v1 recipe supports only an explicit nil default for a missing optional key.",
                impact: "Any other default requires a custom decoder and value-specific compatibility tests."
            )
        }
        if request.encodingPolicy != "synthesized-omit-nil" {
            return decision(
                id: "encoding-policy",
                prompt: "The v1 recipe supports synthesized encoding that omits nil and encodes present values.",
                impact: "Custom encoding policy requires a custom implementation and dedicated verifier."
            )
        }
        if request.unknownEnumPolicy != "not-applicable" {
            return decision(
                id: "unknown-enum-policy",
                prompt: "The v1 recipe cannot implement or verify unknown enum value behavior.",
                impact: "Rejecting or preserving unknown enum values requires a custom decoder and round-trip verifier."
            )
        }
        if request.historicalFixtures.isEmpty {
            return decision(
                id: "historical-payloads",
                prompt: "Provide at least one retained old payload fixture.",
                impact: "Compilation alone cannot prove old payload decoding."
            )
        }
        if request.newPayloadFixtures.isEmpty {
            return decision(
                id: "new-payloads",
                prompt: "Provide at least one payload fixture containing the new key.",
                impact: "A new payload is required to bind present-value decoding and round-trip tests."
            )
        }
        if request.compatibilityTests.isEmpty {
            return decision(
                id: "compatibility-tests",
                prompt: "Name repository tests covering old decode, new encode, and supported-value round trips.",
                impact: "Generic test execution is not evidence that this model and these payloads are covered."
            )
        }
        return nil
    }

    private func request(from intent: TransformationIntent) throws -> Request {
        guard let symbol = intent.string("target.symbol"),
              let name = intent.string("property.name"),
              let type = intent.string("property.type"),
              let codingKey = intent.string("property.codingKey"),
              let missingKeyDefault = intent.string("property.missingKeyDefault"),
              let encodingPolicy = intent.string("encodingPolicy"),
              let unknownEnumPolicy = intent.string("unknownEnumPolicy"),
              let historicalFixtures = intent.strings("historicalFixtures"),
              let newPayloadFixtures = intent.strings("newPayloadFixtures"),
              let compatibilityTests = intent.strings("compatibilityTests") else {
            throw TransformationError.invalidIntent("target, property, payload, policy, and compatibility-test fields are required")
        }
        let access = intent.string("property.access") ?? "internal"
        guard ["internal", "package", "public"].contains(access) else {
            throw TransformationError.invalidIntent("property.access is invalid")
        }
        guard Set(historicalFixtures).count == historicalFixtures.count,
              Set(newPayloadFixtures).count == newPayloadFixtures.count,
              Set(compatibilityTests).count == compatibilityTests.count,
              Set(historicalFixtures).isDisjoint(with: newPayloadFixtures) else {
            throw TransformationError.invalidIntent("payload fixtures and compatibility tests must be unique")
        }
        let declaration = try SyntaxRecipeSupport.storedPropertyDeclaration(
            name: name,
            type: type,
            defaultValue: nil,
            access: access
        )
        return Request(
            symbol: symbol,
            name: name,
            type: type,
            codingKey: codingKey,
            missingKeyDefault: missingKeyDefault,
            access: access,
            encodingPolicy: encodingPolicy,
            unknownEnumPolicy: unknownEnumPolicy,
            historicalFixtures: historicalFixtures,
            newPayloadFixtures: newPayloadFixtures,
            compatibilityTests: compatibilityTests,
            declaration: declaration
        )
    }

    private func evidenceBlocker(_ request: Request, snapshot: WorkspaceSnapshot) throws -> String? {
        for fixture in request.historicalFixtures {
            guard let object = try JSONPayload.object(at: fixture, projectRoot: snapshot.projectRoot) else {
                return "Historical payload fixture '\(fixture)' must be an existing regular JSON object."
            }
            guard object[request.codingKey] == nil else {
                return "Historical payload fixture '\(fixture)' already contains new key '\(request.codingKey)'."
            }
        }
        for fixture in request.newPayloadFixtures {
            guard let object = try JSONPayload.object(at: fixture, projectRoot: snapshot.projectRoot) else {
                return "New payload fixture '\(fixture)' must be an existing regular JSON object."
            }
            guard let value = object[request.codingKey], !(value is NSNull) else {
                return "New payload fixture '\(fixture)' must contain a non-null '\(request.codingKey)' value."
            }
        }
        return try compatibilityTestBlocker(request, snapshot: snapshot)
    }

    private func compatibilityTestBlocker(
        _ request: Request,
        snapshot: WorkspaceSnapshot
    ) throws -> String? {
        let sourceByPath = Dictionary(uniqueKeysWithValues: snapshot.sourceFiles.map {
            (WorkspaceLoader.relativePath($0.url, from: snapshot.projectRoot), $0)
        })
        var sources: [String] = []
        for path in request.compatibilityTests {
            try TransformationPathValidator.validate(path)
            guard let sourceFile = sourceByPath[path], sourceFile.sourceRole == .test else {
                return "Compatibility test '\(path)' is not an indexed test source."
            }
            sources.append(sourceFile.source())
        }
        let testPaths = Set(request.compatibilityTests)
        let hasExecutableTest = snapshot.index.declarations.contains {
            testPaths.contains($0.path) && $0.kind == .function &&
                ($0.name.hasPrefix("test") || $0.attributes.contains("Test"))
        }
        guard hasExecutableTest else {
            return "Compatibility test sources must declare at least one XCTest or Swift Testing test."
        }
        let evidence = sources.joined(separator: "\n")
        guard evidence.contains("JSONDecoder"), evidence.contains("JSONEncoder"),
              evidence.contains("\(request.symbol).self"),
              evidence.contains("\"\(request.codingKey)\"") else {
            return "Compatibility tests must bind JSON decode, encode, target type, and new property evidence."
        }
        let fixtureNames = request.payloadFixtures.map {
            URL(fileURLWithPath: $0).lastPathComponent
        }
        guard Set(fixtureNames).count == fixtureNames.count,
              fixtureNames.allSatisfy(evidence.contains) else {
            return "Compatibility tests must reference every old and new payload fixture unambiguously."
        }
        return nil
    }

    private func customCodableShape(
        for symbol: String,
        snapshot: WorkspaceSnapshot
    ) -> CustomCodableShape? {
        let declarations = snapshot.index.declarations.filter {
            $0.qualifiedName == "\(symbol).\($0.name)" ||
                $0.qualifiedName.hasSuffix(".\(symbol).\($0.name)")
        }
        if declarations.contains(where: { $0.kind == .enum && $0.name == "CodingKeys" }) {
            return CustomCodableShape(
                id: "coding-keys",
                prompt: "The target declares CodingKeys; v1 will not guess how to evolve it.",
                impact: "The key list and synthesized conformance must be evolved together under an explicit recipe."
            )
        }
        if declarations.contains(where: {
            $0.kind == .initializer && $0.argumentLabels.first == "from"
        }) || declarations.contains(where: {
            $0.kind == .function && $0.name == "encode" && $0.argumentLabels.first == "to"
        }) {
            return CustomCodableShape(
                id: "custom-codable",
                prompt: "The target has a custom Codable implementation; v1 will not modify it.",
                impact: "Custom decode/encode control flow requires a semantic migration and dedicated verifier."
            )
        }
        return nil
    }

    private func hasEncodingAndDecodingConformance(_ inheritedTypes: [String]) -> Bool {
        let names = Set(inheritedTypes.map { $0.split(separator: ".").last.map(String.init) ?? $0 })
        return names.contains("Codable") ||
            (names.contains("Encodable") && names.contains("Decodable"))
    }

    private func canonicalSpelling(_ source: String) -> String {
        source.filter { !$0.isWhitespace }
    }

    private func blockedDraft(_ reason: String) -> TransformationDraft {
        TransformationDraft(
            assessment: .blocked,
            ownership: .inPlace,
            operations: [],
            blockers: [reason]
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

private enum JSONPayload {
    static func object(at path: String, projectRoot: URL) throws -> [String: Any]? {
        guard path.hasSuffix(".json") else { return nil }
        let url = try AtomicWorkspaceTransaction.containedURL(
            path,
            root: projectRoot,
            allowMissing: false
        )
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let data = try? BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
              ),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }
}
