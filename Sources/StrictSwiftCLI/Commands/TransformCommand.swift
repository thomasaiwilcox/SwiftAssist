import ArgumentParser
import Foundation
import SwiftAssistCore

struct TransformCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "transform",
        abstract: "Plan, verify and atomically apply deterministic engineering recipes",
        subcommands: [
            TransformRecipesCommand.self,
            TransformExplainRecipeCommand.self,
            TransformPlanCommand.self,
            TransformExplainCommand.self,
            TransformApplyCommand.self,
            TransformVerifyCommand.self,
            TransformSuitePlanCommand.self,
            TransformConflictsCommand.self,
            TransformRecoverCommand.self,
        ]
    )
}

private struct TransformRecipesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recipes",
        abstract: "Render the canonical transformation recipe registry"
    )
    @Option(name: .long) var format = "json"
    @Option(name: .long) var output: String?
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long, help: "Limit built-in recipes to a capability domain (ownership-memory)")
    var domain: String?

    func run() throws {
        let root = currentRoot()
        let registry = try TransformationRegistry.discover(in: root)
        let selectedIDs: Set<String>?
        if let domain {
            guard domain == "ownership-memory" else {
                throw ValidationError("Unknown domain '\(domain)'. Expected ownership-memory.")
            }
            selectedIDs = TransformationRegistry.ownershipMemoryRecipeIDs
        } else {
            selectedIDs = nil
        }
        let descriptors = selectedIDs.map { selected in
            registry.descriptors.filter { selected.contains($0.versionedID) }
        } ?? registry.descriptors
        let rendered: String
        switch format.lowercased() {
        case "json":
            rendered = try encodeJSON(
                RecipeRegistryReport(
                    schemaVersion: 1,
                    format: "swiftassist-transformation-registry",
                    registrySHA256: registry.fingerprint,
                    recipes: descriptors
                )
            )
        case "agent":
            rendered = try BoundedReportWriter().render(
                RecipeRegistryReport(
                    schemaVersion: 1,
                    format: "swiftassist-transformation-registry",
                    registrySHA256: registry.fingerprint,
                    recipes: descriptors
                ),
                budgetBytes: budgetBytes,
                projectRoot: currentRoot()
            )
        case "markdown":
            rendered = selectedIDs.map { registry.markdownReference(only: $0) }
                ?? registry.markdownReference
        default:
            throw ValidationError("Unknown format '\(format)'. Expected json, agent, or markdown.")
        }
        try emit(rendered, output: output)
    }
}

private struct TransformExplainRecipeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "explain-recipe")
    @Argument var recipe: String

    func run() throws {
        let registry = try TransformationRegistry.discover(in: currentRoot())
        guard let descriptor = registry.descriptor(for: recipe) else {
            throw TransformationError.unknownRecipe(recipe)
        }
        print("Recipe: \(descriptor.versionedID)")
        print("Class: \(descriptor.transformationClass.rawValue)")
        print("Default assessment: \(descriptor.defaultAssessment.rawValue)")
        print("Change contract: \(descriptor.verificationContract.changeContract.rawValue)")
        print("Summary: \(descriptor.summary)")
        print("Required capabilities: \(descriptor.requiredPlanningCapabilities.map(\.rawValue).sorted().joined(separator: ", "))")
        print("Ownership: \(descriptor.supportedOwnershipModes.map(\.rawValue).sorted().joined(separator: ", "))")
        print("\nIntent example:\n\(descriptor.intentExample)")
    }
}

private struct TransformPlanCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "plan",
        abstract: "Compile typed intent into a saved content-addressed plan bundle"
    )
    @Argument(help: "YAML or JSON transformation intent") var intent: String
    @Option(name: .long, help: "Saved plan path; defaults to .swiftassist/runs/INTENT_ID/plan.json")
    var output: String?
    @Option(name: .long, parsing: .unconditionalSingleValue, help: "Limit workspace discovery to a file or directory")
    var path: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func run() async throws {
        let root = currentRoot()
        let intentURL = URL(fileURLWithPath: intent, relativeTo: root).standardizedFileURL
        let loaded = try TransformationIntent.load(from: intentURL)
        let planURL = output.map {
            URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
        } ?? root.appendingPathComponent(".swiftassist/runs/\(loaded.id)/plan.json")
        let paths = path.map { URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL }
        let registry = try TransformationRegistry.discover(in: root)
        let (plan, summary) = try await TransformationEngine(registry: registry).plan(
            intentURL: intentURL,
            projectRoot: root,
            outputPlanURL: planURL,
            paths: paths
        )
        switch format.lowercased() {
        case "agent":
            print(
                try BoundedReportWriter().render(
                    summary,
                    budgetBytes: budgetBytes,
                    projectRoot: root
                ),
                terminator: ""
            )
        case "json": print(try encodeJSON(plan), terminator: "")
        case "human": print(humanSummary(summary))
        default: throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
    }
}

