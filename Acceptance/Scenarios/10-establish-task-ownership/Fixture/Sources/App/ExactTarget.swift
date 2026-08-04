@MainActor
public final class ExactTarget {
    var task: Task<Void, Never>?

    public init() {}

    func start() {
        task = Task { self.finished() }
    }

    func cancel() {}
    func finished() {}
    func failed() {}
}
