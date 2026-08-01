public protocol Loader: Sendable {
    func load(id: Int) async throws -> String
    func reset() async
}
