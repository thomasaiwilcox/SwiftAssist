import ArgumentParser
import Foundation
import SwiftAssistCore

private protocol CompilerFactInspectionCommand: WorkspaceInspectionCommand {
    var compilerOwnershipEvidence: String { get }
}

private extension WorkspaceInspectionCommand {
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

struct InspectOwnershipCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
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

struct InspectRetentionCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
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

struct InspectMemoryCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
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

struct InspectCopiesCommand: AsyncParsableCommand, CompilerFactInspectionCommand {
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

struct InspectAllocationCommand: AsyncParsableCommand, CompilerFactInspectionCommand {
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

struct InspectUnsafeBoundariesCommand: AsyncParsableCommand, WorkspaceInspectionCommand {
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
