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
        contextApplicability: TransformationContextApplicability(
            subjectKinds: [.class, .struct, .actor]
        ),
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("target", required: true, fields: [
                .string("symbol", required: true),
            ]),
            .object("property", required: true, fields: [
                .string("access", allowed: ["private", "fileprivate", "internal", "package", "public"]),
                .string("default"),
                .string("name", required: true),
                .string("type", required: true),
            ]),
            .strings("representations"),
            .string("ownership", required: true, allowed: ["in-place"]),
        ]),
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
        let request = try storedPropertyRequest(from: intent)
        guard let defaultValue = request.defaultValue else {
            return missingDefaultDraft()
        }
        let declaration = try SyntaxRecipeSupport.storedPropertyDeclaration(
            name: request.name,
            type: request.type,
            defaultValue: defaultValue,
            access: request.access
        )
        let symbols: [String]
        let registryWarning: String?
        switch try resolveTargets(request, projectRoot: snapshot.projectRoot) {
        case .ready(let resolvedSymbols, let warning):
            symbols = resolvedSymbols
            registryWarning = warning
        case .blocked(let reason):
            return conflictDraft(reason)
        }

        var editsByPath: [String: PendingFileEdit] = [:]
        var warnings = registryWarning.map { [$0] } ?? []
        for symbol in symbols {
            switch try outcome(
                for: symbol,
                request: request,
                defaultValue: defaultValue,
                declaration: declaration,
                snapshot: snapshot,
                policy: policy
            ) {
            case .insert(let insertion):
                var edit = editsByPath[insertion.path] ?? PendingFileEdit(file: insertion.file)
                edit.insertions.append((insertion.offset, insertion.source))
                edit.affectedSymbols.append(contentsOf: insertion.affectedSymbols)
                editsByPath[insertion.path] = edit
            case .satisfied(let warning):
                warnings.append(warning)
            case .blocked(let reason):
                return conflictDraft(reason)
            case .protected(let reason):
                return blockedDraft(reason)
            }
        }

        let operations = try operations(from: editsByPath)
        if operations.isEmpty {
            return TransformationDraft(
                assessment: .automatic,
                ownership: .inPlace,
                operations: [],
                warnings: warnings,
                introducedTypes: 0,
                introducedProtocols: 0
            )
        }
        return TransformationDraft(
            assessment: .review,
            ownership: .inPlace,
            operations: operations,
            decisions: [],
            approvals: [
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

    private struct StoredPropertyRequest {
        let primary: String
        let name: String
        let type: String
        let defaultValue: String?
        let access: String
        let explicitRepresentations: [String]?
    }

    private struct PendingFileEdit {
        let file: SourceFile
        var insertions: [(Int, String)] = []
        var affectedSymbols: [String] = []
    }

    private struct PendingInsertion {
        let path: String
        let file: SourceFile
        let offset: Int
        let source: String
        let affectedSymbols: [String]
    }

    private enum TargetResolution {
        case ready(symbols: [String], registryWarning: String?)
        case blocked(String)
    }

    private enum TargetOutcome {
        case insert(PendingInsertion)
        case satisfied(String)
        case blocked(String)
        case protected(String)
    }

    private func storedPropertyRequest(from intent: TransformationIntent) throws -> StoredPropertyRequest {
        guard let primary = intent.string("target.symbol") else {
            throw TransformationError.invalidIntent("target.symbol is required")
        }
        guard let name = intent.string("property.name"),
              let type = intent.string("property.type") else {
            throw TransformationError.invalidIntent("property.name and property.type are required")
        }
        try SyntaxRecipeSupport.validateIdentifier(name, field: "property.name")
        let access = intent.string("property.access") ?? "internal"
        guard ["private", "fileprivate", "internal", "package", "public"].contains(access) else {
            throw TransformationError.invalidIntent("property.access is invalid")
        }
        return StoredPropertyRequest(
            primary: primary,
            name: name,
            type: type,
            defaultValue: intent.string("property.default"),
            access: access,
            explicitRepresentations: intent.strings("representations")
        )
    }

    private func resolveTargets(
        _ request: StoredPropertyRequest,
        projectRoot: URL
    ) throws -> TargetResolution {
        let matchedFamily = try RepresentationRegistry.discover(in: projectRoot)?
            .family(matching: request.primary)
        let canonicalFamily = matchedFamily?.canonical.symbol == request.primary ? matchedFamily : nil
        let registered = canonicalFamily?.projections.map(\.symbol)
        if let explicit = request.explicitRepresentations, let registered,
           Set(explicit) != Set(registered) {
            return .blocked(
                "Explicit representations do not exactly match registered family '\(canonicalFamily?.id ?? request.primary)'."
            )
        }
        if let family = canonicalFamily,
           let lossy = family.projections.first(where: { $0.policy == .lossy }) {
            return .blocked(
                "Lossy projection '\(lossy.symbol)' requires product-specific field handling; add-stored-property@1 cannot infer it."
            )
        }
        let symbols = [request.primary] + (request.explicitRepresentations ?? registered ?? [])
        guard Set(symbols).count == symbols.count else {
            throw TransformationError.invalidIntent("target and representations must be unique")
        }
        let warning = request.explicitRepresentations == nil ? canonicalFamily.map {
            "Representation family '\($0.id)' supplied the declared projection set."
        } : nil
        return .ready(symbols: symbols, registryWarning: warning)
    }

    private func outcome(
        for symbol: String,
        request: StoredPropertyRequest,
        defaultValue: String,
        declaration: String,
        snapshot: WorkspaceSnapshot,
        policy: TransformationPolicy
    ) throws -> TargetOutcome {
        let (file, nominal) = try SyntaxRecipeSupport.exactSource(
            symbol: symbol,
            snapshot: snapshot,
            allowedKinds: [.class, .struct, .actor]
        )
        let path = WorkspaceLoader.relativePath(file.url, from: snapshot.projectRoot)
        guard !policy.isProtected(path) else {
            return .protected("Target source '\(path)' is protected by transformation policy.")
        }
        let existing = snapshot.index.declarations.filter {
            $0.path == path && $0.kind == .variable && $0.name == request.name &&
                ($0.qualifiedName == "\(symbol).\(request.name)" ||
                    $0.qualifiedName.hasSuffix(".\(symbol).\(request.name)"))
        }
        guard !existing.isEmpty else {
            return .insert(PendingInsertion(
                path: path,
                file: file,
                offset: nominal.insertionOffset,
                source: "\n    \(declaration)\n",
                affectedSymbols: [symbol, "\(symbol).\(request.name)"]
            ))
        }
        guard existing.count == 1,
              compatibleExistingProperty(
                existing[0],
                type: request.type,
                defaultValue: defaultValue,
                access: request.access
              ) else {
            return .blocked(
                "\(symbol).\(request.name) already exists but does not exactly match the requested mutable type, default, and access policy."
            )
        }
        return .satisfied(
            "\(symbol).\(request.name) already exists with the requested declaration and needs no operation."
        )
    }

    private func operations(
        from editsByPath: [String: PendingFileEdit]
    ) throws -> [TransformationDraftOperation] {
        try editsByPath.sorted { $0.key < $1.key }.map { path, edit in
            var content = edit.file.source()
            for (offset, insertion) in edit.insertions.sorted(by: { $0.0 > $1.0 }) {
                content = try SyntaxRecipeSupport.inserting(insertion, atUTF8Offset: offset, in: content)
            }
            return TransformationDraftOperation(
                kind: .replace,
                path: path,
                expectedSHA256: edit.file.contentSHA256,
                newContent: content,
                affectedSymbols: edit.affectedSymbols
            )
        }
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

    private func conflictDraft(_ reason: String) -> TransformationDraft {
        TransformationDraft(
            assessment: .blocked,
            ownership: .inPlace,
            operations: [],
            blockers: [reason],
            introducedTypes: 0,
            introducedProtocols: 0
        )
    }

    private func compatibleExistingProperty(
        _ declaration: IndexedDeclaration,
        type: String,
        defaultValue: String,
        access: String
    ) -> Bool {
        guard declaration.isMutable,
              declaration.returnTypeSpelling == type,
              declaration.accessibility.rawValue == access,
              let equals = declaration.signature.firstIndex(of: "=") else {
            return false
        }
        let initializer = declaration.signature[declaration.signature.index(after: equals)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return initializer == defaultValue.trimmingCharacters(in: .whitespacesAndNewlines)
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
