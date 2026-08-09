import ArgumentParser
import Foundation
import SwiftAssistCore

struct OpportunitiesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "opportunities",
        abstract: "Record and assess immutable evidence about unmet transformation recipe needs",
        subcommands: [
            OpportunitiesRecordCommand.self,
            OpportunitiesListCommand.self,
            OpportunitiesShowCommand.self,
            OpportunitiesReportCommand.self,
            OpportunitiesAssessCommand.self,
            OpportunitiesApproveCommand.self,
            OpportunitiesScaffoldCommand.self,
            OpportunitiesAttachEvidenceCommand.self,
            OpportunitiesCommentCommand.self,
            OpportunitiesCompareCommand.self,
            OpportunitiesClusterCommand.self,
            OpportunitiesMergeCommand.self,
            OpportunitiesSplitCommand.self,
            OpportunitiesClassifyCommand.self,
            OpportunitiesMarkExemplarCommand.self,
            OpportunitiesRejectCommand.self,
            OpportunitiesGapsCommand.self,
            OpportunitiesValueCommand.self,
            OpportunitiesUnresolvedCommand.self,
            OpportunitiesStateCommand.self,
            OpportunitiesPolicyTemplateCommand.self,
            OpportunitiesTransitionCommand.self,
        ]
    )
}

private struct OpportunitiesApproveCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "approve",
        abstract: "Sign an exact recipe candidate assessment with configured reviewer identities"
    )

    @Argument var assessment: String
    @Option(name: .long, parsing: .unconditionalSingleValue, help: "identity=SSH_PRIVATE_KEY_PATH; repeat to satisfy the reviewer threshold")
    var signer: [String] = []
    @Option(name: .long) var output: String?

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let stored = try ledger.assessment(identifier: assessment)
        guard [.recipeEvolution, .newRecipe, .newBuiltInRecipe].contains(stored.value.disposition),
              stored.value.transformationClass != .semanticJudgement else {
            throw OpportunityDocumentError.invalidDocument(
                "only a non-T3 recipe candidate assessment can be approved for recipe admission"
            )
        }
        let (policy, _, _) = try RecipeTrustPolicy.discover(in: root)
        try policy.validateGitTrust(in: root)
        let (opportunityPolicy, _, _) = try OpportunityAuthorityPolicy.discover(in: root)
        let parsedSigners = try signer.map { try splitPair($0, option: "--signer") }
        for signer in parsedSigners {
            try opportunityPolicy.authorize(
                identity: signer.value,
                role: .reviewer,
                permission: .approveCandidateDesign
            )
        }
        let approvedAt = Date()
        let maximumLifetime = min(
            opportunityPolicy.requirements.maximumDecisionLifetimeSeconds,
            policy.requirements.candidateApprovalLifetimeSeconds
        )
        let payload = RecipeCandidateApprovalPayload(
            repositoryIdentity: policy.repositoryIdentity,
            trustPolicySHA256: policy.sha256,
            candidateAssessmentSHA256: stored.sha256,
            approvedAt: approvedAt,
            validUntil: approvedAt.addingTimeInterval(Double(maximumLifetime))
        )
        let signatures = try parsedSigners.map { signer -> RecipeTrustSignature in
            return try RecipeTrustSigner.sign(
                payload,
                namespace: "swiftassist-candidate-approval",
                identity: signer.value,
                keyURL: opportunityResolve(signer.path, root: root)
            )
        }
        let approval = RecipeCandidateApproval(payload: payload, signatures: signatures)
        try approval.validate(policy: policy)
        let outputURL = output.map { opportunityResolve($0, root: root) } ?? root.appendingPathComponent(
            ".swiftassist/opportunities/approvals/\(stored.value.id)-v\(stored.value.version).json"
        )
        guard outputURL.standardizedFileURL.path.hasPrefix(
            root.appendingPathComponent(".swiftassist/opportunities/approvals").standardizedFileURL.path + "/"
        ) else {
            throw OpportunityDocumentError.unsafePath(outputURL.path)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(approval)
        try opportunityEnsureDirectory(
            outputURL.deletingLastPathComponent(),
            projectRoot: root
        )
        try opportunityWriteImmutableData(data, to: outputURL, projectRoot: root)
        try recordSignedDecision(
            try .lifecycle(
                id: "candidate-approved-\(stored.value.id)-v\(stored.value.version)",
                kind: .candidateDesignApproved,
                topic: stored.value.topic,
                assessmentSHA256: stored.sha256,
                supersedesEventSHA256: nil,
                rationale: "Signed approval of exact candidate assessment \(stored.sha256)."
            ),
            signerValues: signer
        )
        print("Approved candidate assessment \(stored.sha256)\nPath: \(outputURL.path)")
    }
}

