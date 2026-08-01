public protocol Loader: Sendable {
    associatedtype Value
    func load(id: Int) async throws -> Value
}
