import Testing
@testable import App

@Test func allCompositionRootsRemainConstructible() {
    #expect(type(of: makeLiveDependencies()) == AppDependencies.self)
    #expect(type(of: makeTestDependencies()) == AppDependencies.self)
    #expect(type(of: makePreviewDependencies()) == AppDependencies.self)
}
