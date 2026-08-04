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

private protocol WorkspaceInspectionCommand {
    var paths: [String] { get }
    var format: String { get }
    var budgetBytes: Int { get }
    var maxItems: Int { get }
}

private protocol CompilerFactInspectionCommand: WorkspaceInspectionCommand {
    var compilerOwnershipEvidence: String { get }
}

private extension WorkspaceInspectionCommand {
    func snapshot() async throws -> WorkspaceSnapshot {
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
        guard budgetBytes >= 256 else {
            throw ValidationError("--budget-bytes must be at least 256.")
        }
        guard maxItems > 0 else {
            throw ValidationError("--max-items must be greater than zero.")
        }
        switch format.lowercased() {
        case "human":
            let output = human()
            print(String(decoding: output.utf8.prefix(budgetBytes), as: UTF8.self))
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

    func ownershipMemorySnapshot(
        policyPath: String?
    ) async throws -> (OwnershipMemorySnapshot, OwnershipMemoryPolicyReference?) {
        let workspace = try await snapshot()
        let loadedPolicy: LoadedMemoryPolicy?
        if let policyPath {
            loadedPolicy = try MemoryPolicyLoader.load(
                from: URL(
                    fileURLWithPath: policyPath,
                    relativeTo: workspace.projectRoot
                ).standardizedFileURL,
                projectRoot: workspace.projectRoot
            )
        } else {
            loadedPolicy = try MemoryPolicyLoader.discover(in: workspace.projectRoot)
        }
        let reference = loadedPolicy.map {
            OwnershipMemoryPolicyReference(
                path: WorkspaceLoader.relativePath($0.sourceURL, from: workspace.projectRoot),
                sha256: $0.sourceSHA256
            )
        }
        return (
            OwnershipMemorySnapshotBuilder().build(
                from: workspace,
                lifecycleRoots: loadedPolicy?.policy.lifecycleRoots ?? []
            ),
            reference
        )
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
    func run() async throws {
        let snapshot = try await snapshot()
        let packet = ContextAnalyzer().inspect(
            subject: subject,
            in: snapshot,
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

private struct InspectOwnershipCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(
        commandName: "ownership",
        abstract: "Inspect source-bound ownership and lifecycle relationships"
    )
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var policy: String?
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20

    func run() async throws {
        let (snapshot, policyReference) = try await ownershipMemorySnapshot(policyPath: policy)
        let packet = try OwnershipMemoryInspector().inspect(
            subject: subject,
            kind: .ownership,
            in: snapshot,
            maximumItems: maxItems,
            policy: policyReference
        )
        try render(packet) { humanOwnershipMemory(packet) }
    }
}

private struct InspectRetentionCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(
        commandName: "retention",
        abstract: "Inspect bounded static retaining paths without claiming a runtime leak"
    )
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var policy: String?
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    @Option(name: .long) var maxDepth = 12

    func run() async throws {
        guard maxDepth > 0 else {
            throw ValidationError("--max-depth must be greater than zero.")
        }
        let (snapshot, policyReference) = try await ownershipMemorySnapshot(policyPath: policy)
        let packet = try OwnershipMemoryInspector().inspect(
            subject: subject,
            kind: .retention,
            in: snapshot,
            maximumItems: maxItems,
            maximumDepth: maxDepth,
            policy: policyReference
        )
        try render(packet) { humanOwnershipMemory(packet) }
    }
}

private struct InspectMemoryCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(
        commandName: "memory",
        abstract: "Join source ownership, compiler-ownership, runtime-memory, and repository policy evidence"
    )
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var policy: String?
    @Option(name: .long) var compilerOwnershipEvidence: String?
    @Option(name: .long) var runtimeMemoryEvidence: String?
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20
    @Option(name: .long) var maxDepth = 12

    func run() async throws {
        guard maxDepth > 0 else {
            throw ValidationError("--max-depth must be greater than zero.")
        }
        let workspace = try await snapshot()
        let loadedPolicy: LoadedMemoryPolicy?
        if let policy {
            loadedPolicy = try MemoryPolicyLoader.load(
                from: resolve(policy, relativeTo: workspace.projectRoot),
                projectRoot: workspace.projectRoot
            )
        } else {
            loadedPolicy = try MemoryPolicyLoader.discover(in: workspace.projectRoot)
        }

        var overlay = WorkspaceEvidenceOverlay.empty
        let compilerStore: CompilerOwnershipEvidenceStore?
        if let compilerOwnershipEvidence {
            let loaded = try CompilerOwnershipEvidenceStore.load(
                from: resolve(compilerOwnershipEvidence, relativeTo: workspace.projectRoot),
                projectRoot: workspace.projectRoot,
                sourceFiles: workspace.sourceFiles
            )
            compilerStore = loaded
            overlay = overlay.merging(loaded.workspaceOverlay)
        } else {
            compilerStore = nil
        }
        let runtimeStore: RuntimeMemoryEvidenceStore?
        if let runtimeMemoryEvidence {
            let loaded = try RuntimeMemoryEvidenceStore.load(
                from: resolve(runtimeMemoryEvidence, relativeTo: workspace.projectRoot),
                expectedSourceSnapshotSHA256: workspace.sourceSnapshotSHA256
            )
            runtimeStore = loaded
            overlay = overlay.merging(loaded.workspaceOverlay)
        } else {
            runtimeStore = nil
        }
        let ownership = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            overlay: overlay,
            lifecycleRoots: loadedPolicy?.policy.lifecycleRoots ?? []
        )
        let packet = try MemoryInspector().inspect(
            subject: subject,
            ownershipSnapshot: ownership,
            compilerOwnership: compilerStore,
            runtimeMemory: runtimeStore,
            policy: loadedPolicy,
            maximumItems: maxItems,
            maximumDepth: maxDepth
        )
        try render(packet) {
            var lines = [
                "Memory inspection: \(subject)",
                "Static retaining paths: \(packet.ownership.retentionPaths.count)",
                "Compiler facts: \(packet.compiled.facts.count)",
                "Runtime scenarios: \(packet.runtime.scenario == nil ? 0 : 1)",
                "Performance claim: not established",
            ]
            lines.append(packet.ownership.authority.statement)
            return lines.joined(separator: "\n")
        }
    }

    private func resolve(_ path: String, relativeTo root: URL) -> URL {
        URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
    }
}

private struct CompilerFactInspectionPacket: Encodable {
    let schemaVersion = 1
    let format: String
    let subject: String
    let sourceSnapshotSHA256: String
    let manifestSHA256: String
    let coverage: OwnershipEvidenceCompleteness
    let factKinds: [String]
    let facts: [CompilerOwnershipFact]
    let limitation: String
}

private struct InspectCopiesCommand: AsyncParsableCommand, CompilerFactInspectionCommand {
    static let configuration = CommandConfiguration(
        commandName: "copies",
        abstract: "Inspect compiler-observed copy, destroy, uniqueness, and materialisation sites"
    )
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var compilerOwnershipEvidence: String
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20

    func run() async throws {
        let kinds: Set<CompilerOwnershipFactKind> = [
            .copyOperation, .destroyOperation, .uniquenessCheckSite,
            .bufferMaterialisationSite,
        ]
        try await inspectCompilerFacts(subject: subject, kinds: kinds, packetFormat: "swiftassist-copy-inspection")
    }
}

private struct InspectAllocationCommand: AsyncParsableCommand, CompilerFactInspectionCommand {
    static let configuration = CommandConfiguration(
        commandName: "allocation",
        abstract: "Inspect compiler-observed heap, stack, box, closure, and existential allocation sites"
    )
    @Argument var subject: String
    @Argument var paths: [String] = []
    @Option(name: .long) var compilerOwnershipEvidence: String
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 20

    func run() async throws {
        let kinds: Set<CompilerOwnershipFactKind> = [
            .heapObjectAllocationSite, .stackAllocationSite, .boxAllocationSite,
            .closureContextAllocationSite, .existentialBoxSite,
        ]
        try await inspectCompilerFacts(subject: subject, kinds: kinds, packetFormat: "swiftassist-allocation-inspection")
    }
}

private extension CompilerFactInspectionCommand {
    func inspectCompilerFacts(
        subject: String,
        kinds: Set<CompilerOwnershipFactKind>,
        packetFormat: String
    ) async throws {
        let workspace = try await snapshot()
        let evidenceURL = URL(
            fileURLWithPath: compilerOwnershipEvidence,
            relativeTo: workspace.projectRoot
        ).standardizedFileURL
        let store = try CompilerOwnershipEvidenceStore.load(
            from: evidenceURL,
            projectRoot: workspace.projectRoot,
            sourceFiles: workspace.sourceFiles
        )
        let ownership = OwnershipMemorySnapshotBuilder().build(
            from: workspace,
            overlay: store.workspaceOverlay
        )
        let combined = try MemoryInspector().inspect(
            subject: subject,
            ownershipSnapshot: ownership,
            compilerOwnership: store,
            runtimeMemory: nil,
            policy: nil,
            maximumItems: maxItems
        )
        let facts = combined.compiled.facts.filter { kinds.contains($0.factKind) }
        let packet = CompilerFactInspectionPacket(
            format: packetFormat,
            subject: subject,
            sourceSnapshotSHA256: workspace.sourceSnapshotSHA256,
            manifestSHA256: store.manifestSHA256,
            coverage: combined.compiled.coverage,
            factKinds: kinds.map(\.rawValue).sorted(),
            facts: Array(facts.prefix(maxItems)),
            limitation: "Compiler sites describe the exact recorded build; they are neither runtime execution counts nor a performance claim."
        )
        try render(packet) {
            "\(subject): \(facts.count) matching compiler site(s). Performance benefit: not established."
        }
    }
}

private struct UnsafeBoundaryInspectionEntry: Encodable {
    let fact: CompilerOwnershipFact
    let acceptedBoundaryID: String?
}

private struct UnsafeBoundaryInspectionPacket: Encodable {
    let schemaVersion = 1
    let format = "swiftassist-unsafe-boundary-inspection"
    let sourceSnapshotSHA256: String
    let compilerOwnershipEvidenceSHA256: String
    let memoryPolicySHA256: String?
    let entries: [UnsafeBoundaryInspectionEntry]
    let limitation: String
}

private struct InspectUnsafeBoundariesCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
    static let configuration = CommandConfiguration(
        commandName: "unsafe-boundaries",
        abstract: "Inspect compiler-classified unsafe sites against reviewed repository boundaries"
    )
    @Argument var paths: [String] = []
    @Option(name: .long) var compilerOwnershipEvidence: String
    @Option(name: .long) var policy: String?
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long) var maxItems = 50

