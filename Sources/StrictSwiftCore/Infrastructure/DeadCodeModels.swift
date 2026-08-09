import Foundation

// MARK: - Configuration

/// Analysis mode for dead code detection
public enum DeadCodeMode: String, Codable, Sendable {
    /// Library mode: public/open symbols are entry points
    case library
    /// Executable mode: @main, main.swift are entry points
    case executable
    /// Hybrid mode: both library and executable entry points
    case hybrid
}

/// Configuration for dead code analysis
public struct DeadCodeConfiguration: Sendable {
    /// Analysis mode (library vs executable)
    public let mode: DeadCodeMode

    /// Whether to treat public symbols as entry points (default: true in library mode)
    public let treatPublicAsEntryPoint: Bool

    /// Whether to treat open symbols as entry points (default: true)
    public let treatOpenAsEntryPoint: Bool

    /// Attributes that mark symbols as entry points
    public let entryPointAttributes: Set<String>

    /// File patterns for entry point files (e.g., "**/main.swift")
    public let entryPointFilePatterns: [String]

    /// Qualified name patterns to ignore (glob-style)
    public let ignoredPatterns: [String]

    /// Symbol name prefixes to ignore (e.g., "_" for private helpers)
    public let ignoredPrefixes: [String]

    /// Method names to ignore (for framework callbacks like SwiftSyntax visitors)
    public let ignoredMethodNames: Set<String>

    /// Protocols whose conforming types have synthesized members marked live
    public let synthesizedMemberProtocols: Set<String>

    /// SwiftSyntax visitor methods called via dynamic dispatch
    private static let swiftSyntaxVisitorMethods: Set<String> = [
        "visit", "visitPost", "visitAny", "visitAnyPost",
        "visitChildren", "walk", "shouldVisit"
    ]

    /// ArgumentParser methods called via protocol conformance
    private static let argumentParserMethods: Set<String> = [
        "run", "validate"
    ]

    /// Combined framework callback methods
    private static let frameworkCallbackMethods: Set<String> =
        swiftSyntaxVisitorMethods.union(argumentParserMethods)

    /// Default configuration for library mode
    public static let libraryDefault = DeadCodeConfiguration(
        mode: .library,
        treatPublicAsEntryPoint: true,
        treatOpenAsEntryPoint: true,
        entryPointAttributes: ["main", "UIApplicationMain", "NSApplicationMain", "objc", "IBAction", "IBOutlet", "IBInspectable", "IBDesignable", "NSManaged", "testable"],
        entryPointFilePatterns: [],
        ignoredPatterns: [],
        ignoredPrefixes: ["_"],
        ignoredMethodNames: frameworkCallbackMethods,
        synthesizedMemberProtocols: ["Codable", "Encodable", "Decodable", "Hashable", "Equatable", "CaseIterable", "RawRepresentable"]
    )

    /// Default configuration for executable mode
    public static let executableDefault = DeadCodeConfiguration(
        mode: .executable,
        treatPublicAsEntryPoint: false,
        treatOpenAsEntryPoint: false,
        entryPointAttributes: ["main", "UIApplicationMain", "NSApplicationMain", "objc", "IBAction", "IBOutlet", "IBInspectable", "IBDesignable", "NSManaged"],
        entryPointFilePatterns: ["**/main.swift", "**/AppDelegate.swift"],
        ignoredPatterns: [],
        ignoredPrefixes: ["_"],
        ignoredMethodNames: frameworkCallbackMethods,
        synthesizedMemberProtocols: ["Codable", "Encodable", "Decodable", "Hashable", "Equatable", "CaseIterable", "RawRepresentable"]
    )