private struct OpportunitiesRecordCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "record",
        abstract: "Bind one recipe-gap observation to an exact change review"
    )

    @Argument(help: "Optional YAML or JSON swiftassist-recipe-opportunity-request")
    var request: String?
    @Option(name: .long, help: "Direct mode: persisted review JSON") var review: String?
    @Option(name: .long, help: "Direct mode: stable observation ID") var id: String?
    @Option(name: .long, help: "Direct mode: explicit topic") var topic: String?
    @Option(name: .long, help: "Direct mode: existing topic ID") var existing: String?
    @Option(name: .long, help: "Direct mode: standard gap category") var reason: String?
    @Option(name: .long, help: "Direct mode: why the installed recipe did not fit") var rationale: String?
    @Option(name: .long, help: "Direct mode: attempted recipe@version") var existingRecipe: String?
    @Option(name: .long, help: "Direct mode: authorised task ID") var taskID: String?
    @Option(name: .long, help: "Direct mode: task specification locator") var specification: String?
    @Option(name: .long, help: "Observation output path beneath .swiftassist/opportunities/observations; filename must be <id>.json")
    var output: String?
    @Option(name: .long, help: "Output format (human|json|agent)")
    var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func validate() throws {
        try validateOpportunityFormat(format, allowed: ["human", "json", "agent"])
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
    }

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let requestURL: URL
        var temporaryRequest: URL?
        if let request {
            requestURL = opportunityResolve(request, root: root)
        } else {
            guard let review, let id, let categoryValue = reason,
                  let category = OpportunityGapCategory(rawValue: categoryValue),
                  let selectedTopic = existing ?? topic else {
                throw ValidationError(
                    "direct mode requires --review, --id, --reason, and --existing or --topic"
                )
            }
            var document: [String: IntentValue] = [
                "schema": .integer(1),
                "format": .string("swiftassist-recipe-opportunity-request"),
                "id": .string(id),
                "topic": .string(selectedTopic),
                "review": .string(review),
                "gap": .object([
                    "category": .string(category.rawValue),
                    "recipesConsidered": .array(existingRecipe.map { [.string($0)] } ?? []),
                    "rationale": .string(
                        rationale ?? "The installed recipe set did not cover this authorised work."
                    ),
                ].merging(existingRecipe.map { ["attemptedRecipe": .string($0)] } ?? [:]) {
                    current, _ in current
                }),
                "possibleDestination": .string("undecided"),
            ]
            if let taskID { document["taskID"] = .string(taskID) }
            if let specification { document["specification"] = .string(specification) }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "swiftassist-opportunity-request-\(UUID().uuidString).json"
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(document).write(to: url, options: .atomic)
            temporaryRequest = url
            requestURL = url
        }
        defer {
            if let temporaryRequest {
                // best-effort: the UUID-scoped request is disposable after ledger ingestion
                try? FileManager.default.removeItem(at: temporaryRequest)
            }
        }
        let stored = try ledger.recordObservation(
            requestURL: requestURL,
            outputURL: output.map { opportunityResolve($0, root: root) }
        )
        let envelope = OpportunityReporter().observationEnvelope(stored)
        switch format.lowercased() {
        case "human":
            print("Recorded observation \(stored.value.id)\nContent SHA-256: \(stored.sha256)\nPath: \(stored.path)")
        case "json":
            print(try opportunityJSON(envelope), terminator: "")
        case "agent":
            print(
                try BoundedReportWriter().render(
                    envelope,
                    budgetBytes: budgetBytes,
                    projectRoot: root
                ),
                terminator: ""
            )
        default: throw ValidationError("unsupported format")
        }
    }
}

