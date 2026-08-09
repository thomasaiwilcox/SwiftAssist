import ArgumentParser
import Foundation
import SwiftAssistCore

struct RecomposeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recompose",
        abstract: "Plan and verify deterministic multi-file source recomposition",
        subcommands: [
            RecomposePlanCommand.self,
            RecomposeExplainCommand.self,
            RecomposeApplyCommand.self,
            RecomposeRecoverCommand.self,
        ]
    )
}

private struct RecomposePlanCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "plan",
        abstract: "Create a read-only source-family recomposition plan"
    )

    @Argument(help: "Files or directories to inspect")
    var paths: [String] = ["Sources/", "Tests/"]

    @Option(name: .long, help: "Output format (human|json|agent)")
    var format: String = "human"

    @Option(name: .long, help: "Write the plan to this path")
    var output: String?

    @Option(name: .long, help: "Path to schema-v2 configuration")
    var config: String?

    @Option(name: .long, help: "Authoritative target name for the supplied paths")
    var targetName: String?

    @Option(name: .long, help: "Authoritative source role (production|test)")
    var sourceRole: String?

    func run() async throws {
        guard ["human", "json", "agent"].contains(format.lowercased()) else {
            throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
        let root = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath
        ).standardizedFileURL
        let effectiveConfiguration = try loadRecompositionConfiguration(
            configPath: config,
            projectRoot: root
        )
        let role: SourceRole?
        if let sourceRole {
            guard let parsed = SourceRole(rawValue: sourceRole.lowercased()) else {
                throw ValidationError("Unknown source role '\(sourceRole)'.")
            }
            role = parsed
        } else {
            role = nil
        }
        if targetName != nil, role == nil {
            throw ValidationError("--target-name requires --source-role.")
        }
        let requestedURLs = paths.map {
            URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
        }
        let missingPaths = zip(paths, requestedURLs).compactMap { path, url in
            FileManager.default.fileExists(atPath: url.path) ? nil : path
        }
        guard missingPaths.isEmpty else {
            throw ValidationError(
                "Requested planning path(s) do not exist: \(missingPaths.sorted().joined(separator: ", "))."
            )
        }
        let plan = try await RecompositionEngine().plan(
            paths: requestedURLs,
            projectRoot: root,
            configuration: effectiveConfiguration,
            targetName: targetName,
            sourceRole: role
        )
        let rendered: String
        switch format.lowercased() {
        case "json", "agent":
            rendered = try encodeRecompositionJSON(plan)
        default:
            rendered = renderHumanPlan(plan)
        }
        if let output {
            try writeRecompositionOutput(rendered, to: output, projectRoot: root)
        } else {
            print(rendered, terminator: rendered.hasSuffix("\n") ? "" : "\n")
        }
    }
}

private struct RecomposeExplainCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "explain",
        abstract: "Explain one family from a saved plan"
    )

    @Argument(help: "Stable family ID")
    var familyID: String

    @Option(name: .long, help: "Saved recomposition plan")
    var plan: String

    func run() throws {
        let recompositionPlan = try decodeRecompositionPlan(at: plan)
        try recompositionPlan.validateContract()
        guard let family = recompositionPlan.families.first(where: {
            $0.id == familyID
        }) else {
            throw RecompositionError.familyNotFound(familyID)
        }
        print("Family: \(family.id)")
        print("Owner: \(family.owner)")
        print("Assessment: \(family.assessment.rawValue)")
        print("Target: \(family.target) (\(family.sourceRole.rawValue))")
        print("Module: \(family.module)")
        print("Topology: \(family.topologyProvenance.rawValue)")
        print("Destination: \(family.destination)")
        print("Members: \(family.members.count)")
        print(
            "Traversal: \(family.metrics.sourceFileCountBefore) → " +
                "\(family.metrics.sourceFileCountAfter) files"
        )
        if !family.evidence.isEmpty {
            print("\nEvidence:")
            family.evidence.forEach { print("  - \($0)") }
        }
        if !family.cautions.isEmpty {
            print("\nCautions:")
            family.cautions.forEach { print("  - \($0)") }
        }
        if !family.blockers.isEmpty {
            print("\nBlockers/protections:")
            family.blockers.forEach { print("  - \($0)") }
        }
        print("\nMembers:")
        family.members.forEach { print("  - \($0.path) [\($0.sha256.prefix(12))]") }
        if family.operationIDs.isEmpty {
            print("\nNo mechanical operations are attached to this family.")
        } else {
            print("\nOperations:")
            family.operationIDs.forEach { print("  - \($0)") }
        }
    }
}

