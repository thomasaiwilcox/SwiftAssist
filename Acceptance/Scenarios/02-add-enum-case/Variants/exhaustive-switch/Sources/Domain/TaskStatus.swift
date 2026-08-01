public enum TaskStatus: String, CaseIterable, Sendable {
    case active
}

public func label(for status: TaskStatus) -> String {
    switch status {
    case .active:
        "Active"
    }
}