    /// Default configuration for hybrid mode
    public static let hybridDefault = DeadCodeConfiguration(
        mode: .hybrid,
        treatPublicAsEntryPoint: true,
        treatOpenAsEntryPoint: true,
        entryPointAttributes: ["main", "UIApplicationMain", "NSApplicationMain", "objc", "IBAction", "IBOutlet", "IBInspectable", "IBDesignable", "NSManaged", "testable"],
        entryPointFilePatterns: ["**/main.swift", "**/AppDelegate.swift"],
        ignoredPatterns: [],
        ignoredPrefixes: ["_"],
        ignoredMethodNames: frameworkCallbackMethods,
        synthesizedMemberProtocols: ["Codable", "Encodable", "Decodable", "Hashable", "Equatable", "CaseIterable", "RawRepresentable"]
    )

    public init(
        mode: DeadCodeMode,
        treatPublicAsEntryPoint: Bool,
        treatOpenAsEntryPoint: Bool,
        entryPointAttributes: Set<String>,
        entryPointFilePatterns: [String],
        ignoredPatterns: [String],
        ignoredPrefixes: [String],
        ignoredMethodNames: Set<String> = [],
        synthesizedMemberProtocols: Set<String>
    ) {
        self.mode = mode
        self.treatPublicAsEntryPoint = treatPublicAsEntryPoint
        self.treatOpenAsEntryPoint = treatOpenAsEntryPoint
        self.entryPointAttributes = entryPointAttributes
        self.entryPointFilePatterns = entryPointFilePatterns
        self.ignoredPatterns = ignoredPatterns
        self.ignoredPrefixes = ignoredPrefixes
        self.ignoredMethodNames = ignoredMethodNames
        self.synthesizedMemberProtocols = synthesizedMemberProtocols
    }

    /// Create configuration from YAML parameters
    /// Supports parameters:
    /// - mode: "library" | "executable" | "hybrid"
    /// - treatPublicAsEntryPoint: Bool
    /// - treatOpenAsEntryPoint: Bool
    /// - entryPointAttributes: [String]
    /// - entryPointFilePatterns: [String]
    /// - ignoredPatterns: [String]
    /// - ignoredPrefixes: [String]
    public static func from(parameters: [String: Any]) -> DeadCodeConfiguration {
        // Determine base configuration from mode
        let modeString = parameters["mode"] as? String ?? "library"
        let baseConfig: DeadCodeConfiguration

        switch modeString.lowercased() {
        case "executable":
            baseConfig = .executableDefault
        case "hybrid":
            baseConfig = .hybridDefault
        default:
            baseConfig = .libraryDefault
        }

        // Override with provided parameters
        let treatPublicAsEntryPoint = parameters["treatPublicAsEntryPoint"] as? Bool ?? baseConfig.treatPublicAsEntryPoint
        let treatOpenAsEntryPoint = parameters["treatOpenAsEntryPoint"] as? Bool ?? baseConfig.treatOpenAsEntryPoint

        // Handle arrays - can be provided as [String] or comma-separated string
        let entryPointAttributes: Set<String>
        if let attrs = parameters["entryPointAttributes"] as? [String] {
            entryPointAttributes = Set(attrs)
        } else if let attrString = parameters["entryPointAttributes"] as? String {
            entryPointAttributes = Set(attrString.split(separator: ",").map { String($0.trimmingCharacters(in: .whitespaces)) })
        } else {
            entryPointAttributes = baseConfig.entryPointAttributes
        }

        let entryPointFilePatterns: [String]
        if let patterns = parameters["entryPointFilePatterns"] as? [String] {
            entryPointFilePatterns = patterns
        } else if let patternString = parameters["entryPointFilePatterns"] as? String {
            entryPointFilePatterns = patternString.split(separator: ",").map { String($0.trimmingCharacters(in: .whitespaces)) }
        } else {
            entryPointFilePatterns = baseConfig.entryPointFilePatterns
        }

        let ignoredPatterns: [String]
        if let patterns = parameters["ignoredPatterns"] as? [String] {
            ignoredPatterns = patterns
        } else if let patternString = parameters["ignoredPatterns"] as? String {
            ignoredPatterns = patternString.split(separator: ",").map { String($0.trimmingCharacters(in: .whitespaces)) }
        } else {
            ignoredPatterns = baseConfig.ignoredPatterns
        }

        let ignoredPrefixes: [String]
        if let prefixes = parameters["ignoredPrefixes"] as? [String] {
            ignoredPrefixes = prefixes
        } else if let prefixString = parameters["ignoredPrefixes"] as? String {
            ignoredPrefixes = prefixString.split(separator: ",").map { String($0.trimmingCharacters(in: .whitespaces)) }
        } else {
            ignoredPrefixes = baseConfig.ignoredPrefixes
        }

        // Handle ignoredMethodNames - merge with defaults from baseConfig
        let ignoredMethodNames: Set<String>
        if let methods = parameters["ignoredMethodNames"] as? [String] {
            ignoredMethodNames = baseConfig.ignoredMethodNames.union(methods)
        } else if let methodString = parameters["ignoredMethodNames"] as? String {
            let customMethods = methodString.split(separator: ",").map { String($0.trimmingCharacters(in: .whitespaces)) }
            ignoredMethodNames = baseConfig.ignoredMethodNames.union(customMethods)
        } else {
            ignoredMethodNames = baseConfig.ignoredMethodNames
        }

        let mode = DeadCodeMode(rawValue: modeString.lowercased()) ?? baseConfig.mode

        return DeadCodeConfiguration(
            mode: mode,
            treatPublicAsEntryPoint: treatPublicAsEntryPoint,
            treatOpenAsEntryPoint: treatOpenAsEntryPoint,
            entryPointAttributes: entryPointAttributes,
            entryPointFilePatterns: entryPointFilePatterns,
            ignoredPatterns: ignoredPatterns,
            ignoredPrefixes: ignoredPrefixes,
            ignoredMethodNames: ignoredMethodNames,
            synthesizedMemberProtocols: baseConfig.synthesizedMemberProtocols
        )
    }
}

