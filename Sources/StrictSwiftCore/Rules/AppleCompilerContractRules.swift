import Foundation

/// Consumes only diagnostics from the project's effective deployment-target
/// build. Same-spelled user declarations and lexical guesses never match.
public struct APIAvailabilityRule: Rule {
    public let id = "api-availability"
    public let name = "API Availability"
    public let description = "Reports compiler-proven API use unavailable for the target's effective deployment platform and version"
    public let category: RuleCategory = .safety
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = false

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        []
    }
}

/// Consumes only app-extension availability diagnostics produced while
/// compiling the actual extension target.
public struct AppExtensionAPIRule: Rule {
    public let id = "app-extension-api"
    public let name = "App Extension API Availability"
    public let description = "Reports compiler-proven use of APIs unavailable to the effective app-extension target"
    public let category: RuleCategory = .safety
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = false

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        []
    }
}
