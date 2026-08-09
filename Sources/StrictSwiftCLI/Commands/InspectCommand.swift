import ArgumentParser
import Foundation
import SwiftAssistCore

struct InspectCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "inspect",
        abstract: "Query compact, evidence-labelled repository intelligence",
        subcommands: [
            InspectSymbolCommand.self,
            InspectReferencesCommand.self,
            InspectConstructionSitesCommand.self,
            InspectConformersCommand.self,
            InspectRepresentationsCommand.self,
            InspectTestsCommand.self,
            InspectImpactCommand.self,
            InspectContextCommand.self,
            InspectProvenanceCommand.self,
            InspectOwnershipCommand.self,
            InspectRetentionCommand.self,
            InspectMemoryCommand.self,
            InspectCopiesCommand.self,
            InspectAllocationCommand.self,
            InspectUnsafeBoundariesCommand.self,
        ]
    )
}

protocol WorkspaceInspectionCommand {
    var paths: [String] { get }
    var format: String { get }
    var budgetBytes: Int { get }
    var maxItems: Int { get }
}

extension WorkspaceInspectionCommand {
    func validateOptions() throws {
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
        guard maxItems > 0 else {
            throw ValidationError("--max-items must be greater than zero.")
        }
        guard ["human", "json", "agent"].contains(format.lowercased()) else {
            throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
    }

    func snapshot() async throws -> WorkspaceSnapshot {
        try validateOptions()
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .standardizedFileURL
        let configuration = try Configuration.discoverAndLoad(in: root)
        let urls = paths.map {
            URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
        }
        return try await WorkspaceLoader().load(
            paths: urls,
            projectRoot: root,
            configuration: configuration
        )
    }

    func render<T: Encodable>(_ value: T, human: () -> String) throws {
        try validateOptions()
        switch format.lowercased() {
        case "human":
            let complete = human() + "\n"
            if complete.utf8.count <= budgetBytes {
                print(complete, terminator: "")
            } else {
                let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .standardizedFileURL
                let artifact = try BoundedReportWriter().persist(value, projectRoot: root)
                let notice = "Output exceeded the byte budget. Complete JSON: \(artifact.path)\n"
                guard notice.utf8.count <= budgetBytes else {
                    throw WorkspaceError.invalidReportBudget(budgetBytes)
                }
                print(notice, terminator: "")
            }
        case "json", "agent":
            let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .standardizedFileURL
            print(
                try BoundedReportWriter().render(
                    value,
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

private struct InspectSymbolCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(commandName: "symbol")
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20

    func run() async throws {
        let snapshot = try await snapshot()
        let declarations = Array(snapshot.index.declarations(matching: subject).prefix(maxItems))
        let report = InspectionListReport(
            query: subject,
            kind: "declarations",
            completeness: .authoritative,
            declarations: declarations
        )
        try render(report) {
            declarations.map { "\($0.qualifiedName) [\($0.kind.rawValue)] — \($0.path):\($0.line)\n  \($0.signature)" }
                .joined(separator: "\n")
        }
    }
}

private struct InspectReferencesCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(commandName: "references")
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    func run() async throws {
        let values = Array((try await snapshot()).index.references(to: subject).prefix(maxItems))
        try render(InspectionReferenceReport(query: subject, kind: "references", references: values)) {
            values.map { "\($0.expression) — \($0.path):\($0.line):\($0.column)" }.joined(separator: "\n")
        }
    }
}

private struct InspectConstructionSitesCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(commandName: "construction-sites")
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    func run() async throws {
        let values = Array((try await snapshot()).index.constructionSites(of: subject).prefix(maxItems))
        try render(InspectionReferenceReport(query: subject, kind: "construction-sites", references: values)) {
            values.map { "\($0.expression) — \($0.path):\($0.line):\($0.column)" }.joined(separator: "\n")
        }
    }
}

private struct InspectConformersCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(commandName: "conformers")
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    func run() async throws {
        let values = Array((try await snapshot()).index.conformers(of: subject).prefix(maxItems))
        try render(InspectionConformanceReport(query: subject, conformances: values)) {
            values.map { "\($0.typeName) — \($0.path):\($0.line)" }.joined(separator: "\n")
        }
    }
}

private struct InspectRepresentationsCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(commandName: "representations")
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    func run() async throws {
        let snapshot = try await snapshot()
        let registry = try RepresentationRegistry.discover(in: snapshot.projectRoot)
        let family = registry?.family(matching: subject)
        let packet = ImpactAnalyzer().inspect(
            subject: subject,
            in: snapshot,
            maximumItemsPerGroup: maxItems
        )
        let candidates = packet.groups.filter { $0.name == "representation-candidates" }
        let report = InspectionRepresentationReport(
            query: subject,
            declaredFamily: family,
            declaredCompleteness: family == nil ? .unavailable : .authoritative,
            syntaxCandidates: candidates
        )
        try render(report) {
            var lines: [String] = []
            if let family {
                lines.append("Declared family \(family.id): \(family.canonical.symbol)")
                lines.append(contentsOf: family.projections.map {
                    "  - \($0.symbol) [\($0.policy.rawValue)]"
                })
            } else {
                lines.append("No declared representation family for \(subject).")
            }
            lines.append(contentsOf: candidates.flatMap(\.items).map { "Candidate: \($0)" })
            return lines.joined(separator: "\n")
        }
    }
}

private struct InspectTestsCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(commandName: "tests-for")
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    func run() async throws { try await renderImpact(subject: subject, group: "related-tests", command: self) }
}

