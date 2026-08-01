import Foundation

private struct StateTransition: Hashable {
    let from: String
    let event: String
    let to: String
}

struct StateMachineRecipe: TransformationRecipe {
    let descriptor = TransformationDescriptor(
        id: "state-machine",
        version: 1,
        title: "Deterministic state machine",
        summary: "Generates a managed state/event model and total transition validator from an explicit decision table.",
        transformationClass: .constrainedSynthesis,
        requiredPlanningCapabilities: [.syntax, .projectGraph],
        supportedOwnershipModes: [.managed],
        defaultAssessment: .review,
        supportedSourceRoles: [.production, .test],
        managedOutputRoots: ["Sources/Generated/SwiftAssist", "Tests"],
        intentSchema: TransformationIntentSchemaDescriptor(fields: [
            .object("stateMachine", required: true, fields: [
                .string("initial", required: true),
                .string("name", required: true),
            ]),
            .strings("states", required: true),
            .strings("events", required: true),
            .objects("transitions", required: true, fields: [
                .string("event", required: true),
                .string("from", required: true),
                .string("to", required: true),
            ]),
            .string("output", required: true),
            .string("ownership", required: true, allowed: ["managed"]),
        ]),
        verificationContract: VerificationContractDescriptor(
            changeContract: .managedGeneration,
            requiresBuild: true,
            requiresTests: true,
            requiresManagedDriftCheck: true
        ),
        intentExample: """
        schema: 1
        format: swiftassist-transformation-intent
        id: task-sync-machine
        recipe: state-machine@1
        stateMachine:
          name: TaskSyncMachine
          initial: idle
        states: [idle, syncing, complete, failed]
        events: [start, succeed, fail, reset]
        transitions:
          - { from: idle, event: start, to: syncing }
          - { from: syncing, event: succeed, to: complete }
          - { from: syncing, event: fail, to: failed }
          - { from: complete, event: reset, to: idle }
          - { from: failed, event: reset, to: idle }
        output: Sources/Generated/SwiftAssist/TaskSyncMachine.swift
        ownership: managed
        """
    )

    func plan(
        intent: TransformationIntent,
        snapshot: WorkspaceSnapshot,
        configuration: Configuration,
        policy: TransformationPolicy
    ) throws -> TransformationDraft {
        guard let name = intent.string("stateMachine.name"),
              let initial = intent.string("stateMachine.initial"),
              let states = intent.strings("states"),
              let events = intent.strings("events"),
              let output = intent.string("output") else {
            throw TransformationError.invalidIntent(
                "stateMachine.name, stateMachine.initial, states, events and output are required"
            )
        }
        try SyntaxRecipeSupport.validateIdentifier(name, field: "stateMachine.name")
        try TransformationPathValidator.validate(output)
        guard !policy.isProtected(output) else { return blocked("Output '\(output)' is protected.") }
        guard !states.isEmpty, Set(states).count == states.count,
              !events.isEmpty, Set(events).count == events.count else {
            throw TransformationError.invalidIntent("states and events must be non-empty and unique")
        }
        for state in states { try SyntaxRecipeSupport.validateIdentifier(state, field: "state") }
        for event in events { try SyntaxRecipeSupport.validateIdentifier(event, field: "event") }
        guard states.contains(initial) else {
            throw TransformationError.invalidIntent("initial state '\(initial)' is not declared")
        }
        let transitionValues = intent.value("transitions")?.array ?? []
        let transitions = try transitionValues.map { value -> StateTransition in
            guard let object = value.object,
                  let from = object["from"]?.string,
                  let event = object["event"]?.string,
                  let to = object["to"]?.string else {
                throw TransformationError.invalidIntent("each transition requires from, event and to")
            }
            guard states.contains(from), states.contains(to), events.contains(event) else {
                throw TransformationError.invalidIntent("transition \(from)/\(event)/\(to) references an undeclared state or event")
            }
            return StateTransition(from: from, event: event, to: to)
        }
        guard !transitions.isEmpty else {
            throw TransformationError.invalidIntent("at least one transition is required")
        }
        let pairs = transitions.map { "\($0.from)|\($0.event)" }
        guard Set(pairs).count == pairs.count else {
            throw TransformationError.invalidIntent("a state/event pair may have only one destination")
        }
        let reachable = reachableStates(from: initial, transitions: transitions)
        let unreachable = Set(states).subtracting(reachable)
        guard unreachable.isEmpty else {
            return blocked("Unreachable states are not admitted: \(unreachable.sorted().joined(separator: ", ")).")
        }
        let content = render(
            name: name,
            initial: initial,
            states: states,
            events: events,
            transitions: transitions,
            intentID: intent.id
        )
        let destination = snapshot.projectRoot.appendingPathComponent(output)
        if FileManager.default.fileExists(atPath: destination.path) {
            let existing = try String(contentsOf: destination, encoding: .utf8)
            guard existing.contains("Recipe: \(descriptor.versionedID)"),
                  existing.contains("Intent: \(intent.id)") else {
                return blocked("Output '\(output)' exists without matching managed provenance.")
            }
            if existing == content { return satisfied() }
            return draft(
                operation: TransformationDraftOperation(
                    kind: .replace,
                    path: output,
                    expectedSHA256: SHA256Digest.hexDigest(existing),
                    newContent: content,
                    affectedSymbols: [name, "\(name).State", "\(name).Event"]
                ),
                warning: "Managed state-machine drift will be regenerated."
            )
        }
        return draft(
            operation: TransformationDraftOperation(
                kind: .create,
                path: output,
                expectedSHA256: nil,
                newContent: content,
                affectedSymbols: [name, "\(name).State", "\(name).Event"]
            ),
            warning: nil
        )
    }

