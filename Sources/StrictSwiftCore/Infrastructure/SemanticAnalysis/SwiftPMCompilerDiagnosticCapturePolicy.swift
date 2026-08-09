import Foundation

/// Verifies that a replayed SwiftPM command can produce complete diagnostics
/// for every requested family and removes build-only warning presentation.
enum SwiftPMCompilerDiagnosticCapturePolicy {
    private static let completeConcurrencyRuleIds: Set<String> = [
        "data-race", "global-state", "main-thread-ui", "mutable-static",
        "non-sendable-capture"
    ]

    private static let diagnosticBehaviorFlags: Set<String> = [
        "-color-diagnostics",
        "-no-color-diagnostics",
        "-no-warnings-as-errors",
        "-suppress-warnings",
        "-warnings-as-errors"
    ]

    static func validate(
        _ command: SwiftPMBuildDescription.Command,
        coveredRuleIds: Set<String>
    ) throws {
        let modeSensitiveRules = coveredRuleIds.intersection(completeConcurrencyRuleIds)
        guard modeSensitiveRules.isEmpty || completeConcurrencyDiagnosticsEnabled(
            in: SwiftPMBuildContext.compilerArguments(for: command)
        ) else {
            throw SwiftPMCompilerDiagnosticCaptureError.incompleteDiagnosticConfiguration(
                module: command.moduleName,
                rules: modeSensitiveRules.sorted()
            )
        }
        if coveredRuleIds.contains(SwiftPMMainThreadUIDiagnosticClassifier.ruleId) {
            _ = try sdkRoot(for: command)
        }
    }

    static func normalizedArguments(_ arguments: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if diagnosticBehaviorFlags.contains(argument) {
                index += 1
            } else if argument == "-Xfrontend",
                      arguments.indices.contains(index + 1),
                      diagnosticBehaviorFlags.contains(arguments[index + 1]) {
                index += 2
            } else {
                result.append(argument)
                index += 1
            }
        }
        return result
    }

    private static func completeConcurrencyDiagnosticsEnabled(in arguments: [String]) -> Bool {
        if let languageMode = optionValue("-swift-version", in: arguments),
           languageMode.split(separator: ".").first
            .flatMap({ Int(String($0)) }).map({ $0 >= 6 }) == true {
            return true
        }
        return optionValue("-strict-concurrency", in: arguments) == "complete" ||
            containsCompilerFlag("-warn-concurrency", in: arguments)
    }

    static func sdkRoot(for command: SwiftPMBuildDescription.Command) throws -> URL {
        let arguments = SwiftPMBuildContext.compilerArguments(for: command)
        guard let path = optionValue("-sdk", in: arguments), path.hasPrefix("/") else {
            throw SwiftPMCompilerDiagnosticCaptureError.unsafeSDK(
                module: command.moduleName,
                path: optionValue("-sdk", in: arguments)
            )
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw SwiftPMCompilerDiagnosticCaptureError.unsafeSDK(
                module: command.moduleName,
                path: path
            )
        }
        return URL(fileURLWithPath: path, isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL
    }

    private static func optionValue(_ option: String, in arguments: [String]) -> String? {
        var result: String?
        for (index, argument) in arguments.enumerated() {
            if argument.hasPrefix(option + "=") {
                result = String(argument.dropFirst(option.count + 1))
            } else if argument == option, arguments.indices.contains(index + 1) {
                result = arguments[index + 1]
            }
        }
        return result
    }

    private static func containsCompilerFlag(_ flag: String, in arguments: [String]) -> Bool {
        arguments.enumerated().contains { index, argument in
            argument == flag ||
                (argument == "-Xfrontend" &&
                    arguments.indices.contains(index + 1) &&
                    arguments[index + 1] == flag)
        }
    }
}