private struct InspectImpactCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(commandName: "impact")
    @Argument(help: "Symbol to inspect. Intent-file impact is also available through 'transform plan'.")
    var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    func run() async throws {
        let packet = ImpactAnalyzer().inspect(
            subject: subject,
            in: try await snapshot(),
            maximumItemsPerGroup: maxItems
        )
        try render(packet) { humanImpact(packet) }
    }
}

private struct InspectContextCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(commandName: "context")
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    @Option(name: .long, help: "Include an explicit swiftassist-feature-specification in the context packet")
    var specification: String?
    @Option(name: .long, help: "Override the discovered SwiftAssist memory policy")
    var memoryPolicy: String?
    @Option(name: .long, help: "Validated shared semantic workspace evidence overlay")
    var workspaceEvidence: String?
    func run() async throws {
        let snapshot = try await snapshot()
        let loadedMemoryPolicy: LoadedMemoryPolicy?
        if let memoryPolicy {
            loadedMemoryPolicy = try MemoryPolicyLoader.load(
                from: URL(
                    fileURLWithPath: memoryPolicy,
                    relativeTo: snapshot.projectRoot
                ).standardizedFileURL,
                projectRoot: snapshot.projectRoot
            )
        } else {
            loadedMemoryPolicy = try MemoryPolicyLoader.discover(in: snapshot.projectRoot)
        }
        let ownershipPolicy = loadedMemoryPolicy.map {
            OwnershipMemoryPolicyReference(
                path: WorkspaceLoader.relativePath($0.sourceURL, from: snapshot.projectRoot),
                sha256: $0.sourceSHA256,
                normalizedSHA256: $0.normalizedSHA256,
                schemaVersion: $0.sourceSchemaVersion
            )
        }
        let evidenceOverlay = try workspaceEvidence.map {
            try WorkspaceEvidenceOverlayStore.load(
                from: URL(fileURLWithPath: $0, relativeTo: snapshot.projectRoot)
                    .standardizedFileURL,
                expectedSourceSnapshotSHA256: snapshot.sourceSnapshotSHA256
            ).overlay
        } ?? .empty
        let ownershipSnapshot = OwnershipMemorySnapshotBuilder().build(
            from: snapshot,
            overlay: evidenceOverlay,
            lifecycleRoots: loadedMemoryPolicy?.policy.lifecycleRoots ?? [],
            contracts: loadedMemoryPolicy?.normalizedPolicy.contractRegistry ?? .empty
        )
        let packet = ContextAnalyzer().inspect(
            subject: subject,
            in: snapshot,
            ownershipSnapshot: ownershipSnapshot,
            ownershipPolicy: ownershipPolicy,
            maximumItemsPerGroup: maxItems
        )
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
        let spec = try specification.map {
            try ReviewDocumentLoader.loadSpecification(
                from: URL(fileURLWithPath: $0, relativeTo: root).standardizedFileURL
            )
        }
        let policy = try ReviewDocumentLoader.discoverPolicy(in: root)
        let acceptedReviews = try discoverAcceptedReviews(
            subject: subject, root: root, maximumItems: maxItems
        )
        let governed = GovernedContextPacket(
            context: packet,
            specification: spec,
            reviewPolicy: policy,
            acceptedReviews: acceptedReviews,
            proposalReference: ReviewProposalReference(
                relevantSections: [
                    "§1 Executive decision", "§9 Feature specification",
                    "§16.2 Existing integration points",
                ]
            )
        )
        try render(governed) {
            humanContext(packet, specification: spec, policy: policy, acceptedReviews: acceptedReviews)
        }
    }
}