private struct OpportunitiesAssessCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "assess",
        abstract: "Create an immutable assessment covering every valid observation in a topic"
    )

    @Argument(help: "Assessment request path, or topic when --proposal is used")
    var request: String?
    @Option(name: .long, help: "YAML or JSON candidate proposal for the supplied topic")
    var proposal: String?
    @Option(name: .long, help: "Assessment output path beneath .swiftassist/opportunities/assessments; filename must be <id>-v<version>.json")
    var output: String?
    @Option(name: .long, help: "Output format (human|json|agent)")
    var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func validate() throws {
        try validateOpportunityFormat(format, allowed: ["human", "json", "agent"])
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
    }

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        guard let requestPath = proposal ?? request else {
            throw ValidationError("supply an assessment request or TOPIC --proposal REQUEST")
        }
        let requestURL = opportunityResolve(requestPath, root: root)
        if proposal != nil, let topic = request {
            let candidate = try OpportunityAssessmentRequest.load(from: requestURL)
            guard candidate.topic == topic else {
                throw OpportunityDocumentError.artifactMismatch(
                    "proposal topic '\(candidate.topic)' does not match requested topic '\(topic)'"
                )
            }
        }
        let stored = try ledger.recordAssessment(
            requestURL: requestURL,
            outputURL: output.map { opportunityResolve($0, root: root) }
        )
        let snapshot = try ledger.snapshot()
        let envelope = OpportunityReporter().assessmentEnvelope(stored, snapshot: snapshot)
        switch format.lowercased() {
        case "human":
            print("Recorded assessment \(stored.value.id) v\(stored.value.version)\nContent SHA-256: \(stored.sha256)\nPath: \(stored.path)")
        case "json":
            print(try opportunityJSON(envelope), terminator: "")
        case "agent":
            print(
                try BoundedReportWriter().render(
                    envelope,
                    budgetBytes: budgetBytes,
                    projectRoot: root
                ),
                terminator: ""
            )
        default: throw ValidationError("unsupported format")
        }
    }
}

private struct OpportunitiesListCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List valid immutable observations and assessments"
    )

    @Option(name: .long) var topic: String?
    @Option(name: .long, help: "Output format (human|json|agent)")
    var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func validate() throws {
        try validateOpportunityFormat(format, allowed: ["human", "json", "agent"])
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
    }

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let report = OpportunityReporter().listReport(
            snapshot: try ledger.snapshot(),
            topic: topic
        )
        switch format.lowercased() {
        case "human":
            print("Observations: \(report.observations.count); assessments: \(report.assessments.count); events: \(report.events.count); invalid artifacts: \(report.validationFailures.count)")
            for value in report.observations {
                print("  - \(value.id) [\(value.topic)] \(value.category.rawValue) \(value.sha256)")
            }
            for value in report.assessments {
                let currency = value.outdatedForCurrentTopic ? "outdated" : "complete"
                print("  - assessment \(value.id) v\(value.version) [\(value.topic)] \(value.disposition.rawValue) \(currency)")
            }
            for value in report.events {
                print("  - event \(value.id) [\(value.topic)] \(value.kind.rawValue) \(value.sha256)")
            }
            for failure in report.validationFailures {
                print("  - invalid \(failure.path): \(failure.detail)")
            }
        case "json":
            print(try opportunityJSON(report), terminator: "")
        case "agent":
            print(
                try BoundedReportWriter().render(
                    report,
                    budgetBytes: budgetBytes,
                    projectRoot: root
                ),
                terminator: ""
            )
        default: throw ValidationError("unsupported format")
        }
    }
}

