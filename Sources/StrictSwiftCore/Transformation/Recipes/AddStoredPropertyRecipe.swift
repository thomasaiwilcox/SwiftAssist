import Foundation

struct AddStoredPropertyRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "add-stored-property",
        version: 1,
        title: "Add a stored property",
        summary: "Adds a property with an explicit type/default to an exact nominal and explicitly named representations.",
        transformationClass: .explicitPolicy,
        requiredPlanningCapabilities: [.syntax],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .review,
        supportedSourceRoles: Set(SourceRole.allCases),
        verificationContract: VerificationContractDescriptor(
            changeContract: .additive,
            requiresBuild: true,
            requiresTests: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-environment-constraint
        recipe: add-stored-property@1
        target:
          symbol: Task
        property:
          name: environmentConstraint
          type: EnvironmentConstraint?
          default: nil
          access: public
        representations: [PersistedTask]
        ownership: in-place
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let primary = intent.string("target.symbol") else {
            throw TransformationError.invalidIntent("target.symbol is required")
        }
        guard let name = intent.string("property.name"),
              let type = intent.string("property.type") else {
            throw TransformationError.invalidIntent("property.name and property.type are required")
        }
        guard let defaultValue = intent.string("property.default") else {
            return missingDefaultDraft()
        }
        try SyntaxRecipeSupport.validateIdentifier(name, field: "property.name")
        let access = intent.string("property.access") ?? "internal"
        guard ["private", "fileprivate", "internal", "package", "public"].contains(access) else {
            throw TransformationError.invalidIntent("property.access is invalid")
        }
        let explicitRepresentations = intent.strings("representations")
        let registeredFamily = try RepresentationRegistry.discover(in: snapshot.projectRoot)?
            .family(matching: primary)
        let registeredRepresentations = registeredFamily?.canonical.symbol == primary
            ? registeredFamily?.projections.map(\.symbol)
            : nil
        let representations = explicitRepresentations ?? registeredRepresentations ?? []
        let symbols = [primary] + representations
        guard Set(symbols).count == symbols.count else {
            throw TransformationError.invalidIntent("target and representations must be unique")
        }
        var insertionsByPath: [String: (file: SourceFile, insertions: [(Int, String)], symbols: [String])] = [:]
        var warnings: [String] = []
        if explicitRepresentations == nil, let registeredFamily {
            warnings.append(
                "Representation family '\(registeredFamily.id)' supplied the declared projection set."
            )
        }
        for symbol in symbols {
            let (file, nominal) = try SyntaxRecipeSupport.exactSource(
                symbol: symbol,
                snapshot: snapshot,
                allowedKinds: [.class, .struct, .actor]
            )
            let path = WorkspaceLoader.relativePath(file.url, from: snapshot.projectRoot)
            guard !policy.isProtected(path) else {
                return blockedDraft("Target source '\(path)' is protected by transformation policy.")
            }
            let alreadyExists = file.symbols.contains {
                $0.kind == .variable && $0.name == name &&
                    ($0.qualifiedName == "\(symbol).\(name)" || $0.qualifiedName.hasSuffix(".\(symbol).\(name)"))
            }
            if alreadyExists {
                warnings.append("\(symbol).\(name) already exists and needs no operation.")
                continue
            }
            let accessPrefix = access == "internal" ? "" : "\(access) "
            let insertion = "\n    \(accessPrefix)var \(name): \(type) = \(defaultValue)\n"
            var accumulated = insertionsByPath[path] ?? (file, [], [])
            accumulated.insertions.append((nominal.insertionOffset, insertion))
            accumulated.symbols.append(contentsOf: [symbol, "\(symbol).\(name)"])
            insertionsByPath[path] = accumulated
        }
        let operations = try insertionsByPath.sorted { $0.key < $1.key }.map { path, accumulated in
            var content = accumulated.file.source()
            for (offset, insertion) in accumulated.insertions.sorted(by: { $0.0 > $1.0 }) {
                content = try SyntaxRecipeSupport.inserting(insertion, atUTF8Offset: offset, in: content)
            }
            return TransformationDraftOperation(
                kind: .replace,
                path: path,
                expectedSHA256: accumulated.file.contentSHA256,
                newContent: content,
                affectedSymbols: accumulated.symbols
            )
        }
        return TransformationDraft(
            assessment: .review,
            ownership: .inPlace,
            operations: operations,
            decisions: [],
            approvals: operations.isEmpty ? [] : [
                TransformationApprovalRequirement(
                    id: "stored-property-policy",
                    reason: "The new stored state, migration default, API access and representation list are explicit semantic policy."
                )
            ],
            manualExtensionPoints: [],
            warnings: warnings,
            blockers: [],
            introducedTypes: 0,
            introducedProtocols: 0
        )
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

    private func missingDefaultDraft() -> TransformationDraft {
        TransformationDraft(
            assessment: .decisionsRequired,
            ownership: .inPlace,
            operations: [],
            decisions: [
                TransformationDecisionRequest(
                    id: "existing-value",
                    prompt: "What exact Swift expression initializes the new property for existing construction sites?",
                    allowedValues: ["nil", "explicit Swift expression"],
                    impact: "A default is required to keep supported existing initializers and construction sites mechanically valid."
                )
            ]
        )
    }
}