private struct InspectProvenanceCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(
        commandName: "provenance",
        abstract: "Explain source identity and available change lineage for a symbol"
    )
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20

    func run() async throws {
        let snapshot = try await snapshot()
        let values = Array(snapshot.index.declarations(matching: subject).prefix(maxItems))
        let lineage = try discoverLineage(subject: subject, root: snapshot.projectRoot, maximumItems: maxItems)
        let packet = ProvenanceInspectionPacket(
            subject: subject,
            declarations: values,
            classifications: values.map { declaration in
                lineage.contains {
                    $0.kind == "transformation-plan" && $0.affectedPaths.contains(declaration.path)
                }
                    ? "validated-transformation-lineage"
                    : "unclassified"
            },
            lineageArtifacts: lineage,
            proposalReference: ReviewProposalReference(
                relevantSections: ["§14 Provenance and lineage", "§15 Evidence and gating"]
            ),
            limitations: [
                "Source hashes and locations are deterministic.",
                "Only schema-valid saved transformation plans and matching proofs are linked.",
                "Authorship and original product intent are unproven unless a validated artifact records them.",
            ]
        )
        try render(packet) {
            values.isEmpty
                ? "No declaration named \(subject) was found."
                : values.map { "\($0.qualifiedName) — \($0.path):\($0.line) [\($0.sha256)]" }.joined(separator: "\n")
        }
    }
}

private struct GovernedContextPacket: Encodable {
    let schemaVersion = 2
    let format = "agent-governed-context"
    let context: ContextPacket
    let specification: FeatureSpecification?
    let reviewPolicy: ReviewPolicy?
    let acceptedReviews: [ReviewContextArtifact]
    let proposalReference: ReviewProposalReference
}

private struct ReviewContextArtifact: Encodable {
    let path: String
    let sha256: String
    let candidateSnapshotSHA256: String
    let relevantSymbols: [String]
}

private struct ProvenanceInspectionPacket: Encodable {
    let schemaVersion = 1
    let format = "swiftassist-provenance"
    let subject: String
    let declarations: [IndexedDeclaration]
    let classifications: [String]
    let lineageArtifacts: [ProvenanceLineageArtifact]
    let proposalReference: ReviewProposalReference
    let limitations: [String]
}

private struct ProvenanceLineageArtifact: Encodable {
    let kind: String
    let path: String
    let sha256: String
    let intentID: String?
    let recipe: String?
    let candidateSnapshotSHA256: String?
    let verificationStatus: String?
    let affectedPaths: [String]
}

