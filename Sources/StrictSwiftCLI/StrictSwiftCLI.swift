import ArgumentParser
import Foundation
import SwiftAssistCore

@main
struct SwiftAssistCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "swiftassist",
        abstract: "Evidence-tiered analysis, repository intelligence and deterministic Swift engineering",
        version: SwiftAssistVersion.current,
        subcommands: [
            CheckCommand.self,
            CICommand.self,
            BaselineCommand.self,
            ExplainCommand.self,
            RulesCommand.self,
            EvidenceCommand.self,
            FixCommand.self,
            FeedbackCommand.self,
            BenchmarkCommand.self,
            InspectCommand.self,
            ReviewCommand.self,
            OpportunitiesCommand.self,
            RecipesCommand.self,
            ScenarioCommand.self,
            TransformCommand.self,
            RecomposeCommand.self
        ],
        defaultSubcommand: CheckCommand.self
    )
}