    func run() async throws {
        let workspace = try await snapshot()
        let store = try CompilerOwnershipEvidenceStore.load(
            from: URL(
                fileURLWithPath: compilerOwnershipEvidence,
                relativeTo: workspace.projectRoot
            ).standardizedFileURL,
            projectRoot: workspace.projectRoot,
            sourceFiles: workspace.sourceFiles
        )
        let loadedPolicy = try policy.map {
            try MemoryPolicyLoader.load(
                from: URL(fileURLWithPath: $0, relativeTo: workspace.projectRoot).standardizedFileURL,
                projectRoot: workspace.projectRoot
            )
        } ?? MemoryPolicyLoader.discover(in: workspace.projectRoot)
        let boundaries = loadedPolicy?.policy.strictMemorySafety?.permittedUnsafeBoundaries ?? []
        let entries = store.manifest.facts
            .filter { $0.factKind == .unsafeMemoryOperation }
            .prefix(maxItems)
            .map { fact in
                UnsafeBoundaryInspectionEntry(
                    fact: fact,
                    acceptedBoundaryID: boundaries.first { boundary in
                        [fact.functionIdentity, fact.declarationUSR].compactMap { $0 }.contains {
                            $0 == boundary.symbol || $0.hasSuffix("." + boundary.symbol) ||
                                boundary.symbol.hasSuffix("." + $0)
                        }
                    }?.id
                )
            }
        let packet = UnsafeBoundaryInspectionPacket(
            sourceSnapshotSHA256: workspace.sourceSnapshotSHA256,
            compilerOwnershipEvidenceSHA256: store.manifestSHA256,
            memoryPolicySHA256: loadedPolicy?.sourceSHA256,
            entries: Array(entries),
            limitation: "Only compiler-classified sites in this exact manifest are covered; absence is not proof that all source is safe."
        )
        try render(packet) {
            let unaccepted = packet.entries.filter { $0.acceptedBoundaryID == nil }.count
            return "Unsafe compiler sites: \(packet.entries.count); outside accepted boundaries: \(unaccepted)."
        }
    }
}

