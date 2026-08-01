public protocol WeatherService: Sendable {}
public struct LiveWeatherService: WeatherService { public init() {} }
public struct StubWeatherService: WeatherService { public init() {} }
public struct PreviewWeatherService: WeatherService { public init() {} }

public struct AppDependencies: Sendable {
    // swiftassist:owner
    public init() {}
}

public func makeLiveDependencies() -> AppDependencies {
    // swiftassist:live
    return AppDependencies()
}

public func makeTestDependencies() -> AppDependencies {
    // swiftassist:test
    return AppDependencies()
}

public func makePreviewDependencies() -> AppDependencies {
    // swiftassist:preview
    return AppDependencies()
}
