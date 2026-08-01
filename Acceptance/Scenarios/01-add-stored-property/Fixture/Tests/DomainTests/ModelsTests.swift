import Domain
import Testing

@Test func existingModelsRemainConstructible() {
    #expect(Task(id: 1).id == PersistedTask(id: 1).id)
}
