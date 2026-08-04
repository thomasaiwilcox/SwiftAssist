import ArgumentParser
import Foundation
import SwiftAssistCore

/// Emit the canonical v2 rule registry for documentation and integrations.
struct RulesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "rules",
        abstract: "Render the canonical schema-v2 rule registry"
    )

    @Option(name: .long, help: "Output format (json|markdown)")
    var format: String = "json"

    @Option(name: .long, help: "Limit output to one registered rule category")
    var category: String?

    @Option(name: .long, help: "Limit output to a capability domain (ownership-memory)")
    var domain: String?

    @Option(name: .long, help: "Write output to a file instead of stdout")
    var output: String?

    func run() throws {
        let descriptors: [RuleDescriptor]
        guard category == nil || domain == nil else {
            throw ValidationError("Use either --category or --domain, not both.")
        }
        if let domain {
            guard domain == "ownership-memory" else {
                throw ValidationError("Unknown domain '\(domain)'. Expected ownership-memory.")
            }
            descriptors = RuleEngine.defaultRegistry.descriptors.filter {
                Self.ownershipMemoryRuleIDs.contains($0.id)
            }
        } else if let category {
            guard let selected = RuleCategory(rawValue: category.lowercased()) else {
                throw ValidationError(
                    "Unknown category '\(category)'. Expected one of: \(RuleCategory.allCases.map(\.rawValue).sorted().joined(separator: ", "))."
                )
            }
            descriptors = RuleEngine.defaultRegistry.descriptors.filter {
                $0.category == selected
            }
        } else {
            descriptors = RuleEngine.defaultRegistry.descriptors
        }
        let rendered: String
        switch format.lowercased() {
        case "markdown":
            rendered = renderMarkdown(descriptors)
        case "json":
            let report = RuleRegistryReport(schemaVersion: 2, rules: descriptors)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            rendered = String(decoding: try encoder.encode(report), as: UTF8.self) + "\n"
        default:
            throw ValidationError("Unknown format '\(format)'. Expected json or markdown.")
        }

        if let output {
            let url = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try rendered.write(to: url, atomically: true, encoding: .utf8)
        } else {
            print(rendered, terminator: "")
        }
    }

    private func renderMarkdown(_ descriptors: [RuleDescriptor]) -> String {
        var lines = [
            "# SwiftAssist v3 Rule Registry (analysis schema 2)",
            "",
            "Generated from the executable registry. Do not edit rule counts by hand.",
            "",
            "| Rule ID | Category | Roles | Evidence | Provenance | Required capabilities | Fix policy |",
            "| --- | --- | --- | --- | --- | --- | --- |"
        ]
        lines.append(contentsOf: descriptors.map { descriptor in
            let capabilities = descriptor.requiredCapabilities.map(\.rawValue).sorted().joined(separator: ", ")
            let roles = descriptor.applicableSourceRoles.map(\.rawValue).sorted().joined(separator: ", ")
            return "| `\(descriptor.id)` | \(descriptor.category.rawValue) | \(roles) | \(descriptor.evidence.rawValue) | \(descriptor.provenance.rawValue) | \(capabilities) | \(descriptor.fixPolicy.rawValue) |"
        })
        lines.append("")
        lines.append("Total registered rules: \(descriptors.count)")
        lines.append("")

        for descriptor in descriptors {
            lines.append("## `\(descriptor.id)`")
            lines.append("")
            lines.append(descriptor.description)
            lines.append("")
            lines.append("- Category: `\(descriptor.category.rawValue)`")
            lines.append("- Evidence: `\(descriptor.evidence.rawValue)`")
            lines.append("- Provenance: `\(descriptor.provenance.rawValue)`")
            lines.append("- Required capabilities: \(descriptor.requiredCapabilities.map { "`\($0.rawValue)`" }.sorted().joined(separator: ", "))")
            lines.append("- Source roles: \(descriptor.applicableSourceRoles.map { "`\($0.rawValue)`" }.sorted().joined(separator: ", "))")
            lines.append("- Default: \(descriptor.enabledByDefault ? "enabled" : "disabled") at `\(descriptor.defaultSeverity.rawValue)` severity")
            lines.append("- Fix policy: `\(descriptor.fixPolicy.rawValue)`")
            lines.append("")

            if !descriptor.options.isEmpty {
                lines.append("| Option | Type | Default | Allowed values |")
                lines.append("| --- | --- | --- | --- |")
                lines.append(contentsOf: descriptor.options.sorted { $0.name < $1.name }.map { option in
                    let defaultValue = option.defaultValue?.asString ?? "—"
                    let allowedValues = option.allowedValues.isEmpty
                        ? "—"
                        : option.allowedValues.sorted().joined(separator: ", ")
                    return "| `\(option.name)` | `\(option.type.rawValue)` | \(escapeTable(defaultValue)) | \(escapeTable(allowedValues)) |"
                })
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    private func escapeTable(_ value: String) -> String {
        value.replacingOccurrences(of: "|", with: "\\|")
    }

    private static let ownershipMemoryRuleIDs: Set<String> = [
        "weak-self-capture", "weak-delegate", "combine-retain-cycle",
        "escaping-reference", "unowned-async", "unowned-capture",
        "exclusive-access", "arc-churn", "repeated-allocation",
        "copy-on-write", "large-value-type", "protocol-existential",
        "container-in-loop", "string-concatenation-loop",
        "stored-task-retention-chain", "task-lifecycle-undeclared",
        "subscription-owner-cycle", "stored-closure-owner-cycle",
        "unowned-lifetime-unproven", "collection-capacity-opportunity",
        "strict-memory-safety-disabled",
    ]
}

private struct RuleRegistryReport: Codable {
    let schemaVersion: Int
    let rules: [RuleDescriptor]
}