private func discoverLineage(
    subject: String,
    root: URL,
    maximumItems: Int
) throws -> [ProvenanceLineageArtifact] {
    var plansBySHA: [String: ProvenanceLineageArtifact] = [:]
    var proofData: [(String, Data)] = []
    let decoder = JSONDecoder()
    for directoryName in [".swiftassist", ".strictswift"] {
        let directory = root.appendingPathComponent(directoryName)
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
        ) else { continue }
        for case let url as URL in enumerator where url.pathExtension == "json" {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true, values.isRegularFile == true else { continue }
            let data = try BoundedFileReader.read(
                from: url,
                maximumBytes: StructuredDocumentLimits.evidenceOrState
            )
            if let plan = try? decoder.decode(TransformationPlan.self, from: data),
               (try? plan.validateContract()) != nil {
                let affectedPaths = plan.operations.compactMap { operation -> String? in
                    validatedAffectedPath(operation, subject: subject, root: root)
                }.sorted()
                guard !affectedPaths.isEmpty else { continue }
                let hash = ReviewArtifactIdentity.sha256(data)
                plansBySHA[hash] = ProvenanceLineageArtifact(
                    kind: "transformation-plan",
                    path: WorkspaceLoader.relativePath(url, from: root),
                    sha256: hash,
                    intentID: plan.intentID,
                    recipe: plan.recipe,
                    candidateSnapshotSHA256: plan.sourceSnapshotSHA256,
                    verificationStatus: nil,
                    affectedPaths: affectedPaths
                )
            } else if (try? decoder.decode(TransformationProofBundle.self, from: data)) != nil {
                proofData.append((WorkspaceLoader.relativePath(url, from: root), data))
            } else if let review = try? ReviewArtifactLoader.loadChangeReview(from: url),
                      review.declarations.contains(where: {
                          let identity = $0.after ?? $0.before
                          return identity?.qualifiedName == subject || identity?.qualifiedName.split(separator: ".").last.map(String.init) == subject
                      }) {
                let hash = ReviewArtifactIdentity.sha256(data)
                plansBySHA["review:\(hash)"] = ProvenanceLineageArtifact(
                    kind: "change-review", path: WorkspaceLoader.relativePath(url, from: root),
                    sha256: hash, intentID: nil, recipe: nil,
                    candidateSnapshotSHA256: review.candidateSnapshotSHA256,
                    verificationStatus: review.passed ? "passed" : "failed",
                    affectedPaths: review.declarations.compactMap {
                        let identity = $0.after ?? $0.before
                        guard identity?.qualifiedName == subject ||
                                identity?.qualifiedName.split(separator: ".").last.map(String.init) == subject else {
                            return nil
                        }
                        return identity?.path
                    }.sorted()
                )
            }
        }
    }
    var result = Array(plansBySHA.values)
    for (path, data) in proofData {
        guard let proof = try? decoder.decode(TransformationProofBundle.self, from: data),
              proof.schemaVersion == 1,
              proof.format == "swiftassist-transformation-proof",
              isCanonicalSHA256(proof.planSHA256),
              isCanonicalSHA256(proof.beforeSourceSnapshotSHA256),
              isCanonicalSHA256(proof.afterSourceSnapshotSHA256),
              let plan = plansBySHA[proof.planSHA256],
              let intentID = plan.intentID, proof.intentID == intentID,
              let recipe = plan.recipe, proof.recipe == recipe else { continue }
        result.append(ProvenanceLineageArtifact(
            kind: "transformation-proof",
            path: path,
            sha256: ReviewArtifactIdentity.sha256(data),
            intentID: plan.intentID,
            recipe: plan.recipe,
            candidateSnapshotSHA256: proof.afterSourceSnapshotSHA256,
            verificationStatus: proof.status.rawValue,
            affectedPaths: plan.affectedPaths
        ))
    }
    return Array(result.sorted { ($0.kind, $0.path) < ($1.kind, $1.path) }.prefix(maximumItems))
}

private func validatedAffectedPath(
    _ operation: TransformationOperation,
    subject: String,
    root: URL
) -> String? {
    let affectsSubject = operation.affectedSymbols.contains {
        $0 == subject || $0.split(separator: ".").last.map(String.init) == subject
    }
    guard affectsSubject, operation.kind != .delete,
          let output = operation.outputSHA256,
          let bytes = try? BoundedFileReader.read(
            from: root.appendingPathComponent(operation.path),
            maximumBytes: StructuredDocumentLimits.evidenceOrState
          ),
          ReviewArtifactIdentity.sha256(bytes) == output else { return nil }
    return operation.path
}

private func isCanonicalSHA256(_ value: String) -> Bool {
    value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
}

private func discoverAcceptedReviews(
    subject: String,
    root: URL,
    maximumItems: Int
) throws -> [ReviewContextArtifact] {
    var result: [ReviewContextArtifact] = []
    for directoryName in [".swiftassist/reviews", ".strictswift/reviews"] {
        let directory = root.appendingPathComponent(directoryName)
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
        ) else { continue }
        for case let url as URL in enumerator where url.pathExtension == "json" {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let review = try? ReviewArtifactLoader.loadChangeReview(from: url),
                  review.passed else { continue }
            let symbols = Set(review.declarations.compactMap { ($0.after ?? $0.before)?.qualifiedName })
            guard symbols.contains(where: {
                $0 == subject || $0.split(separator: ".").last.map(String.init) == subject
            }) else { continue }
            result.append(ReviewContextArtifact(
                path: WorkspaceLoader.relativePath(url, from: root),
                sha256: try SHA256Digest.hexDigest(contentsOf: url),
                candidateSnapshotSHA256: review.candidateSnapshotSHA256,
                relevantSymbols: symbols.filter {
                    $0 == subject || $0.split(separator: ".").last.map(String.init) == subject
                }.sorted()
            ))
        }
    }
    return Array(result.sorted { $0.path < $1.path }.prefix(maximumItems))
}

