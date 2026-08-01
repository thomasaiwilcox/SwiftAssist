import ArgumentParser
import Foundation
import SwiftAssistCore

struct BenchmarkCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "benchmark",
        abstract: "Validate matched agent runs against SwiftAssist adoption gates",
        subcommands: [BenchmarkCompareCommand.self]
    )
}

private struct BenchmarkCompareCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "compare")
    @Argument(help: "Baseline swiftassist-agent-benchmark-run JSON") var baseline: String
    @Argument(help: "SwiftAssist-assisted matched run JSON") var assisted: String
    @Option(name: .long) var minimumVisibleByteReduction = 30.0
    @Option(name: .long) var minimumTokenReduction = 25.0
    @Option(name: .long) var minimumRepairTurnReduction = 50.0
    @Option(name: .long) var format = "agent"
    @Option(name: .long) var budgetBytes = 12_000

    func run() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
        let baselineRun = try AgentBenchmarkRun.load(
            from: URL(fileURLWithPath: baseline, relativeTo: root).standardizedFileURL
        )
        let assistedRun = try AgentBenchmarkRun.load(
            from: URL(fileURLWithPath: assisted, relativeTo: root).standardizedFileURL
        )
        let comparison = try AgentBenchmarkComparator.compare(
            baseline: baselineRun,
            assisted: assistedRun,
            thresholds: AgentBenchmarkThresholds(
                minimumVisibleByteReductionPercent: minimumVisibleByteReduction,
                minimumTotalTokenReductionPercent: minimumTokenReduction,
                minimumCompileRepairTurnReductionPercent: minimumRepairTurnReduction
            )
        )
        if format.lowercased() == "human" {
            print("Pair: \(comparison.pairID) / \(comparison.taskID)")
            print(String(format: "Agent-visible bytes: %.1f%% reduction", comparison.visibleByteReductionPercent))
            print(String(format: "Model tokens: %.1f%% reduction", comparison.totalTokenReductionPercent))
            print(String(format: "Compile-repair turns: %.1f%% reduction", comparison.compileRepairTurnReductionPercent))
            print(comparison.passed ? "Result: passed" : "Result: failed (\(comparison.failedGates.joined(separator: ", ")))")
        } else if format.lowercased() == "agent" {
            print(
                try BoundedReportWriter().render(
                    comparison,
                    budgetBytes: budgetBytes,
                    projectRoot: root
                ),
                terminator: ""
            )
        } else if format.lowercased() == "json" {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(comparison), as: UTF8.self))
        } else {
            throw ValidationError("Unknown format '\(format)'. Expected human, json, or agent.")
        }
        if !comparison.passed { throw ExitCode.failure }
    }
}