private struct OpportunitiesShowCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "show",
        abstract: "Show one observation or assessment by human ID or canonical SHA-256"
    )

    @Argument var identifier: String
    @Option(name: .long, help: "Artifact kind when an ID is ambiguous (observation|assessment|event)")
    var kind: String?
    @Option(name: .long, help: "Output format (human|json|agent)")
    var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func validate() throws {
        try validateOpportunityFormat(format, allowed: ["human", "json", "agent"])
        if let kind, !["observation", "assessment", "event"].contains(kind) {
            throw ValidationError("--kind must be observation, assessment, or event.")
        }
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
    }

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let snapshot = try ledger.snapshot()
        let observations = snapshot.observations.filter {
            $0.value.id == identifier || $0.sha256 == identifier
        }
        let assessments = snapshot.assessments.filter {
            $0.value.id == identifier || $0.sha256 == identifier
        }
        let events = snapshot.events.filter {
            $0.value.payload.id == identifier || $0.sha256 == identifier
        }
        let matchedKinds = [!observations.isEmpty, !assessments.isEmpty, !events.isEmpty].filter { $0 }.count
        if kind == nil, matchedKinds > 1 {
            throw OpportunityDocumentError.invalidDocument(
                "opportunity identifier '\(identifier)' is ambiguous; pass --kind observation, assessment, or event"
            )
        }
        let observationAmbiguous = (kind == nil || kind == "observation") && observations.count > 1
        let assessmentAmbiguous = (kind == nil || kind == "assessment") && assessments.count > 1
        let eventAmbiguous = (kind == nil || kind == "event") && events.count > 1
        if observationAmbiguous || assessmentAmbiguous || eventAmbiguous {
            throw OpportunityDocumentError.invalidDocument(
                "opportunity identifier '\(identifier)' matches multiple artifacts; use a canonical SHA-256"
            )
        }
        if kind != "assessment", kind != "event", let stored = observations.first {
            let envelope = OpportunityReporter().observationEnvelope(stored)
            try emitOpportunityEnvelope(
                envelope,
                human: "Observation \(stored.value.id)\nTopic: \(stored.value.topic)\nGap: \(stored.value.gap.category.rawValue)\nContent SHA-256: \(stored.sha256)",
                format: format,
                budgetBytes: budgetBytes,
                root: root
            )
            return
        }
        if kind != "observation", kind != "event", let stored = assessments.first {
            let envelope = OpportunityReporter().assessmentEnvelope(stored, snapshot: snapshot)
            try emitOpportunityEnvelope(
                envelope,
                human: [
                    "Assessment \(stored.value.id) v\(stored.value.version)",
                    "Topic: \(stored.value.topic)",
                    "Disposition: \(stored.value.disposition.rawValue)",
                    "Content SHA-256: \(stored.sha256)",
                    "Current: \(!envelope.outdatedForCurrentTopic)",
                ].joined(separator: "\n"),
                format: format,
                budgetBytes: budgetBytes,
                root: root
            )
            return
        }
        if kind != "observation", kind != "assessment", let stored = events.first {
            try emitOpportunityEnvelope(
                stored.value,
                human: "Event \(stored.value.payload.id)\nTopic: \(stored.value.payload.topic)\nKind: \(stored.value.payload.kind.rawValue)\nContent SHA-256: \(stored.sha256)",
                format: format,
                budgetBytes: budgetBytes,
                root: root
            )
            return
        }
        throw OpportunityDocumentError.invalidDocument(
            "no opportunity artifact matches '\(identifier)'"
        )
    }
}

private struct OpportunitiesReportCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "report",
        abstract: "Report independent evidence dimensions for one explicit topic"
    )

    @Option(name: .long) var topic: String
    @Option(name: .long, help: "Output format (markdown|json|agent)")
    var format = "markdown"
    @Option(name: .long) var output: String?
    @Option(name: .long) var budgetBytes = 12_000

    func validate() throws {
        try validateOpportunityFormat(format, allowed: ["markdown", "json", "agent"])
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
    }

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let report = try ledger.report(topic: topic)
        let rendered: String
        switch format.lowercased() {
        case "markdown": rendered = OpportunityReporter().markdown(report)
        case "json": rendered = try opportunityJSON(report)
        case "agent":
            rendered = try BoundedReportWriter().render(
                report,
                budgetBytes: budgetBytes,
                projectRoot: root
            )
        default: throw ValidationError("unsupported format")
        }
        guard let output else {
            print(rendered, terminator: rendered.hasSuffix("\n") ? "" : "\n")
            return
        }
        try ledger.writeReport(
            Data(rendered.utf8),
            to: opportunityResolve(output, root: root)
        )
    }
}

private struct OpportunitiesScaffoldCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scaffold",
        abstract: "Render a read-only recipe-authoring checklist from an immutable assessment",
        discussion: "This command never creates Swift source, acceptance fixtures, recipes, approvals, or registry entries."
    )

    @Argument(help: "Assessment human ID or canonical SHA-256")
    var assessment: String
    @Option(name: .long, help: "Output format (markdown|json|agent)")
    var format = "markdown"
    @Option(name: .long, help: "Optional .md or .json path beneath .swiftassist/opportunities/reports")
    var output: String?
    @Option(name: .long) var budgetBytes = 12_000

    func validate() throws {
        try validateOpportunityFormat(format, allowed: ["markdown", "json", "agent"])
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
    }

    func run() throws {
        let root = opportunityCurrentRoot()
        let ledger = try opportunityLedger(root)
        let stored = try ledger.assessment(identifier: assessment)
        let snapshot = try ledger.snapshot()
        let checklist = try OpportunityReporter().authoringChecklist(
            assessment: stored,
            snapshot: snapshot
        )
        let rendered: String
        switch format.lowercased() {
        case "markdown": rendered = OpportunityReporter().markdown(checklist)
        case "json": rendered = try opportunityJSON(checklist)
        case "agent":
            rendered = try BoundedReportWriter().render(
                checklist,
                budgetBytes: budgetBytes,
                projectRoot: root
            )
        default: throw ValidationError("unsupported format")
        }
        guard let output else {
            print(rendered, terminator: rendered.hasSuffix("\n") ? "" : "\n")
            return
        }
        try ledger.writeReport(
            Data(rendered.utf8),
            to: opportunityResolve(output, root: root)
        )
    }
}