private func humanContext(
    _ packet: ContextPacket,
    specification: FeatureSpecification?,
    policy: ReviewPolicy?,
    acceptedReviews: [ReviewContextArtifact]
) -> String {
    var lines = ["Context for \(packet.subject)"]
    if let specification {
        lines.append("Feature intent: \(specification.feature)")
        lines.append(contentsOf: specification.requirements.map { "Requirement \($0.id): \($0.description)" })
    }
    if let policy {
        lines.append("Review policy: \(policy.patterns.count) patterns, \(policy.exceptions.count) exceptions")
        lines.append(contentsOf: policy.patterns.map { "Pattern \($0.id): exemplars \($0.exemplars.map(\.symbol).joined(separator: ", "))" })
    }
    lines.append(contentsOf: acceptedReviews.map { "Accepted review: \($0.path) [\($0.sha256)]" })
    if let declaration = packet.declaration {
        lines.append("\(declaration.signature) — \(declaration.path):\(declaration.line)")
    }
    lines.append(contentsOf: packet.excerpts.map {
        "\($0.path):\($0.startLine)-\($0.endLine)\n\($0.source)"
    })
    if !packet.recipeCandidates.isEmpty {
        lines.append("Candidate recipes: " + packet.recipeCandidates.map(\.versionedID).joined(separator: ", "))
    }
    if let ownership = packet.ownership {
        lines.append("OWNERSHIP CONTEXT")
        lines.append(contentsOf: ownership.contracts.map {
            "Contract \($0.id): \($0.subject) [\($0.model.rawValue)]"
        })
        lines.append(contentsOf: ownership.forbiddenEscapes.map { "Forbidden escape: " + $0 })
        lines.append(contentsOf: ownership.lifecycleRequirements.map { "Lifecycle: " + $0 })
        lines.append(contentsOf: ownership.requiredEvidence.map { "Required evidence: " + $0 })
        lines.append(contentsOf: ownership.limitations.map { "Ownership limitation: " + $0 })
    }
    lines.append(humanImpact(packet.impact))
    return lines.joined(separator: "\n")
}

private struct InspectionListReport: Encodable {
    let schemaVersion = 1
    let format = "agent-workspace-query"
    let query: String
    let kind: String
    let completeness: ImpactCompleteness
    let declarations: [IndexedDeclaration]
}

private struct InspectionReferenceReport: Encodable {
    let schemaVersion = 1
    let format = "agent-workspace-query"
    let query: String
    let kind: String
    let completeness: ImpactCompleteness = .conservative
    let references: [IndexedReference]
}

private struct InspectionConformanceReport: Encodable {
    let schemaVersion = 1
    let format = "agent-workspace-query"
    let query: String
    let kind = "conformers"
    let completeness: ImpactCompleteness = .conservative
    let conformances: [IndexedConformance]
}

private func renderImpact<C: WorkspaceInspectionCommand>(
    subject: String,
    group: String,
    command: C
) async throws {
    let packet = ImpactAnalyzer().inspect(
        subject: subject,
        in: try await command.snapshot(),
        maximumItemsPerGroup: command.maxItems
    )
    let groups = packet.groups.filter { $0.name == group }
    let report = InspectionImpactGroupsReport(query: subject, groups: groups)
    try command.render(report) { groups.flatMap(\.items).joined(separator: "\n") }
}

private struct InspectionImpactGroupsReport: Encodable {
    let schemaVersion = 1
    let format = "agent-workspace-query"
    let query: String
    let groups: [ImpactGroup]
}

private struct InspectionRepresentationReport: Encodable {
    let schemaVersion = 1
    let format = "agent-representations"
    let query: String
    let declaredFamily: RepresentationFamily?
    let declaredCompleteness: ImpactCompleteness
    let syntaxCandidates: [ImpactGroup]
}

private func humanImpact(_ packet: ImpactPacket) -> String {
    var lines = ["Impact: \(packet.subject)"]
    if let declaration = packet.canonicalDeclaration {
        lines.append("Declaration: \(declaration.path):\(declaration.line)")
    } else if !packet.ambiguousDeclarations.isEmpty {
        lines.append("Declaration: ambiguous (\(packet.ambiguousDeclarations.count) candidates)")
    } else {
        lines.append("Declaration: not found")
    }
    for group in packet.groups {
        lines.append("\(group.name): \(group.count) [\(group.completeness.rawValue)]")
        lines.append(contentsOf: group.items.map { "  - \($0)" })
    }
    for skipped in packet.skipped {
        lines.append("skipped \(skipped.dimension): \(skipped.reason)")
    }
    return lines.joined(separator: "\n")
}
