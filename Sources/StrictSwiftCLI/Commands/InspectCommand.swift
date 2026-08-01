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
        ]
    )
}

private protocol WorkspaceInspectionCommand {
    var paths: [String] { get }
    var format: String { get }
    var budgetBytes: Int { get }
    var maxItems: Int { get }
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
    func run() async throws {
        let packet = ContextAnalyzer().inspect(
            subject: subject,
            in: try await snapshot(),
            maximumItemsPerGroup: maxItems
        )
        try render(packet) {
            var lines = ["Context for \(packet.subject)"]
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
    }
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