// MARK: - Confidence Level

/// Confidence level for dead code detection
public enum DeadCodeConfidence: String, Codable, Sendable, Comparable {
    /// High confidence: Private/fileprivate symbol with no references
    case high
    /// Medium confidence: Internal symbol with no direct references
    case medium
    /// Low confidence: Public/open symbol with no references in analyzed code (might be used externally)
    case low

    public static func < (lhs: DeadCodeConfidence, rhs: DeadCodeConfidence) -> Bool {
        // Define ordering: low < medium < high
        switch (lhs, rhs) {
        case (.low, .medium), (.low, .high), (.medium, .high):
            return true
        default:
            return false
        }
    }
}

/// A dead symbol with its confidence level
public struct DeadSymbolInfo: Sendable {
    public let symbol: Symbol
    public let confidence: DeadCodeConfidence

    public init(symbol: Symbol, confidence: DeadCodeConfidence) {
        self.symbol = symbol
        self.confidence = confidence
    }
}

// MARK: - Result

/// Result of dead code analysis
public struct DeadCodeResult: Sendable {
    /// Symbols identified as entry points
    public let entryPoints: [Symbol]

    /// Symbols reachable from entry points (live code)
    public let liveSymbols: Set<SymbolID>

    /// Symbols not reachable from any entry point (dead code) with confidence levels
    public let deadSymbolsWithConfidence: [DeadSymbolInfo]

    /// Symbols not reachable from any entry point (dead code) - convenience accessor
    public var deadSymbols: [Symbol] {
        deadSymbolsWithConfidence.map { $0.symbol }
    }

    /// Symbols that were ignored based on configuration
    public let ignoredSymbols: [Symbol]

    /// Statistics about the analysis
    public let statistics: AnalysisStatistics

    public struct AnalysisStatistics: Sendable {
        public let totalSymbols: Int
        public let entryPointCount: Int
        public let liveCount: Int
        public let deadCount: Int
        public let ignoredCount: Int
        public let analysisTimeMs: Double

        /// Dead symbols grouped by confidence level
        public let byConfidence: ConfidenceBreakdown

        /// Dead symbols grouped by kind
        public let byKind: [String: Int]

        public struct ConfidenceBreakdown: Sendable {
            public let high: Int
            public let medium: Int
            public let low: Int
        }
    }
}