private struct RecomposeApplyCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "apply",
        abstract: "Verify a saved plan in a shadow workspace and publish atomically"
    )

    @Argument(help: "Saved recomposition plan")
    var plan: String

    @Option(
        name: .long,
        parsing: .unconditionalSingleValue,
        help: "Select one family; repeat for multiple families"
    )
    var family: [String] = []

    @Option(
        name: .long,
        parsing: .unconditionalSingleValue,
        help: "Approve one review family; repeat for multiple approvals"
    )
    var approve: [String] = []

    @Option(name: .long, help: "Required proof-bundle output path")
    var proofOutput: String

    @Option(name: .long, help: "Path to schema-v2 configuration")
    var config: String?

    @Flag(
        name: .long,
        help: "Permit SwiftPM to resolve or download packages during verification"
    )
    var allowNetworkPackageResolution = false

    func run() async throws {
        let root = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath
        ).standardizedFileURL
        let recompositionPlan = try decodeRecompositionPlan(at: plan)
        let effectiveConfiguration = try loadRecompositionConfiguration(
            configPath: config,
            projectRoot: root
        )
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let provenance = Dictionary(uniqueKeysWithValues: Set(approve).map {
            ($0, "explicit CLI --approve at \(timestamp)")
        })
        let proof = try await RecompositionEngine().verifyAndApply(
            recompositionPlan,
            projectRoot: root,
            configuration: effectiveConfiguration,
            familyIDs: family.isEmpty ? nil : Set(family),
            approvedReviewFamilyIDs: Set(approve),
            approvalProvenance: provenance,
            allowNetworkPackageResolution: allowNetworkPackageResolution
        )
        try writeRecompositionOutput(
            try encodeRecompositionJSON(proof),
            to: proofOutput,
            projectRoot: root
        )
        if proof.status == .failed {
            let failed = proof.checks.filter { $0.status == .failed }
            for check in failed {
                FileHandle.standardError.write(
                    Data("Verification failed [\(check.name)]: \(check.detail)\n".utf8)
                )
            }
            throw ExitCode.failure
        }
        print(
            "Applied \(proof.appliedOperations.count) operation(s); proof: \(proofOutput)"
        )
    }
}

private struct RecomposeRecoverCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recover",
        abstract: "Restore exact original bytes after an interrupted publication"
    )

    func run() throws {
        let root = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath
        ).standardizedFileURL
        if try RecompositionEngine().recover(projectRoot: root) {
            print("Recovered the interrupted recomposition campaign.")
        } else {
            print("No interrupted recomposition campaign was found.")
        }
    }
}

private func loadRecompositionConfiguration(
    configPath: String?,
    projectRoot: URL
) throws -> Configuration {
    let url = configPath.map {
        URL(fileURLWithPath: $0, relativeTo: projectRoot).standardizedFileURL
    } ?? Configuration.discover(in: projectRoot)
    return try Configuration.load(from: url, profile: .standard)
}

private func decodeRecompositionPlan(at path: String) throws -> RecompositionPlan {
    let data = try BoundedFileReader.read(
        from: URL(fileURLWithPath: path),
        maximumBytes: StructuredDocumentLimits.evidenceOrState
    )
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(RecompositionPlan.self, from: data)
}

private func encodeRecompositionJSON<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(value)
    return String(decoding: data, as: UTF8.self) + "\n"
}

private func writeRecompositionOutput(
    _ output: String,
    to path: String,
    projectRoot: URL
) throws {
    let url = URL(
        fileURLWithPath: path,
        relativeTo: projectRoot
    ).standardizedFileURL
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try output.write(to: url, atomically: true, encoding: .utf8)
}

private func renderHumanPlan(_ plan: RecompositionPlan) -> String {
    let counts = Dictionary(grouping: plan.families, by: \.assessment)
        .mapValues(\.count)
    var lines = [
        "SwiftAssist recomposition plan (schema \(plan.schema))",
        "Sources: \(plan.sources.count)",
        "Families: \(plan.families.count)",
        "  automatic: \(counts[.automatic, default: 0])",
        "  review: \(counts[.review, default: 0])",
        "  protected: \(counts[.protected, default: 0])",
        "  blocked: \(counts[.blocked, default: 0])",
    ]
    for family in plan.families {
        lines.append("")
        lines.append("[\(family.assessment.rawValue)] \(family.id)")
        lines.append(
            "  \(family.owner): \(family.members.count) files → \(family.destination)"
        )
        lines.append(
            "  target \(family.target), traversal -\(family.metrics.traversalReduction), output \(family.metrics.destinationLinesAfter) lines"
        )
        family.cautions.forEach { lines.append("  caution: \($0)") }
        family.blockers.forEach { lines.append("  blocker: \($0)") }
    }
    if !plan.warnings.isEmpty {
        lines.append("")
        plan.warnings.forEach { lines.append("Warning: \($0)") }
    }
    return lines.joined(separator: "\n") + "\n"
}