private func humanOwnershipMemory(_ packet: OwnershipMemoryInspectionPacket) -> String {
    var lines = [
        "\(packet.inspection.rawValue.capitalized) inspection: \(packet.matchedNode.qualifiedName)",
        "Identity: \(packet.matchedNode.identity.kind.rawValue)",
        "Gateable: no",
    ]
    if packet.inspection == .retention {
        if packet.retentionPaths.isEmpty {
            lines.append("No closed static retaining path was found in the covered source graph.")
        } else {
            for path in packet.retentionPaths {
                let names = path.nodes.map(\.qualifiedName).joined(separator: " -> ")
                lines.append("Static cycle candidate: \(names)")
            }
        }
    } else {
        lines.append(contentsOf: packet.edges.map { edge in
            let destination = packet.relatedNodes.first { $0.id == edge.destination }
            let source = packet.relatedNodes.first { $0.id == edge.source }
            let counterpart = destination ?? source
            return "\(edge.kind.rawValue): \(counterpart?.qualifiedName ?? edge.destination)"
        })
    }
    lines.append("Limitation: \(packet.authority.statement)")
    return lines.joined(separator: "\n")
}

private struct GovernedContextPacket: Encodable {
    let schemaVersion = 1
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
            let data = try Data(contentsOf: url)
            if let plan = try? decoder.decode(TransformationPlan.self, from: data),
               (try? plan.validateContract()) != nil {
                let affectedPaths = plan.operations.compactMap { operation -> String? in
                    let affectsSubject = operation.affectedSymbols.contains {
                        $0 == subject || $0.split(separator: ".").last.map(String.init) == subject
                    }
                    guard affectsSubject, operation.kind != .delete,
                          let output = operation.outputSHA256,
                          let bytes = try? Data(
                            contentsOf: root.appendingPathComponent(operation.path)
                          ),
                          ReviewArtifactIdentity.sha256(bytes) == output else { return nil }
                    return operation.path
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
            let data = try Data(contentsOf: url)
            result.append(ReviewContextArtifact(
                path: WorkspaceLoader.relativePath(url, from: root),
                sha256: ReviewArtifactIdentity.sha256(data),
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
