import Foundation

struct ScaffoldDeclarativeRecipeRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "scaffold-declarative-recipe",
        version: 1,
        title: "Scaffold a repository-owned declarative recipe",
        summary: "Creates an explicitly incomplete declarative recipe and acceptance bundle; it grants no recipe authority until reviewed, tested, signed, admitted, and published.",
        transformationClass: .explicitPolicy,
        requiredPlanningCapabilities: [.syntax],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .review,
        supportedSourceRoles: [.production],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .string("candidateAssessmentSHA256", required: true),
            .string("candidateApprovalSHA256", required: true),
            .object("candidate", required: true, fields: [
                .string("id", required: true),
                TransformationIntentField("version", kind: .integer, required: true),
                .string("title", required: true),
                .string("summary", required: true),
                .string("transformationClass", required: true, allowed: [
                    "T0-equivalent", "T1-explicit-policy", "T2-constrained-synthesis",
                ]),
            ]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .additive,
            recipeVerifier: "declarative-recipe-scaffold",
            requiresParse: true,
            requiresBuild: true,
            requiresTests: false,
            requiresIdempotence: true
        ),
        architectureBudgets: ArchitectureBudgets(
            maximumFilesCreated: 4,
            maximumTypesIntroduced: 0,
            maximumProtocolsIntroduced: 0,
            maximumGeneratedLines: 400,
            maximumGeneratedBytes: 32_000,
            maximumPublicAPIGrowth: 0
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: scaffold-selection-command
        recipe: scaffold-declarative-recipe@1
        candidateAssessmentSHA256: <64 lowercase hex characters>
        candidateApprovalSHA256: <SHA-256 of signed reviewer approval JSON>
        candidate:
          id: northstar-selection-command
          version: 1
          title: Northstar selection command
          summary: Adds the exact reviewed command surfaces.
          transformationClass: T1-explicit-policy
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let assessment = intent.string("candidateAssessmentSHA256"),
              SHA256Digest.isCanonicalHexDigest(assessment),
              let approval = intent.string("candidateApprovalSHA256"),
              SHA256Digest.isCanonicalHexDigest(approval),
              let id = intent.string("candidate.id"),
              id.range(of: "^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$", options: .regularExpression) != nil,
              case .integer(let version)? = intent.value("candidate.version"), version > 0,
              let title = intent.string("candidate.title"), !title.isEmpty,
              let summary = intent.string("candidate.summary"), !summary.isEmpty,
              let classValue = intent.string("candidate.transformationClass"),
              let transformationClass = TransformationClass(rawValue: classValue) else {
            throw TransformationError.invalidIntent(
                "candidate assessment, portable recipe identity, positive version, title, summary and non-T3 class are required"
            )
        }
        do {
            try validateCandidateApproval(
                assessmentSHA256: assessment,
                approvalSHA256: approval,
                projectRoot: snapshot.projectRoot
            )
        } catch {
            let summary = "A current signed reviewer approval for candidate assessment \(assessment) is required: \(error.localizedDescription)"
            return TransformationDraft(
                assessment: .decisionsRequired,
                ownership: .inPlace,
                operations: [],
                decisions: [.init(
                    id: "signed-candidate-approval",
                    prompt: "Provide the content SHA-256 of a valid signed candidate approval stored beneath .swiftassist/opportunities/approvals.",
                    allowedValues: ["provide-valid-approval"],
                    impact: "No recipe package is scaffolded until the exact candidate design has reviewer approval."
                )],
                gaps: [.init(
                    id: "gap-signed-candidate-approval",
                    category: .missingRepositoryDeclaration,
                    source: .policy,
                    summary: summary,
                    potentiallyRecipeAddressable: false,
                    supported: ["candidate-assessment-hash-binding"],
                    unsupported: ["unsigned-or-stale-candidate-design"],
                    missingEvidence: ["signed-candidate-approval"],
                    recommendedAction: .provideDecision
                )]
            )
        }
        let root = ".swiftassist/recipes/packages/\(id)@\(version)"
        let outputs = try renderedOutputs(
            root: root,
            assessment: assessment,
            id: id,
            version: version,
            title: title,
            summary: summary,
            transformationClass: transformationClass
        )
        let sources = Dictionary(uniqueKeysWithValues: snapshot.sources.map { ($0.path, $0.sha256) })
        var operations: [TransformationDraftOperation] = []
        var blockers: [String] = []
        for output in outputs {
            let url = snapshot.projectRoot.appendingPathComponent(output.key)
            if FileManager.default.fileExists(atPath: url.path) {
                let data = try Data(contentsOf: url)
                if SHA256Digest.hexDigest(data) != SHA256Digest.hexDigest(output.value) {
                    blockers.append("Scaffold target '\(output.key)' already exists with different content.")
                }
            } else if sources[output.key] == nil {
                operations.append(.init(kind: .create, path: output.key, newContent: output.value))
            }
        }
        return TransformationDraft(
            assessment: blockers.isEmpty ? .review : .blocked,
            ownership: .inPlace,
            operations: operations,
            approvals: blockers.isEmpty ? [.init(
                id: "approved-candidate-assessment",
                reason: "The scaffold is bound to candidate assessment SHA-256 \(assessment); this approval creates only an incomplete, non-authoritative package."
            )] : [],
            blockers: blockers,
            gaps: blockers.map { blocker in
                TransformationGap(
                    id: "gap-\(SHA256Digest.hexDigest(blocker).prefix(24))",
                    category: .protectedSource,
                    source: .recipe,
                    summary: blocker,
                    potentiallyRecipeAddressable: false,
                    recommendedAction: .none
                )
            }
        )
    }

    func verify(
        intent: TransformationIntent,
        plan: TransformationPlan,
        before: WorkspaceSnapshot,
        after: WorkspaceSnapshot,
        projectRoot: URL
    ) throws -> TransformationRecipeVerification {
        guard let id = intent.string("candidate.id"),
              case .integer(let version)? = intent.value("candidate.version"),
              let assessment = intent.string("candidateAssessmentSHA256"),
              let title = intent.string("candidate.title"),
              let summary = intent.string("candidate.summary"),
              let classValue = intent.string("candidate.transformationClass"),
              let transformationClass = TransformationClass(rawValue: classValue) else {
            return TransformationRecipeVerification(
                checks: [.init(name: "declarative-recipe-scaffold", status: .failed, detail: "Intent cannot be rendered during verification.")],
                failed: true
            )
        }
        let root = ".swiftassist/recipes/packages/\(id)@\(version)"
        let outputs = try renderedOutputs(
            root: root,
            assessment: assessment,
            id: id,
            version: version,
            title: title,
            summary: summary,
            transformationClass: transformationClass
        )
        let matches = try outputs.allSatisfy { path, expected in
            let actual = try String(contentsOf: projectRoot.appendingPathComponent(path), encoding: .utf8)
            return actual == expected
        }
        return TransformationRecipeVerification(
            checks: [.init(
                name: "declarative-recipe-scaffold",
                status: matches ? .passed : .failed,
                detail: matches
                    ? "The incomplete package and acceptance skeleton exactly match the approved scaffold."
                    : "The scaffold differs from its deterministic output."
            )],
            failed: !matches
        )
    }

    private func renderedOutputs(
        root: String,
        assessment: String,
        id: String,
        version: Int,
        title: String,
        summary: String,
        transformationClass: TransformationClass
    ) throws -> [String: String] {
        let externalDescriptor = TransformationDescriptor(
            id: id,
            version: version,
            title: title,
            summary: summary,
            transformationClass: transformationClass,
            requiredPlanningCapabilities: [.syntax, .projectGraph],
            supportedOwnershipModes: [.inPlace],
            defaultAssessment: .review,
            supportedSourceRoles: [.production, .test],
            intentSchema: TransformationIntentSchemaDescriptor(fields: []),
            verificationContract: VerificationContractDescriptor(
                changeContract: .additive,
                recipeVerifier: "external-declarative-output",
                requiresParse: true,
                requiresBuild: true,
                requiresTests: true,
                requiresIdempotence: true
            ),
            intentExample: "# Replace with a strict schema-1 transformation intent before admission."
        )
        let manifest = DeclarativeRecipeManifest(
            incomplete: true,
            candidateAssessmentSHA256: assessment,
            descriptor: externalDescriptor,
            operations: [
                .init(
                    kind: .create,
                    pathTemplate: "Sources/{{TYPE}}.swift",
                    contentTemplate: "// Replace with a bounded reviewed template.\\n",
                    bindings: [.init(token: "TYPE", intentPath: "type", encoding: .pathComponent)]
                ),
            ],
            introducedTypes: 0,
            introducedProtocols: 0
        )
        let scenarios = DeclarativeRecipeScenarioSet(recipe: "\(id)@\(version)", cases: [])
        let manifestText = String(decoding: try prettyJSON(manifest), as: UTF8.self) + "\n"
        let scenariosText = String(decoding: try prettyJSON(scenarios), as: UTF8.self) + "\n"
        let readme = """
        # \(title)

        This package was scaffolded from candidate assessment `\(assessment)`.

        It is intentionally incomplete and has no executable authority. Complete `recipe.json`, add at least
        one success and one refusal fixture, run `swiftassist recipes validate`, obtain reviewer approval,
        admit it, then publish a signed registry version.
        """ + "\n"
        let checklist = """
        # Admission checklist

        - [ ] Remove `incomplete` only after the template and strict intent schema are complete.
        - [ ] Constrain every interpolation with `swift-identifier`, `swift-string-literal`, `path-component`, or schema-backed `allowed-value` encoding.
        - [ ] Add success, refusal, collision/protected-path, and idempotence coverage.
        - [ ] Prove build, tests, exact verifier output, declared diff, and changed-code analysis.
        - [ ] Bind reviewer approval and maintainer admission to exact hashes.
        """ + "\n"
        return [
            "\(root)/recipe.json": manifestText,
            "\(root)/Scenarios/scenario-set.json": scenariosText,
            "\(root)/README.md": readme,
            "\(root)/AUTHORING-CHECKLIST.md": checklist,
        ]
    }

    private func validateCandidateApproval(
        assessmentSHA256: String,
        approvalSHA256: String,
        projectRoot: URL
    ) throws {
        let directory = projectRoot.appendingPathComponent(
            ".swiftassist/opportunities/approvals", isDirectory: true
        )
        let values = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard let url = try values.first(where: { candidate in
            let resource = try candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard resource.isRegularFile == true, resource.isSymbolicLink != true else { return false }
            return SHA256Digest.hexDigest(try Data(contentsOf: candidate)) == approvalSHA256
        }) else {
            throw RecipeTrustError.invalidDocument("approval artifact is absent or its bytes changed")
        }
        let (policy, _, _) = try RecipeTrustPolicy.discover(in: projectRoot)
        let (document, data): (RecipeCandidateApproval, Data) = try TrustedJSON.load(from: url)
        guard SHA256Digest.hexDigest(data) == approvalSHA256,
              document.payload.candidateAssessmentSHA256 == assessmentSHA256 else {
            throw RecipeTrustError.invalidDocument("approval does not bind the requested assessment")
        }
        try document.validate(policy: policy)
    }

    private func prettyJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
}
