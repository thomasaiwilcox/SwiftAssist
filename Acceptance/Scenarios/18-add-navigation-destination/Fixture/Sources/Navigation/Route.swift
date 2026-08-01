public enum Route: Equatable, Sendable {
    case home
    // swiftassist:routes
}

public func parseRoute(path: String) -> Route? {
    // swiftassist:parser
    return .home
}

public func presentation(for route: Route) -> String {
    switch route {
    // swiftassist:presentation
    case .home: return "Home"
    }
}
