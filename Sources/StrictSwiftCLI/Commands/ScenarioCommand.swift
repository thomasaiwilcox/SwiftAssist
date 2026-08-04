import ArgumentParser
import Foundation
import SwiftAssistCore

struct ScenarioCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scenarios",
        abstract: "Inspect the read-only engineering scenario and acceptance catalog",
        subcommands: [
            ScenarioListCommand.self,
            ScenarioShowCommand.self,
            ScenarioReferenceCommand.self,
        ],
        defaultSubcommand: ScenarioListCommand.self
    )
}

private struct ScenarioCatalogReport: Encodable {
    let schemaVersion: Int
    let format: String
    let catalogSHA256: String
    let scenarioCount: Int
    let scenarios: [EngineeringScenarioDescriptor]
}

private struct ScenarioListCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List installed and proposed engineering scenarios"
    )

    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000
    @Option(name: .long, help: "Limit scenarios to a capability domain (ownership-memory)")
    var domain: String?

    func run() throws {
        let completeCatalog = EngineeringScenarioCatalog.builtIn
        let catalog: EngineeringScenarioCatalog
        if let domain {
            guard domain == "ownership-memory" else {
                throw ValidationError("Unknown domain '\(domain)'. Expected ownership-memory.")
            }
            catalog = try EngineeringScenarioCatalog(
                descriptors: completeCatalog.descriptors.filter {
                    $0.proposalReference.hasPrefix("SA-MEM-")
                },
                recipeRegistry: .builtIn
            )
        } else {
            catalog = completeCatalog
        }
        let report = ScenarioCatalogReport(
            schemaVersion: 1,
            format: "swiftassist-scenario-catalog",
            catalogSHA256: catalog.fingerprint,
            scenarioCount: catalog.descriptors.count,
            scenarios: catalog.descriptors
        )
        switch format.lowercased() {
        case "json":
            print(try scenarioJSON(report), terminator: "")
        case "agent":
            print(
                try BoundedReportWriter().render(
                    report,
                    budgetBytes: budgetBytes,
                    projectRoot: scenarioCurrentRoot()
                ),
                terminator: ""
            )
        case "markdown":
            print(catalog.markdownReference, terminator: "")
        default:
            throw ValidationError("Unknown format '\(format)'. Expected json, agent, or markdown.")
        }
    }
}

private struct ScenarioShowCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "show",
        abstract: "Show one scenario by stable proposal reference or catalog ID"
    )

    @Argument var scenario: String
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func run() throws {
        let catalog = EngineeringScenarioCatalog.builtIn
        guard let descriptor = catalog.descriptor(for: scenario) else {
            throw ScenarioCatalogError.unknownScenario(scenario)
        }
        switch format.lowercased() {
        case "json":
            print(try scenarioJSON(descriptor), terminator: "")
        case "agent":
            print(
                try BoundedReportWriter().render(
                    descriptor,
                    budgetBytes: budgetBytes,
                    projectRoot: scenarioCurrentRoot()
                ),
                terminator: ""
            )
        case "human":
            print(scenarioHumanSummary(descriptor))
        default:
            throw ValidationError("Unknown format '\(format)'. Expected json, agent, or human.")
        }
    }
}

private struct ScenarioReferenceCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "reference",
        abstract: "Render the generated Markdown scenario reference"
    )

    @Option(name: .long) var output: String?

    func run() throws {
        let rendered = EngineeringScenarioCatalog.builtIn.markdownReference
        guard let output else {
            print(rendered, terminator: "")
            return
        }
        let url = URL(fileURLWithPath: output, relativeTo: scenarioCurrentRoot()).standardizedFileURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try rendered.write(to: url, atomically: true, encoding: .utf8)
    }
}

private func scenarioCurrentRoot() -> URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
}

private func scenarioJSON<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(value), as: UTF8.self) + "\n"
}

private func scenarioHumanSummary(_ descriptor: EngineeringScenarioDescriptor) -> String {
    var lines = [
        "Scenario: \(descriptor.proposalReference)",
        "Title: \(descriptor.title)",
        "Availability: \(descriptor.availability.rawValue)",
        "Execution: \(descriptor.execution.rawValue)",
        "Backing: \(descriptor.recipe ?? descriptor.proposedRecipe ?? "platform")",
        "Summary: \(descriptor.summary)",
    ]
    lines.append(contentsOf: descriptor.admissionGates.map { "Admission gate: \($0.rawValue)" })
    lines.append(contentsOf: descriptor.variants.map {
        "Variant [\($0.id)]: \($0.expectedOutcome.kind.rawValue):\($0.expectedOutcome.value)"
    })
    lines.append(contentsOf: descriptor.limitations.map { "Limitation: \($0)" })
    return lines.joined(separator: "\n")
}