private struct TransformExplainCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "explain",
        abstract: "Explain one operation, decision, approval or typed gap in a saved plan"
    )
    @Argument var identifier: String
    @Option(name: .long) var plan: String

    func run() throws {
        let planValue = try TransformationEngine.readPlan(
            from: URL(fileURLWithPath: plan, relativeTo: currentRoot()).standardizedFileURL
        )
        try planValue.validateContract()
        let registry = try TransformationRegistry.discover(in: currentRoot())
        guard let explanation = TransformationEngine(registry: registry).explain(identifier: identifier, in: planValue) else {
            throw ValidationError("No operation, decision, approval or gap named '\(identifier)' exists in the plan.")
        }
        print(explanation)
    }
}

private struct TransformApplyCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "apply",
        abstract: "Verify a saved plan in shadow and publish it atomically"
    )
    @Argument var plan: String
    @Option(name: .long, parsing: .unconditionalSingleValue) var approve: [String] = []
    @Option(name: .long, help: "Proof output; defaults beside the plan") var proofOutput: String?
    @Flag(name: .long, help: "Permit SwiftPM dependency resolution to use the network during verification")
    var allowNetworkPackageResolution = false

    func run() async throws {
        let root = currentRoot()
        let planURL = URL(fileURLWithPath: plan, relativeTo: root).standardizedFileURL
        let proofURL = proofOutput.map {
            URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
        } ?? planURL.deletingLastPathComponent().appendingPathComponent("proof.json")
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let provenance = Dictionary(uniqueKeysWithValues: Set(approve).map {
            ($0, "explicit CLI --approve at \(timestamp)")
        })
        let registry = try TransformationRegistry.discover(in: root)
        let proof = try await TransformationEngine(registry: registry).verifyAndApply(
            planURL: planURL,
            projectRoot: root,
            approvals: Set(approve),
            approvalProvenance: provenance,
            allowNetworkPackageResolution: allowNetworkPackageResolution,
            swiftAssistExecutable: URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        )
        try FileManager.default.createDirectory(at: proofURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encodedData(proof).write(to: proofURL, options: .atomic)
        if proof.status == .failed {
            for check in proof.checks where check.status == .failed {
                FileHandle.standardError.write(Data("Verification failed [\(check.name)]: \(check.detail)\n".utf8))
            }
            throw ExitCode.failure
        }
        print("Applied \(proof.appliedOperations.count) operation(s); proof: \(proofURL.path)")
    }
}

private struct TransformVerifyCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "verify",
        abstract: "Verify managed source is reproducible and drift-free"
    )
    @Flag(name: .long) var managed = false
    @Option(name: .long) var intents: String?
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func run() async throws {
        guard managed else { throw ValidationError("Specify --managed.") }
        let root = currentRoot()
        let directory: URL
        if let intents {
            directory = URL(fileURLWithPath: intents, relativeTo: root).standardizedFileURL
        } else {
            let modern = root.appendingPathComponent(".swiftassist/intents")
            let legacy = root.appendingPathComponent(".strictswift/intents")
            directory = FileManager.default.fileExists(atPath: modern.path) ? modern : legacy
        }
        let registry = try TransformationRegistry.discover(in: root)
        let summaries = try await TransformationEngine(registry: registry).verifyManaged(
            intentsDirectory: directory,
            projectRoot: root
        )
        let drift = summaries.filter { $0.operationCount > 0 || $0.status == .blocked || $0.status == .decisionsRequired }
        let report = ManagedVerificationReport(
            schemaVersion: 1,
            format: "agent-managed-verification",
            intentCount: summaries.count,
            driftCount: drift.count,
            results: summaries
        )
        switch format.lowercased() {
        case "human":
            print("Managed intents: \(summaries.count); drift/blockers: \(drift.count)")
            drift.forEach { print("  - \($0.intentID): \($0.status.rawValue), \($0.operationCount) operation(s)") }
        case "json":
            print(try encodeJSON(report), terminator: "")
        case "agent":
            print(
                try BoundedReportWriter().render(
                    report,
                    budgetBytes: budgetBytes,
                    projectRoot: root
                ),
                terminator: ""
            )
        default:
            throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
        if !drift.isEmpty { throw ExitCode.failure }
    }
}

