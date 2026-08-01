#if DEBUG
extension Task {
    public mutating func increment() {
        value += 1
    }
}
#endif
