import ArgumentParser
import Foundation
import SwiftAssistCore

/// Reports the schema-v2 automatic-fix policy without reading or writing source.
///
/// The SwiftAssist v3 allowlist is deliberately empty. Keeping this command
/// read-only also prevents legacy backup/undo behavior from becoming an
/// undocumented source rewrite during the clean schema break.
struct FixCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "fix",
        abstract: "Inspect automatic-fix availability (the equivalent-fix allowlist is empty)"
    )

    @Argument(help: "Paths reserved for a future equivalent-fix allowlist")
    var paths: [String] = ["Sources/"]

    @Option(name: .long, help: "Fix safety level (equivalent is the only automatic tier)")
    var safety: String = "equivalent"

    @Flag(name: .long, help: "Output the empty schema-v2 fix result as agent JSON")
    var agent: Bool = false

    func run() async throws {
        guard safety.lowercased() == "equivalent" else {
            throw ValidationError(
                "SwiftAssist automatic fixes accept only the equivalent safety tier."
            )
        }

        guard AutomaticFixPolicy.allowlistedRuleIDs.isEmpty else {
            throw ValidationError(
                "This beta executable unexpectedly contains automatic fixes; " +
                    "its fix command must be implemented together with equivalence and idempotence gates."
            )
        }

        _ = paths // Accepted for stable command shape; no path is opened while the allowlist is empty.
        if agent {
            print(try AgentFixReporter().generateReport([]))
        } else {
            print(
                "SwiftAssist has no automatic fixes allowlisted. " +
                    "Findings may include review-required suggestions, but this command never rewrites source."
            )
        }
    }
}