private struct TransformRecoverCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recover",
        abstract: "Recover an interrupted atomic transformation publication"
    )
    func run() throws {
        if try TransformationEngine().recover(projectRoot: currentRoot()) {
            print("Recovered the interrupted SwiftAssist transformation campaign.")
        } else {
            print("No interrupted SwiftAssist transformation campaign was found.")
        }
    }
}

private struct TransformSuitePlanCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "suite-plan",
        abstract: "Plan a versioned intent set across multiple repositories without applying it"
    )
    @Argument var manifest: String
    @Option(name: .long) var outputRoot = ".swiftassist/suite-runs"
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func run() async throws {
        let root = currentRoot()
        let result = try await TransformationCoordinator().planSuite(
            manifestURL: URL(fileURLWithPath: manifest, relativeTo: root).standardizedFileURL,
            outputRoot: URL(fileURLWithPath: outputRoot, relativeTo: root).standardizedFileURL
        )
        switch format.lowercased() {
        case "human":
            print("Suite \(result.suiteID): \(result.intentCount) intent(s), \(result.blockedCount) blocked, \(result.conflicts.conflicts.count) conflict(s)")
        case "json":
            print(try encodeJSON(result), terminator: "")
        case "agent":
            print(
                try BoundedReportWriter().render(
                    result,
                    budgetBytes: budgetBytes,
                    projectRoot: root
                ),
                terminator: ""
            )
        default:
            throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
    }
}

private struct TransformConflictsCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "conflicts",
        abstract: "Detect path and symbol overlap between saved plans"
    )
    @Argument var plans: [String]
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func run() throws {
        guard plans.count >= 2 else { throw ValidationError("Provide at least two saved plans.") }
        let root = currentRoot()
        let decoded = try plans.map {
            try TransformationEngine.readPlan(
                from: URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
            )
        }
        let report = TransformationCoordinator().conflicts(in: decoded)
        switch format.lowercased() {
        case "human":
            print("Plans: \(report.planCount); conflicts: \(report.conflicts.count)")
            for conflict in report.conflicts {
                print("  - \(conflict.firstIntentID) ↔ \(conflict.secondIntentID)")
                conflict.overlappingPaths.forEach { print("      path: \($0)") }
                conflict.overlappingSymbols.forEach { print("      symbol: \($0)") }
            }
        case "json":
            print(try encodeJSON(report), terminator: "")
        case "agent":
            print(
                try BoundedReportWriter().render(
                    report,
                    budgetBytes: budgetBytes,
                    projectRoot: root
                ),
                terminator: ""
            )
        default:
            throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
        if !report.conflicts.isEmpty { throw ExitCode.failure }
    }
}

private struct RecipeRegistryReport: Encodable {
    let schemaVersion: Int
    let format: String
    let registrySHA256: String
    let recipes: [TransformationDescriptor]
}

private struct ManagedVerificationReport: Encodable {
    let schemaVersion: Int
    let format: String
    let intentCount: Int
    let driftCount: Int
    let results: [TransformationPlanSummary]
}

private func currentRoot() -> URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
}

private func encodedData<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    return try encoder.encode(value)
}

private func encodeJSON<T: Encodable>(_ value: T) throws -> String {
    String(decoding: try encodedData(value), as: UTF8.self) + "\n"
}

private func emit(_ rendered: String, output: String?) throws {
    if let output {
        let url = URL(fileURLWithPath: output, relativeTo: currentRoot()).standardizedFileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rendered.write(to: url, atomically: true, encoding: .utf8)
    } else {
        print(rendered, terminator: rendered.hasSuffix("\n") ? "" : "\n")
    }
}

private func humanSummary(_ summary: TransformationPlanSummary) -> String {
    var lines = [
        "Intent: \(summary.intentID)",
        "Recipe: \(summary.recipe)",
        "Status: \(summary.status.rawValue)",
        "Operations: \(summary.operationCount)",
        "Plan: \(summary.planArtifact)",
        "Plan SHA-256: \(summary.planSHA256)",
    ]
    lines.append(contentsOf: summary.changedFiles.map { "  - \($0)" })
    lines.append(contentsOf: summary.decisions.map { "Decision required [\($0.id)]: \($0.prompt)" })
    lines.append(contentsOf: summary.approvals.map { "Approval required [\($0.id)]: \($0.reason)" })
    lines.append(contentsOf: summary.blockers.map { "Blocked: \($0)" })
    lines.append(contentsOf: summary.gaps.map {
        "Gap [\($0.id)] \($0.category.rawValue): \($0.summary)"
    })
    return lines.joined(separator: "\n")
}