private func emitOpportunityEnvelope<T: Encodable>(
    _ value: T,
    human: String,
    format: String,
    budgetBytes: Int,
    root: URL
) throws {
    switch format.lowercased() {
    case "human": print(human)
    case "json": print(try opportunityJSON(value), terminator: "")
    case "agent":
        print(
            try BoundedReportWriter().render(
                value,
                budgetBytes: budgetBytes,
                projectRoot: root
            ),
            terminator: ""
        )
    default: throw ValidationError("unsupported format")
    }
}

private func validateOpportunityFormat(_ format: String, allowed: Set<String>) throws {
    guard allowed.contains(format.lowercased()) else {
        throw ValidationError("--format must be one of: \(allowed.sorted().joined(separator: ", ")).")
    }
}

func opportunityCurrentRoot() -> URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
}

func opportunityResolve(_ path: String, root: URL) -> URL {
    URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
}

private func opportunityEnsureDirectory(_ directory: URL, projectRoot: URL) throws {
    let root = projectRoot.resolvingSymlinksInPath().standardizedFileURL
    let target = directory.standardizedFileURL
    guard target.path.hasPrefix(root.path + "/") else {
        throw OpportunityDocumentError.unsafePath(target.path)
    }
    let relative = String(target.path.dropFirst(root.path.count + 1))
    var current = root
    for component in relative.split(separator: "/") {
        current.appendPathComponent(String(component), isDirectory: true)
        if FileManager.default.fileExists(atPath: current.path) {
            let values = try current.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            )
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw OpportunityDocumentError.unsafePath(current.path)
            }
        } else {
            try FileManager.default.createDirectory(
                at: current,
                withIntermediateDirectories: false
            )
        }
    }
}

func opportunityWriteImmutableData(
    _ data: Data,
    to outputURL: URL,
    projectRoot: URL
) throws {
    try opportunityEnsureDirectory(
        outputURL.deletingLastPathComponent(),
        projectRoot: projectRoot
    )
    if FileManager.default.fileExists(atPath: outputURL.path) {
        try opportunityRequireRegularNonSymlink(outputURL)
        guard try FileContentVerifier.contentsOfFile(at: outputURL, equalTo: data) else {
            throw OpportunityDocumentError.ledgerConflict(
                "immutable artifact already exists with different bytes"
            )
        }
        return
    }
    let staging = outputURL.deletingLastPathComponent().appendingPathComponent(
        ".\(outputURL.lastPathComponent).\(UUID().uuidString).staging"
    )
    defer {
        // best-effort: the unique staging inode is never an authoritative artifact
        try? FileManager.default.removeItem(at: staging)
    }
    try data.write(to: staging, options: .atomic)
    do {
        try FileManager.default.linkItem(at: staging, to: outputURL)
    } catch CocoaError.fileWriteFileExists {
        try opportunityRequireRegularNonSymlink(outputURL)
        guard try FileContentVerifier.contentsOfFile(at: outputURL, equalTo: data) else {
            throw OpportunityDocumentError.ledgerConflict(
                "immutable artifact already exists with different bytes"
            )
        }
    }
}

private func opportunityRequireRegularNonSymlink(_ url: URL) throws {
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true else {
        throw OpportunityDocumentError.unsafePath(url.path)
    }
}

func opportunityLedger(_ root: URL) throws -> OpportunityLedger {
    let registry = try TransformationRegistry.discover(in: root)
    return OpportunityLedger(
        projectRoot: root,
        evidenceResolver: OpportunityEvidenceResolver(registry: registry)
    )
}

func opportunityJSON<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    return String(decoding: try encoder.encode(value), as: UTF8.self) + "\n"
}
