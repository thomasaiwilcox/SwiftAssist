import Foundation
import SwiftSyntax

struct EstablishTaskOwnershipRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "establish-task-ownership",
        version: 2,
        title: "Establish explicit stored-task ownership",
        summary: "Verifies supplied task lifecycle/capture/execution decisions and adds only missing cancellation and clearing statements at exact member methods.",
        transformationClass: .constrainedSynthesis,
        requiredPlanningCapabilities: [.syntax],
        supportedOwnershipModes: [.inPlace],
        defaultAssessment: .decisionsRequired,
        supportedSourceRoles: [.production, .test],
        contextApplicability: TransformationContextApplicability(subjectKinds: [.class, .actor]),
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("task", required: true, fields: [
                .object("owner", required: true, fields: [.string("symbol", required: true)]),
                .string("property", required: true),
                .string("creationSite", required: true),
            ]),
            .object("lifecycle", required: true, fields: [
                .string("ownerKind"),
                .strings("cancellationSites"),
                .strings("clearingSites"),
                .string("replacementPolicy", allowed: ["cancel-before-replace", "allow-overlap"]),
            ]),
            .object("execution", required: true, fields: [
                TransformationIntentField("detached", kind: .boolean),
                TransformationIntentField("inheritActor", kind: .boolean),
                .string("resultConsumer"),
                .string("errorConsumer"),
            ]),
            .object("capture", required: true, fields: [
                .string("self", allowed: ["strong", "weak", "unowned"]),
                .string("rationale"),
            ]),
            .object("verification", required: true, fields: [
                .strings("tests"),
                TransformationIntentField("requireRetentionChainReview", kind: .boolean),
            ]),
            .string("ownership", required: true, allowed: ["in-place"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .refactor,
            recipeVerifier: "task-owner-cancellation-result-complete",
            requiresParse: true,
            requiresBuild: true,
            requiresTests: true,
            requiresIdempotence: true
        ),
        architectureBudgets: ArchitectureBudgets(
            maximumFilesCreated: 0,
            maximumTypesIntroduced: 0,
            maximumProtocolsIntroduced: 0,
            maximumGeneratedLines: 24,
            maximumGeneratedBytes: 2048,
            maximumPublicAPIGrowth: 0
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-import-ownership
        recipe: establish-task-ownership@2
        task:
          owner: { symbol: TaskImportViewModel }
          property: importTask
          creationSite: startImport
        lifecycle:
          ownerKind: view-model
          cancellationSites: [cancelImport, deinit]
          clearingSites: [importFinished, importFailed]
          replacementPolicy: cancel-before-replace
        execution:
          detached: false
          inheritActor: true
          resultConsumer: importFinished
          errorConsumer: importFailed
        capture:
          self: strong
          rationale: Required work keeps the owner alive until completion.
        verification:
          tests: [TaskImportViewModelTests/importCompletes, TaskImportViewModelTests/cancelStopsImport]
          requireRetentionChainReview: true
        ownership: in-place
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        let missing = missingDecisions(intent)
        if !missing.isEmpty {
            return decisionsRequired(missing)
        }
        let request = try Request(intent)
        let (file, _) = try SyntaxRecipeSupport.exactSource(
            symbol: request.owner,
            snapshot: snapshot,
            allowedKinds: [.class, .actor]
        )
        let path = WorkspaceLoader.relativePath(file.url, from: snapshot.projectRoot)
        guard !policy.isProtected(path) else {
            return blocked("Target source '\(path)' is protected.", assessment: .protected)
        }
        let locator: TaskOwnershipSourceLocator
        switch validatePlanningEvidence(request: request, file: file, snapshot: snapshot) {
        case let .ready(validatedLocator):
            locator = validatedLocator
        case let .refused(reason):
            return blocked(reason)
        }
        let operations = try lifecycleOperations(
            request: request,
            locator: locator,
            file: file,
            path: path
        )
        return lifecycleDraft(operations: operations)
    }

    private func decisionsRequired(
        _ decisions: [TransformationDecisionRequest]
    ) -> TransformationDraft {
        TransformationDraft(
            assessment: .decisionsRequired,
            ownership: .inPlace,
            operations: [],
            decisions: decisions,
            manualExtensionPoints: ["No task ownership source operation is authorised until every lifecycle decision is supplied."],
            gaps: [TransformationGap(
                id: "task-ownership-decisions",
                category: .decisionRequired,
                source: .recipe,
                summary: "Stored task ownership is semantic product policy.",
                potentiallyRecipeAddressable: true,
                relatedDecisionIDs: decisions.map(\.id),
                recommendedAction: .provideDecision
            )]
        )
    }

    private func validatePlanningEvidence(
        request: Request,
        file: SourceFile,
        snapshot: WorkspaceSnapshot
    ) -> PlanningReadiness {
        let locator = TaskOwnershipSourceLocator(owner: request.owner, sourceFile: file)
        locator.walk(file.tree)
        guard locator.taskProperties.contains(request.property) else {
            return .refused("\(request.owner).\(request.property) is not an exact stored Task property.")
        }
        let missingMethods = request.requiredMethods.subtracting(locator.methods.keys)
        guard missingMethods.isEmpty else {
            return .refused(
                "Task ownership intent references missing member(s): \(missingMethods.sorted().joined(separator: ", "))."
            )
        }

        let ownership = OwnershipMemorySnapshotBuilder().build(from: snapshot)
        guard let taskNode = ownership.nodes(matching: "\(request.owner).\(request.property)")
            .first(where: { $0.kind == .task }) else {
            return .refused("The ownership snapshot cannot identify the declared stored task property.")
        }
        let storedClosures = ownership.outgoingEdges(from: taskNode.id)
            .filter { $0.kind == .stores }
            .compactMap { ownership.node(id: $0.destination) }
            .filter { $0.kind == .closureContext }
        guard storedClosures.count == 1, let closure = storedClosures.first else {
            return .refused(
                "Exactly one stored task closure must be identified for \(request.owner).\(request.property)."
            )
        }
        let captureKinds = Set(ownership.outgoingEdges(from: closure.id).map(\.kind))
        guard captureKinds.contains(expectedCapture(for: request.capture)) else {
            return .refused(
                "Observed task capture does not match the explicit '\(request.capture)' decision; capture rewrites require separate result-loss and optional-access verification."
            )
        }
        let creationSource = locator.methods[request.creationSite]?.source ?? ""
        let observedDetached = creationSource.contains("Task.detached")
        guard observedDetached == request.detached,
              request.inheritActor == !request.detached else {
            return .refused("Task creation does not match detached/actor-inheritance intent.")
        }
        return .ready(locator)
    }

    private func expectedCapture(for decision: String) -> OwnershipEdgeKind {
        switch decision {
        case "strong": .capturesStrongly
        case "weak": .capturesWeakly
        default: .capturesUnowned
        }
    }

    private func lifecycleOperations(
        request: Request,
        locator: TaskOwnershipSourceLocator,
        file: SourceFile,
        path: String
    ) throws -> [TransformationDraftOperation] {
        let linesByMethod = lifecycleStatements(request: request, locator: locator)
        var content = file.source()
        for (method, lines) in linesByMethod.sorted(by: {
            (locator.methods[$0.key]?.insertionOffset ?? 0) >
                (locator.methods[$1.key]?.insertionOffset ?? 0)
        }) {
            guard let location = locator.methods[method] else { continue }
            let insertion = lines.map { "\n\(location.bodyIndentation)\($0)" }.joined()
            content = try SyntaxRecipeSupport.inserting(
                insertion,
                atUTF8Offset: location.insertionOffset,
                in: content
            )
        }
        guard content != file.source() else { return [] }
        return [TransformationDraftOperation(
            kind: .replace,
            path: path,
            expectedSHA256: file.contentSHA256,
            newContent: content,
            affectedSymbols: [request.owner, "\(request.owner).\(request.property)"] +
                request.requiredMethods.sorted()
        )]
    }

    private func lifecycleStatements(
        request: Request,
        locator: TaskOwnershipSourceLocator
    ) -> [String: [String]] {
        var linesByMethod: [String: [String]] = [:]
        if request.replacementPolicy == "cancel-before-replace" {
            appendIfMissing(
                "\(request.property)?.cancel()",
                method: request.creationSite,
                locator: locator,
                linesByMethod: &linesByMethod
            )
        }
        for method in request.cancellationSites {
            appendIfMissing(
                "\(request.property)?.cancel()",
                method: method,
                locator: locator,
                linesByMethod: &linesByMethod
            )
        }
        for method in request.clearingSites {
            appendIfMissing(
                "\(request.property) = nil",
                method: method,
                locator: locator,
                linesByMethod: &linesByMethod
            )
        }
        return linesByMethod
    }

    private func lifecycleDraft(
        operations: [TransformationDraftOperation]
    ) -> TransformationDraft {
        TransformationDraft(
            assessment: operations.isEmpty ? .automatic : .review,
            ownership: .inPlace,
            operations: operations,
            approvals: operations.isEmpty ? [] : [TransformationApprovalRequirement(
                id: "task-ownership-policy",
                reason: "Owner, cancellation, clearing, replacement, execution, capture, result/error consumers, and tests are explicit semantic policy."
            )],
            warnings: [
                "The recipe preserves the supplied capture decision and never inserts weak self automatically.",
                "Performance benefit is not established by this lifecycle transformation."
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
        let request = try Request(intent)
        let ownership = OwnershipMemorySnapshotBuilder().build(from: after)
        guard let task = ownership.nodes(matching: "\(request.owner).\(request.property)")
            .first(where: { $0.kind == .task }) else {
            return failed("task-owner-cancellation-result-complete", "Stored task property is missing after transformation.")
        }
        let edges = ownership.outgoingEdges(from: task.id)
        let cancellationPassed = request.cancellationSites.isEmpty ||
            edges.filter { $0.kind == .taskCancelledBy }.count >= request.cancellationSites.count
        let clearingPassed = request.clearingSites.isEmpty ||
            edges.filter { $0.kind == .taskClearedBy }.count >= request.clearingSites.count
        let declarations = Set(after.index.declarations.map(\.qualifiedName))
        let consumersPassed = [request.resultConsumer, request.errorConsumer].allSatisfy { consumer in
            declarations.contains("\(request.owner).\(consumer)") ||
                declarations.contains(where: { $0.hasSuffix(".\(request.owner).\(consumer)") })
        }
        let passed = cancellationPassed && clearingPassed && consumersPassed && !request.tests.isEmpty
        return TransformationRecipeVerification(
            checks: [TransformationCheck(
                name: "task-owner-cancellation-result-complete",
                status: passed ? .passed : .failed,
                detail: passed
                    ? "Declared cancellation/clearing sites, result/error consumers, capture review, and test policy are present."
                    : "Task lifecycle verification is incomplete (cancellation=\(cancellationPassed), clearing=\(clearingPassed), consumers=\(consumersPassed), tests=\(!request.tests.isEmpty))."
            )],
            failed: !passed
        )
    }

    private func appendIfMissing(
        _ statement: String,
        method: String,
        locator: TaskOwnershipSourceLocator,
        linesByMethod: inout [String: [String]]
    ) {
        guard let source = locator.methods[method]?.source,
              !source.replacingOccurrences(of: "self.", with: "").contains(statement),
              !linesByMethod[method, default: []].contains(statement) else { return }
        linesByMethod[method, default: []].append(statement)
    }

    private func blocked(
        _ reason: String,
        assessment: TransformationAssessment = .blocked
    ) -> TransformationDraft {
        TransformationDraft(
            assessment: assessment,
            ownership: .inPlace,
            operations: [],
            blockers: [reason],
            gaps: [TransformationGap(
                id: "task-ownership-source-shape",
                category: .unsupportedSourceShape,
                source: .recipe,
                summary: reason,
                potentiallyRecipeAddressable: false,
                recommendedAction: .remainSemantic
            )]
        )
    }

    private func failed(_ name: String, _ detail: String) -> TransformationRecipeVerification {
        TransformationRecipeVerification(
            checks: [TransformationCheck(name: name, status: .failed, detail: detail)],
            failed: true
        )
    }

    private func missingDecisions(_ intent: TransformationIntent) -> [TransformationDecisionRequest] {
        let definitions: [(String, String, [String])] = [
            ("lifecycle.cancellationSites", "Name every task cancellation site, or provide an explicit empty list.", ["member method names"]),
            ("lifecycle.clearingSites", "Name every task handle clearing site, or provide an explicit empty list.", ["member method names"]),
            ("lifecycle.replacementPolicy", "Choose stored-handle replacement behavior.", ["cancel-before-replace", "allow-overlap"]),
            ("execution.detached", "State whether detached execution is intentional.", ["true", "false"]),
            ("execution.inheritActor", "State whether actor/task context inheritance is required.", ["true", "false"]),
            ("execution.resultConsumer", "Name the result consumer.", ["member method"]),
            ("execution.errorConsumer", "Name the error consumer.", ["member method"]),
            ("capture.self", "Choose the self ownership relationship.", ["strong", "weak", "unowned"]),
            ("capture.rationale", "Explain why the capture matches required work lifetime.", ["non-empty rationale"]),
            ("verification.tests", "Bind lifecycle tests.", ["test identifiers"]),
            ("verification.requireRetentionChainReview", "Require review of the resulting retention chain.", ["true"]),
        ]
        return definitions.compactMap { path, prompt, allowed in
            guard intent.value(path) == nil else { return nil }
            return TransformationDecisionRequest(
                id: path,
                prompt: prompt,
                allowedValues: allowed,
                impact: "SwiftAssist will not invent task lifetime, work-loss, cancellation, or ownership semantics."
            )
        }
    }

    private enum PlanningReadiness {
        case ready(TaskOwnershipSourceLocator)
        case refused(String)
    }

    private struct Request {
        let owner: String
        let property: String
        let creationSite: String
        let cancellationSites: [String]
        let clearingSites: [String]
        let replacementPolicy: String
        let detached: Bool
        let inheritActor: Bool
        let resultConsumer: String
        let errorConsumer: String
        let capture: String
        let rationale: String
        let tests: [String]

        var requiredMethods: Set<String> {
            Set(
                [creationSite, resultConsumer, errorConsumer] +
                    cancellationSites + clearingSites
            )
        }

        init(_ intent: TransformationIntent) throws {
            guard let owner = intent.string("task.owner.symbol"),
                  let property = intent.string("task.property"),
                  let creationSite = intent.string("task.creationSite"),
                  let cancellationSites = intent.strings("lifecycle.cancellationSites"),
                  let clearingSites = intent.strings("lifecycle.clearingSites"),
                  let replacementPolicy = intent.string("lifecycle.replacementPolicy"),
                  let detached = intent.bool("execution.detached"),
                  let inheritActor = intent.bool("execution.inheritActor"),
                  let resultConsumer = intent.string("execution.resultConsumer"),
                  let errorConsumer = intent.string("execution.errorConsumer"),
                  let capture = intent.string("capture.self"),
                  let rationale = intent.string("capture.rationale"),
                  let tests = intent.strings("verification.tests") else {
                throw TransformationError.invalidIntent("complete task ownership decisions are required")
            }
            let identifiers: [(String, String)] = [
                (owner, "task.owner.symbol"), (property, "task.property"),
                (creationSite, "task.creationSite"), (resultConsumer, "execution.resultConsumer"),
                (errorConsumer, "execution.errorConsumer"),
            ] + cancellationSites.map({ ($0, "lifecycle.cancellationSites") }) +
                clearingSites.map({ ($0, "lifecycle.clearingSites") })
            for (value, field) in identifiers {
                try SyntaxRecipeSupport.validateIdentifier(value, field: field)
            }
            guard !rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !tests.isEmpty,
                  intent.bool("verification.requireRetentionChainReview") == true else {
                throw TransformationError.invalidIntent("capture rationale, tests, and retention-chain review are required")
            }
            self.owner = owner
            self.property = property
            self.creationSite = creationSite
            self.cancellationSites = Array(Set(cancellationSites)).sorted()
            self.clearingSites = Array(Set(clearingSites)).sorted()
            self.replacementPolicy = replacementPolicy
            self.detached = detached
            self.inheritActor = inheritActor
            self.resultConsumer = resultConsumer
            self.errorConsumer = errorConsumer
            self.capture = capture
            self.rationale = rationale
            self.tests = tests
        }
    }
}

private final class TaskOwnershipSourceLocator: SyntaxAnyVisitor {
    struct Method {
        let insertionOffset: Int
        let bodyIndentation: String
        let source: String
    }

    private let owner: String
    private let sourceFile: SourceFile
    private var types: [String] = []
    private(set) var taskProperties = Set<String>()
    private(set) var methods: [String: Method] = [:]

    init(owner: String, sourceFile: SourceFile) {
        self.owner = owner
        self.sourceFile = sourceFile
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        types.append(node.name.text)
        return .visitChildren
    }

    override func visitPost(_ node: ClassDeclSyntax) { _ = types.popLast() }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        types.append(node.name.text)
        return .visitChildren
    }

    override func visitPost(_ node: ActorDeclSyntax) { _ = types.popLast() }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        types.append(node.name.text)
        return .visitChildren
    }

    override func visitPost(_ node: StructDeclSyntax) { _ = types.popLast() }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        types.append(node.name.text)
        return .visitChildren
    }

    override func visitPost(_ node: EnumDeclSyntax) { _ = types.popLast() }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard types.last == owner, node.parent?.is(MemberBlockItemSyntax.self) == true else {
            return .visitChildren
        }
        for binding in node.bindings {
            let type = binding.typeAnnotation?.type.trimmedDescription ?? ""
            let value = binding.initializer?.value.trimmedDescription ?? ""
            if type.contains("Task<") || value.hasPrefix("Task {") || value.hasPrefix("Task.detached") {
                if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text {
                    taskProperties.insert(name)
                }
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard types.last == owner, let body = node.body else { return .visitChildren }
        record(name: node.name.text, body: body, syntax: Syntax(node))
        return .visitChildren
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        guard types.last == owner, let body = node.body else { return .visitChildren }
        record(name: "deinit", body: body, syntax: Syntax(node))
        return .visitChildren
    }

    private func record(name: String, body: CodeBlockSyntax, syntax: Syntax) {
        let location = sourceFile.location(of: syntax)
        let indentation = String(repeating: " ", count: max(0, location.column - 1 + 4))
        methods[name] = Method(
            insertionOffset: body.leftBrace.endPositionBeforeTrailingTrivia.utf8Offset,
            bodyIndentation: indentation,
            source: syntax.trimmedDescription
        )
    }
}
