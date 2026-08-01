import PackagePlugin
import Foundation

/// SwiftAssist build tool plugin for SwiftPM. It is deliberately read-only:
/// build integration analyses source and never runs transformations.
@main
struct SwiftAssistPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        // Only process Swift source targets
        guard let sourceTarget = target as? SourceModuleTarget else {
            return []
        }
        
        // The executable target and public product deliberately share this
        // name. Both SwiftPM and Xcode must materialize the same tool path.
        let swiftAssistTool = try context.tool(named: "swiftassist")
        
        // Find all Swift files in the target
        let swiftFiles = sourceTarget.sourceFiles(withSuffix: "swift").map(\.url)
        
        guard !swiftFiles.isEmpty else {
            return []
        }
        
        // Look for configuration file
        let configPath = findConfigurationFile(in: context.package.directoryURL)
        
        let outputDir = context.pluginWorkDirectoryURL.appendingPathComponent("swiftassist-reports")
        let report = outputDir.appendingPathComponent("\(target.name).xcode.txt")
        let stamp = outputDir.appendingPathComponent("\(target.name).stamp")
        
        // Build the command arguments
        var arguments: [String] = [
            "check", "--profile", "standard", "--semantic", "off",
            "--format", "xcode", "--fail-on-error", "false",
            "--no-cache", "--no-violation-cache",
            "--output", report.path, "--stamp", stamp.path,
            "--scope", sourceTarget.kind == .test ? "tests" : "production",
            "--source-role", sourceTarget.kind == .test ? "test" : "production",
            "--target-name", target.name
        ]
        
        // Add configuration file if found
        if let config = configPath {
            arguments.append("--config")
            arguments.append(config.path)
        }
        
        // Add all Swift source files for analysis
        for file in swiftFiles {
            arguments.append(file.path)
        }
        
        var inputFiles = swiftFiles
        if let configPath {
            inputFiles.append(configPath)
        }

        return [
            .buildCommand(
                displayName: "SwiftAssist: Analyzing \(target.name)",
                executable: swiftAssistTool.url,
                arguments: arguments,
                inputFiles: inputFiles,
                outputFiles: [report, stamp]
            )
        ]
    }
    
    /// Find configuration file in the package directory
    private func findConfigurationFile(in directory: URL) -> URL? {
        let configNames = [
            ".swiftassist.yml",
            ".swiftassist.yaml",
            "swiftassist.yml",
            "swiftassist.yaml",
            ".swiftassist/config.yml",
            ".swiftassist/config.yaml",
            ".strictswift.yml",
            ".strictswift.yaml",
            "strictswift.yml",
            "strictswift.yaml",
            ".strictswift/config.yml",
            ".strictswift/config.yaml"
        ]
        
        for name in configNames {
            let configURL = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: configURL.path) {
                return configURL
            }
        }
        
        return nil
    }
}

#if canImport(XcodeProjectPlugin)
import XcodeProjectPlugin

extension SwiftAssistPlugin: XcodeBuildToolPlugin {
    func createBuildCommands(context: XcodePluginContext, target: XcodeTarget) throws -> [Command] {
        let swiftAssistTool = try context.tool(named: "swiftassist")
        
        // Find Swift files in the target
        let swiftFiles = target.inputFiles.filter { $0.type == .source && $0.url.pathExtension == "swift" }
        
        guard !swiftFiles.isEmpty else {
            return []
        }
        
        // Look for configuration file
        let configPath = findConfigurationFile(in: context.xcodeProject.directoryURL)
        
        let outputDir = context.pluginWorkDirectoryURL.appendingPathComponent("swiftassist-reports")
        let report = outputDir.appendingPathComponent("\(target.displayName).xcode.txt")
        let stamp = outputDir.appendingPathComponent("\(target.displayName).stamp")
        let sourceClassification = xcodeSourceClassification(for: target)
        if let warning = sourceClassification.warning {
            Diagnostics.warning(warning)
        }
        
        // Build the command arguments
        var arguments: [String] = [
            "check", "--profile", "standard", "--semantic", "off",
            "--format", "xcode", "--fail-on-error", "false",
            "--no-cache", "--no-violation-cache",
            "--output", report.path, "--stamp", stamp.path,
            "--scope", sourceClassification.role == "test" ? "tests" : "production",
            "--source-role", sourceClassification.role,
            "--target-name", target.displayName
        ]
        
        // Add configuration file if found
        if let config = configPath {
            arguments.append("--config")
            arguments.append(config.path)
        }
        
        // Add all Swift files
        for file in swiftFiles {
            arguments.append(file.url.path)
        }
        
        var inputFiles = swiftFiles.map(\.url)
        if let configPath {
            inputFiles.append(configPath)
        }

        return [
            .buildCommand(
                displayName: "SwiftAssist: Analyzing \(target.displayName)",
                executable: swiftAssistTool.url,
                arguments: arguments,
                inputFiles: inputFiles,
                outputFiles: [report, stamp]
            )
        ]
    }

    private func xcodeSourceClassification(
        for target: XcodeTarget
    ) -> (role: String, warning: String?) {
        guard let productKind = target.product?.kind else {
            return (
                "production",
                "SwiftAssist could not determine the product kind for '\(target.displayName)'; " +
                    "treating the target as production."
            )
        }
        guard case .other(let productIdentifier) = productKind else {
            return ("production", nil)
        }
        let normalized = productIdentifier.lowercased()
        if normalized.contains("unit-test") ||
            normalized.contains("ui-testing") ||
            normalized.contains("xctest") {
            return ("test", nil)
        }
        return (
            "production",
            "SwiftAssist does not recognize Xcode product identifier '\(productIdentifier)' " +
                "for '\(target.displayName)'; treating the target as production."
        )
    }
}
#endif
