import Testing
@testable import Navigation

@Test func homeRouteStillWorks() {
    #expect(parseRoute(path: "/") == .home)
    #expect(presentation(for: .home) == "Home")
}
