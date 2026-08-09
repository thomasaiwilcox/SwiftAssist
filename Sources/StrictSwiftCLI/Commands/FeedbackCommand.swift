import ArgumentParser
import Foundation
import SwiftAssistCore

/// Record feedback on violations to improve future analysis
struct FeedbackCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "feedback",
        abstract: "Record feedback on violations to improve future analysis",
        discussion: """
        Use this command to record whether a violation was useful or not.
        This feedback is used to improve the accuracy of future analyses
        by learning from agent and user corrections.

        Examples:
          swiftassist feedback abc123 used
          swiftassist feedback abc123 unused --note "false positive - intentional design"
          swiftassist feedback --stats
        """
    )

    @Argument(help: "The violation ID to provide feedback on")
    var violationId: String?

    @Argument(help: "Feedback type: used, unused, fix-applied, or fix-rejected")
    var feedbackType: String?

    @Option(name: .long, help: "Optional note explaining the feedback")
    var note: String?

    @Option(name: .long, help: "Source of the feedback (user, agent, ci)")
    var source: String = "user"

    @Flag(name: .long, help: "Show feedback statistics")
    var stats: Bool = false

    @Flag(name: .long, help: "List recent feedback entries")
    var list: Bool = false

    @Option(name: .long, help: "Number of entries to show when listing")
    var limit: Int = 20

    @Option(name: .long, help: "Filter by rule ID")
    var rule: String?

    @Flag(name: .long, help: "Clear all feedback data")
    var clear: Bool = false

    @Flag(name: .long, help: "Confirm clearing all feedback data")
    var confirmClear: Bool = false

    @Option(name: .long, help: "Prune feedback older than N days")
    var pruneOlderThan: Int?

    func validate() throws {
        guard limit > 0 else {
            throw ValidationError("--limit must be greater than zero.")
        }
        if let pruneOlderThan, pruneOlderThan <= 0 {
            throw ValidationError("--prune-older-than must be greater than zero.")
        }
        guard ["user", "agent", "ci"].contains(source) else {
            throw ValidationError("--source must be user, agent, or ci.")
        }

        let modes = selectedModes()
        guard modes.count <= 1 else {
            throw ValidationError(
                "Feedback modes are mutually exclusive: \(modes.joined(separator: ", "))."
            )
        }
        if clear, !confirmClear {
            throw ValidationError("--clear requires --confirm-clear.")
        }
        if confirmClear, !clear {
            throw ValidationError("--confirm-clear requires --clear.")
        }
        if rule != nil, !list {
            throw ValidationError("--rule requires --list.")
        }

        if let mode = modes.first {
            guard violationId == nil, feedbackType == nil else {
                throw ValidationError(
                    "Positional feedback arguments cannot be combined with \(mode)."
                )
            }
            guard note == nil, source == "user" else {
                throw ValidationError(
                    "--note and --source apply only when recording feedback."
                )
            }
            return
        }

        guard let violationId, !violationId.isEmpty else {
            throw ValidationError("A violation ID is required when recording feedback.")
        }
        guard let feedbackType else {
            throw ValidationError(
                "A feedback type is required: used, unused, fix-applied, or fix-rejected."
            )
        }
        guard parseFeedbackType(feedbackType) != nil else {
            throw ValidationError(
                "Unknown feedback type '\(feedbackType)'. Expected used, unused, "
                    + "fix-applied, or fix-rejected."
            )
        }
    }

    func run() async throws {
        let projectRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let learning = LearningSystem(projectRoot: projectRoot)

        try await learning.load()

        // Handle different modes
        if clear {
            try await handleClear(learning)
            return
        }

        if let days = pruneOlderThan {
            try await handlePrune(learning, olderThan: days)
            return
        }

        if stats {
            await handleStats(learning.corrections)
            return
        }

        if list {
            await handleList(learning.corrections)
            return
        }

        guard let violationId,
              let feedbackType,
              let feedback = parseFeedbackType(feedbackType) else {
            throw ValidationError("Feedback record did not satisfy its validated contract.")
        }

        try await recordFeedback(
            learning: learning,
            violationId: violationId,
            feedback: feedback
        )
    }

    // MARK: - Handlers

    private func handleClear(_ learning: LearningSystem) async throws {
        await learning.clear()
        try await learning.save()
        print("✅ All feedback data cleared")
    }

    private func handlePrune(_ learning: LearningSystem, olderThan days: Int) async throws {
        let summaryBefore = await learning.corrections.summary()
        await learning.pruneOldData(olderThan: days)
        try await learning.save()
        let summaryAfter = await learning.corrections.summary()

        let removed = summaryBefore.totalCorrections - summaryAfter.totalCorrections
        print("✅ Pruned \(removed) feedback entries older than \(days) days")
        print("   Remaining: \(summaryAfter.totalCorrections) entries")
    }

    private func handleStats(_ corrections: LearnedCorrections) async {
        let summary = await corrections.summary()
        let ruleStats = await corrections.ruleStatistics()

        print("📊 Feedback Statistics")
        print(String(repeating: "─", count: 50))
        print("Total feedback entries: \(summary.totalCorrections)")
        print("")
        print("Feedback breakdown:")
        print("  ✅ Used (true positives):      \(summary.usedCount)")
        print("  ❌ Unused (false positives):   \(summary.unusedCount)")
        print("  🔧 Fix applied:                \(summary.fixAppliedCount)")
        print("  ↩️  Fix rejected:               \(summary.fixRejectedCount)")
        print("")
        print("Overall accuracy: \(String(format: "%.1f%%", summary.overallAccuracy * 100))")
        print("Rules with feedback: \(summary.rulesWithFeedback)")

        if !ruleStats.isEmpty {
            print("")
            print("Per-rule statistics:")
            print(String(repeating: "─", count: 50))

            // Sort by total feedback descending
            let sorted = ruleStats.sorted {
                if $0.value.totalFeedback != $1.value.totalFeedback {
                    return $0.value.totalFeedback > $1.value.totalFeedback
                }
                return $0.key < $1.key
            }

            for (ruleId, stats) in sorted.prefix(10) {
                let accuracy = String(format: "%.0f%%", stats.accuracy * 100)
                let adjustment = String(format: "%.2f", stats.confidenceAdjustment)
                print("  \(ruleId):")
                print("    Feedback: \(stats.totalFeedback) (+\(stats.positiveCount) / -\(stats.negativeCount))")
                print("    Accuracy: \(accuracy), Confidence: \(adjustment)")
            }

            if ruleStats.count > 10 {
                print("  ... and \(ruleStats.count - 10) more rules")
            }
        }
    }

    private func handleList(_ corrections: LearnedCorrections) async {
        var entries = await corrections.allCorrections()

        // Filter by rule if specified
        if let ruleFilter = rule {
            entries = entries.filter { $0.ruleId == ruleFilter }
        }

        // Sort by timestamp descending (most recent first)
        entries.sort { $0.timestamp > $1.timestamp }

        // Limit results
        let limited = Array(entries.prefix(limit))

        if limited.isEmpty {
            print("No feedback entries found")
            if let ruleFilter = rule {
                print("(filtered by rule: \(ruleFilter))")
            }
            return
        }

        print("📝 Recent Feedback Entries")
        if let ruleFilter = rule {
            print("   (filtered by rule: \(ruleFilter))")
        }
        print(String(repeating: "─", count: 60))

        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .short
        dateFormatter.timeStyle = .short

        for entry in limited {
            let icon = feedbackIcon(entry.feedback)
            let date = dateFormatter.string(from: entry.timestamp)
            let fileName = URL(fileURLWithPath: entry.filePath).lastPathComponent

            print("\(icon) \(entry.violationId.prefix(8))... | \(entry.ruleId)")
            print("   📄 \(fileName):\(entry.line) | \(date) | \(entry.source)")
            if let note = entry.note {
                print("   💬 \(note)")
            }
            print("")
        }

        if entries.count > limit {
            print("... and \(entries.count - limit) more entries (use --limit to see more)")
        }
    }

    private func recordFeedback(
        learning: LearningSystem,
        violationId: String,
        feedback: LearnedCorrections.FeedbackType
    ) async throws {
        guard let cached = await ViolationCache.shared.lookup(violationId) else {
            throw ValidationError(
                "Violation ID was not found in the last analysis cache. "
                    + "Run 'swiftassist check --format json' and use a finding ID "
                    + "from its current output."
            )
        }
        guard let contextHash = cached.contextHash else {
            throw ValidationError(
                "The last analysis cache predates context-bound feedback. "
                    + "Run 'swiftassist check --format json' again before recording feedback."
            )
        }

        let entry = await learning.corrections.recordFeedback(
            violationId: violationId,
            ruleId: cached.ruleId,
            filePath: cached.filePath,
            line: cached.line,
            feedback: feedback,
            note: note,
            source: source,
            contextHash: contextHash
        )

        let isPositive = feedback == .used || feedback == .fixApplied
        let isFix = feedback == .fixApplied || feedback == .fixRejected
        await learning.statistics.recordFeedback(
            ruleId: cached.ruleId,
            patternHash: contextHash,
            isPositive: isPositive,
            isFix: isFix
        )

        try await learning.save()

        let icon = feedbackIcon(feedback)
        print("\(icon) Recorded feedback: \(feedbackDescription(feedback))")
        print("   Violation: \(violationId)")
        print("   Rule: \(cached.ruleId)")
        let fileName = URL(fileURLWithPath: cached.filePath).lastPathComponent
        print("   Location: \(fileName):\(cached.line)")
        if let note = note {
            print("   Note: \(note)")
        }
        print("   Entry ID: \(entry.id)")
    }

    // MARK: - Helpers

    private func selectedModes() -> [String] {
        var modes: [String] = []
        if clear { modes.append("--clear") }
        if pruneOlderThan != nil { modes.append("--prune-older-than") }
        if stats { modes.append("--stats") }
        if list { modes.append("--list") }
        return modes
    }

    private func parseFeedbackType(_ str: String) -> LearnedCorrections.FeedbackType? {
        switch str.lowercased() {
        case "used", "true-positive", "tp":
            return .used
        case "unused", "false-positive", "fp":
            return .unused
        case "fix-applied", "fixed", "applied":
            return .fixApplied
        case "fix-rejected", "rejected":
            return .fixRejected
        default:
            return nil
        }
    }

    private func feedbackIcon(_ feedback: LearnedCorrections.FeedbackType) -> String {
        switch feedback {
        case .used: return "✅"
        case .unused: return "❌"
        case .fixApplied: return "🔧"
        case .fixRejected: return "↩️"
        }
    }

    private func feedbackDescription(_ feedback: LearnedCorrections.FeedbackType) -> String {
        switch feedback {
        case .used: return "used (true positive)"
        case .unused: return "unused (false positive)"
        case .fixApplied: return "fix applied"
        case .fixRejected: return "fix rejected"
        }
    }
}
