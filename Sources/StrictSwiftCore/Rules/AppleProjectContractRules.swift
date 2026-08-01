import Foundation

/// Gateable only when a project adapter proves a required target capability,
/// entitlement, background mode, or shared container is absent or inconsistent.
public struct AppleTargetCapabilityRule: Rule {
    public let id = "apple-target-capability"
    public let name = "Apple Target Capability Contract"
    public let description = "Validates target capabilities, entitlements, background modes, and shared-container alignment from authoritative project evidence"
    public let category: RuleCategory = .safety
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = false

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        []
    }
}

/// Gateable only when effective bundle/privacy metadata was completely
/// extracted for the covered target and the adapter reports an exact mismatch.
public struct ApplePrivacyMetadataRule: Rule {
    public let id = "apple-privacy-metadata"
    public let name = "Apple Privacy Metadata Contract"
    public let description = "Validates purpose strings and privacy-manifest requirements from authoritative target and SDK evidence"
    public let category: RuleCategory = .security
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = false

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        []
    }
}

/// Represents exact build/resource-tool failures or explicit resource contracts,
/// never guesses that a source literal should have a bundled counterpart.
public struct AppleBundleResourceRule: Rule {
    public let id = "apple-bundle-resource"
    public let name = "Apple Bundle Resource Contract"
    public let description = "Validates asset, localization, privacy, icon, and declared resource membership from authoritative project evidence"
    public let category: RuleCategory = .safety
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = false

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        []
    }
}

/// Compares resolved per-target/per-configuration settings with an explicit
/// project policy. There are no built-in opinions about optimization or ABI.
public struct AppleBuildConfigurationRule: Rule {
    public let id = "apple-build-configuration"
    public let name = "Apple Build Configuration Contract"
    public let description = "Validates resolved language, concurrency, deployment, optimization, and build settings against explicit project policy"
    public let category: RuleCategory = .architecture
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = false

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        []
    }
}

/// Covers only exact SwiftData/Core Data/CloudKit/iCloud configuration or
/// schema-validator facts. Lifecycle and conflict strategy remain advisory.
public struct ApplePersistenceConfigurationRule: Rule {
    public let id = "apple-persistence-configuration"
    public let name = "Apple Persistence Configuration Contract"
    public let description = "Validates persistence, CloudKit, iCloud, schema, and multi-target storage contracts from authoritative project evidence"
    public let category: RuleCategory = .safety
    public let defaultSeverity: DiagnosticSeverity = .error
    public let enabledByDefault = false

    public init() {}

    public func analyze(_ sourceFile: SourceFile, in context: AnalysisContext) async -> [Violation] {
        []
    }
}
