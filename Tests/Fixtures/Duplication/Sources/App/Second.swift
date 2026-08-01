func secondWorkflow() {
    let value = load()
    validate(value)
    let result = transform(value)
    persist(result)
    log(result)
    finish(42)
}