    private func render(
        name: String,
        initial: String,
        states: [String],
        events: [String],
        transitions: [StateTransition],
        intentID: String
    ) -> String {
        var lines = [
            "// Generated by SwiftAssist.",
            "// Recipe: \(descriptor.versionedID)",
            "// Intent: \(intentID)",
            "// Content identity is bound by the transformation plan.",
            "// Do not edit directly.",
            "",
            "public struct \(name): Sendable {",
            "    public enum State: String, Codable, CaseIterable, Sendable {",
        ]
        lines.append(contentsOf: states.map { "        case \($0)" })
        lines += ["    }", "", "    public enum Event: String, Codable, CaseIterable, Sendable {"]
        lines.append(contentsOf: events.map { "        case \($0)" })
        lines += [
            "    }", "",
            "    public struct InvalidTransition: Error, Equatable, Sendable {",
            "        public let state: State",
            "        public let event: Event",
            "    }", "",
            "    public private(set) var state: State",
            "", "    public init(state: State = .\(initial)) {",
            "        self.state = state",
            "    }", "",
            "    @discardableResult",
            "    public mutating func apply(_ event: Event) throws -> State {",
            "        switch (state, event) {",
        ]
        for transition in transitions.sorted(by: {
            ($0.from, $0.event, $0.to) < ($1.from, $1.event, $1.to)
        }) {
            lines += [
                "        case (.\(transition.from), .\(transition.event)):",
                "            state = .\(transition.to)",
            ]
        }
        lines += [
            "        default:",
            "            throw InvalidTransition(state: state, event: event)",
            "        }",
            "        return state",
            "    }",
            "}",
            "",
        ]
        return lines.joined(separator: "\n")
    }

    private func reachableStates(from initial: String, transitions: [StateTransition]) -> Set<String> {
        var reached: Set<String> = [initial]
        var changed = true
        while changed {
            changed = false
            for transition in transitions where reached.contains(transition.from) {
                if reached.insert(transition.to).inserted { changed = true }
            }
        }
        return reached
    }

    private func draft(operation: TransformationDraftOperation, warning: String?) -> TransformationDraft {
        TransformationDraft(
            assessment: .review,
            ownership: .managed,
            operations: [operation],
            decisions: [],
            approvals: [
                TransformationApprovalRequirement(
                    id: "state-machine-contract",
                    reason: "The state/event vocabulary and every legal transition are explicit product policy."
                )
            ],
            manualExtensionPoints: ["Keep side effects in handwritten code that observes successful transitions."],
            warnings: warning.map { [$0] } ?? [],
            blockers: [],
            introducedTypes: operation.kind == .create ? 4 : 0,
            introducedProtocols: 0
        )
    }

    private func satisfied() -> TransformationDraft {
        TransformationDraft(
            assessment: .automatic,
            ownership: .managed,
            operations: [],
            decisions: [],
            approvals: [],
            manualExtensionPoints: [],
            warnings: ["Managed state-machine output is byte-identical to its intent."],
            blockers: [],
            introducedTypes: 0,
            introducedProtocols: 0
        )
    }

    private func blocked(_ reason: String) -> TransformationDraft {
        TransformationDraft(
            assessment: .blocked,
            ownership: .managed,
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
}
