import Foundation
import SwiftAssistCore

struct LSPHoverRequest {
    let uri: String
    let sourceLine: Int

    init?(_ params: JSON?) {
        guard case .object(let object) = params,
              case .object(let textDocument) = object["textDocument"],
              case .string(let uri) = textDocument["uri"],
              case .object(let position) = object["position"],
              let line = position["line"]?.nonnegativeIntegerValue,
              position["character"]?.nonnegativeIntegerValue != nil else {
            return nil
        }
        self.uri = uri
        self.sourceLine = line + 1
    }
}

enum LSPHoverRenderer {
    private static let ruleDisplayNames: [String: String] = [
        "force-unwrap": "Force Unwrap",
        "force-try": "Force Try",
        "fatal-error": "Fatal Error Usage",
        "print-in-production": "Print in Production",
        "mutable-static": "Mutable Static Property",
        "non-sendable-capture": "Non-Sendable Capture",
        "unstructured-task": "Unstructured Task",
        "actor-isolation": "Actor Isolation",
        "data-race": "Potential Data Race",
        "layered-dependencies": "Layer Dependency Violation",
        "circular-dependency": "Circular Dependency",
        "god-class": "God Class",
        "global-state": "Global State Access",
        "escaping-reference": "Escaping Reference",
        "exclusive-access": "Exclusive Access Violation",
        "cyclomatic-complexity": "High Cyclomatic Complexity",
        "nesting-depth": "Excessive Nesting",
        "function-length": "Function Too Long",
        "module-boundary": "Module Boundary Violation",
        "import-direction": "Import Direction Violation",
        "repeated-allocation": "Repeated Allocation",
        "large-value-type": "Large Value Type",
        "arc-churn": "ARC Churn",
        "hot-path-validation": "Hot Path Issue",
    ]

    private static let categoryDisplayNames: [String: String] = [
        "safety": "🛡️ Safety",
        "concurrency": "⚡ Concurrency",
        "architecture": "🏛️ Architecture",
        "memory": "💾 Memory",
        "complexity": "🔀 Complexity",
        "performance": "🚀 Performance",
    ]

    static func markdown(for violation: Violation) -> String {
        let ruleName = ruleDisplayNames[violation.ruleId] ??
            violation.ruleId.replacingOccurrences(of: "_", with: " ").capitalized
        let categoryName = categoryDisplayNames[violation.category.rawValue] ??
            violation.category.rawValue
        let severity = severityPresentation(for: violation.severity)
        var markdown = "## \(severity.emoji) \(ruleName)\n\n"
        markdown += "**Category:** \(categoryName)  •  **Severity:** \(severity.name)\n\n"
        markdown += "---\n\n\(violation.message)\n\n"
        appendSuggestedFixes(violation.suggestedFixes, to: &markdown)
        appendStructuredFixes(violation.structuredFixes, to: &markdown)
        appendContext(violation.context, to: &markdown)
        return markdown
    }

    private static func severityPresentation(
        for severity: DiagnosticSeverity
    ) -> (emoji: String, name: String) {
        switch severity {
        case .error: return ("🔴", "Error")
        case .warning: return ("🟡", "Warning")
        case .hint: return ("💡", "Hint")
        case .info: return ("ℹ️", "Info")
        }
    }

    private static func appendSuggestedFixes(_ fixes: [String], to markdown: inout String) {
        guard !fixes.isEmpty else { return }
        markdown += "### Suggested Fixes\n\n"
        for fix in fixes {
            markdown += "- \(fix)\n"
        }
        markdown += "\n"
    }

    private static func appendStructuredFixes(
        _ fixes: [StructuredFix],
        to markdown: inout String
    ) {
        guard !fixes.isEmpty else { return }
        markdown += "### Review-Required Suggestions\n\n"
        for fix in fixes {
            markdown += "- **\(fix.title)**"
            if let description = fix.description {
                markdown += ": \(description)"
            }
            markdown += "\n"
        }
        markdown += "\n_SwiftAssist does not automatically apply these suggestions._\n"
    }

    private static func appendContext(_ context: [String: String], to markdown: inout String) {
        guard !context.isEmpty else { return }
        markdown += "\n### Context\n\n"
        for (key, value) in context.sorted(by: { $0.key < $1.key }) {
            markdown += "- **\(key):** \(value)\n"
        }
    }
}
