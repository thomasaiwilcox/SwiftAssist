public protocol Loader: Sendable {
    func load(id: Int) async throws -> String
    func load(name: String) async throws -> String
}
