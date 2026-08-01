public struct Task: Equatable, Sendable {
    public let id: Int
    public var environmentConstraint: Int = 0

    public init(id: Int) {
        self.id = id
    }
}

public struct PersistedTask: Equatable, Sendable {
    public let id: Int

    public init(id: Int) {
        self.id = id
    }
}
