/// SwiftAssist: evidence-tiered analysis, repository intelligence and
/// deterministic engineering for Swift 6+.
///
/// This declaration lives in the primary `SwiftAssistCore` module. The
/// compatibility `StrictSwiftCore` module publicly re-exports this API.
public struct SwiftAssist {
    public init() {}
}

@available(*, deprecated, renamed: "SwiftAssist")
public typealias StrictSwift = SwiftAssist
