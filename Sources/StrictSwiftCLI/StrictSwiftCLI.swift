import ArgumentParser
import Foundation
import StrictSwiftCore

@main
struct SwiftStrict: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "strictswift",
        abstract: "Evidence-tiered static analysis for Swift 6+",
        version: "2.0.0-beta.1",
        subcommands: [
            CheckCommand.self,
            CICommand.self,
            BaselineCommand.self,
            ExplainCommand.self,
            RulesCommand.self,
            EvidenceCommand.self,
            FixCommand.self,
            FeedbackCommand.self,
            RecomposeCommand.self
        ],
        defaultSubcommand: CheckCommand.self
    )
}
