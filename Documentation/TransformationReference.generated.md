# SwiftAssist Transformation Recipe Registry

Generated from the executable registry. Do not edit by hand.

| Recipe | Class | Default | Ownership | Change contract |
| --- | --- | --- | --- | --- |
| `actor-backed-repository@1` | `T2-constrained-synthesis` | `review` | managed, one-shot | `additive` |
| `add-enum-case@1` | `T1-explicit-policy` | `review` | in-place | `additive` |
| `add-stored-property@1` | `T1-explicit-policy` | `review` | in-place | `additive` |
| `derive-test-double@1` | `T2-constrained-synthesis` | `review` | managed | `managed-generation` |
| `recompose-source-family@1` | `T0-equivalent` | `automatic` | in-place | `equivalent` |
| `state-machine@1` | `T2-constrained-synthesis` | `review` | managed | `managed-generation` |

## `actor-backed-repository@1`

Creates one cohesive actor-backed repository from explicit entity and identifier types.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-repository
recipe: actor-backed-repository@1
repository:
  name: TaskRepository
  entity: Task
  identifier: Task.ID
output: Sources/Domain/TaskRepository.swift
ownership: managed
```

## `add-enum-case@1`

Adds one explicitly declared enum case and reports unproven switch consequences.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: add-archived-status
recipe: add-enum-case@1
target:
  symbol: Status
enumCase:
  name: archived
switchPolicy:
  unprovenCompleteness: review
ownership: in-place
```

## `add-stored-property@1`

Adds a property with an explicit type/default to an exact nominal and explicitly named representations.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-environment-constraint
recipe: add-stored-property@1
target:
  symbol: Task
property:
  name: environmentConstraint
  type: EnvironmentConstraint?
  default: nil
  access: public
representations: [PersistedTask]
ownership: in-place
```

## `derive-test-double@1`

Generates an actor-isolated, invocation-counting test double for a bounded async protocol surface.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-repository-test-double
recipe: derive-test-double@1
target:
  symbol: TaskRepository
testDouble:
  name: TaskRepositoryTestDouble
output: Tests/DomainTests/Generated/TaskRepositoryTestDouble.swift
ownership: managed
```

## `recompose-source-family@1`

Physically recomposes an explicitly configured source family without changing its declaration surface.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: recompose-domain-family
recipe: recompose-source-family@1
ownership: in-place
```

## `state-machine@1`

Generates a managed state/event model and total transition validator from an explicit decision table.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-sync-machine
recipe: state-machine@1
stateMachine:
  name: TaskSyncMachine
  initial: idle
states: [idle, syncing, complete, failed]
events: [start, succeed, fail, reset]
transitions:
  - { from: idle, event: start, to: syncing }
  - { from: syncing, event: succeed, to: complete }
  - { from: syncing, event: fail, to: failed }
  - { from: complete, event: reset, to: idle }
  - { from: failed, event: reset, to: idle }
output: Sources/Generated/SwiftAssist/TaskSyncMachine.swift
ownership: managed
```
