import Domain
import Testing

@Test func recomposedBehaviorRemainsAvailable() {
    var task = Task(value: 0)
    task.increment()
    #expect(task.isPositive)
}
