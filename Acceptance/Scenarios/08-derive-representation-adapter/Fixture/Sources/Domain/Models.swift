public struct Task: Equatable, Sendable {
    public let id: Int
    public let title: String
    public init(id: Int, title: String) { self.id = id; self.title = title }
}

public struct PersistedTask: Equatable, Sendable {
    public let id: Int
    public let storedTitle: String
    public init(id: Int, storedTitle: String) { self.id = id; self.storedTitle = storedTitle }
}
