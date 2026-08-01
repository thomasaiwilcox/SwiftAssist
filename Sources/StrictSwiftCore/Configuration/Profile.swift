import Foundation

/// Configuration profiles for different strictness levels
public enum Profile: String, Codable, CaseIterable, Sendable {
    case standard
    case appleApp = "apple-app"
    case server
    case library
    case critical

    /// Get the default configuration for this profile
    public var configuration: Configuration {
        switch self {
        case .standard:
            return Configuration.loadStandard()
        case .appleApp:
            return Configuration.loadAppleApp()
        case .server:
            return Configuration.loadServer()
        case .library:
            return Configuration.loadLibrary()
        case .critical:
            return Configuration.loadCritical()
        }
    }
}
