# SwiftAssist Transformation Recipe Registry

Generated from the executable registry. Do not edit by hand.

| Recipe | Class | Default | Ownership | Change contract |
| --- | --- | --- | --- | --- |
| `actor-backed-repository@1` | `T2-constrained-synthesis` | `review` | managed, one-shot | `additive` |
| `add-app-intent@1` | `T2-constrained-synthesis` | `review` | managed, one-shot | `additive` |
| `add-enum-case@1` | `T1-explicit-policy` | `review` | in-place | `additive` |
| `add-navigation-destination@1` | `T1-explicit-policy` | `review` | in-place | `additive` |
| `add-stored-property@1` | `T1-explicit-policy` | `review` | in-place | `additive` |
| `adopt-noncopyable-resource@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `adopt-ownership-parameter-contract@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `bound-cache-storage@1` | `T1-explicit-policy` | `review` | in-place | `refactor` |
| `capture-required-values@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `clear-transient-storage-at-lifecycle@1` | `T1-explicit-policy` | `review` | in-place | `refactor` |
| `correct-swiftui-state-ownership@1` | `T3-semantic-judgement` | `decisions-required` | in-place | `refactor` |
| `derive-representation-adapter@1` | `T2-constrained-synthesis` | `review` | managed, one-shot | `managed-generation` |
| `derive-test-double@1` | `T2-constrained-synthesis` | `review` | managed | `managed-generation` |
| `eliminate-intermediate-collections@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `enable-strict-memory-safety@1` | `T1-explicit-policy` | `review` | in-place | `refactor` |
| `establish-task-ownership@1` | `T3-semantic-judgement` | `decisions-required` | in-place | `refactor` |
| `establish-task-ownership@2` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `evolve-codable-model@1` | `T1-explicit-policy` | `review` | in-place | `migration` |
| `evolve-persistence-schema@1` | `T3-semantic-judgement` | `decisions-required` | in-place | `migration` |
| `harden-actor-reentrancy@1` | `T3-semantic-judgement` | `decisions-required` | in-place | `refactor` |
| `introduce-autorelease-boundary@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `introduce-copy-on-write-storage@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `isolate-unsafe-memory-boundary@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `migrate-callback-to-async@1` | `T3-semantic-judgement` | `decisions-required` | in-place | `refactor` |
| `optimize-measured-hot-path@1` | `T3-semantic-judgement` | `decisions-required` | in-place | `refactor` |
| `propagate-concurrency-contract@1` | `T3-semantic-judgement` | `decisions-required` | in-place | `refactor` |
| `propagate-dependency@1` | `T1-explicit-policy` | `review` | in-place | `refactor` |
| `recompose-source-family@1` | `T0-equivalent` | `automatic` | in-place | `equivalent` |
| `replace-fixed-buffer-with-inline-array@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `replace-pointer-count-with-span@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `reserve-collection-capacity@1` | `T1-explicit-policy` | `review` | in-place | `refactor` |
| `reuse-working-buffer@1` | `T2-constrained-synthesis` | `decisions-required` | in-place | `refactor` |
| `scaffold-declarative-recipe@1` | `T1-explicit-policy` | `review` | in-place | `additive` |
| `scaffold-swiftui-feature@1` | `T2-constrained-synthesis` | `review` | managed, one-shot | `additive` |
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

## `add-app-intent@1`

Generates a bounded App Intent that delegates to one exact existing static async domain command.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: complete-task-intent
recipe: add-app-intent@1
intent: { name: CompleteTaskIntent, title: Complete Task, description: Completes an existing task. }
parameter: { name: taskID, type: String, title: Task }
command: { type: CompleteTaskCommand, method: perform }
availability: { platform: macOS, introduced: "14.0" }
output: Sources/AppIntents/CompleteTaskIntent.swift
ownership: managed
```

## `add-enum-case@1`

Adds one syntax-validated enum case and reports unproven switch consequences.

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

## `add-navigation-destination@1`

Propagates one explicit destination through uniquely anchored route, parser, router and platform presentation sites.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-review-route
recipe: add-navigation-destination@1
route: { name: taskReview, payload: Int, urlPattern: /tasks/:id/review, presentationTitle: Task }
restoration: restorable
platforms: [iPhone, Mac]
sites:
  - { path: Sources/App/Route.swift, symbol: Route.taskReview, role: route, anchor: "    // swiftassist:routes" }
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

## `adopt-noncopyable-resource@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-adopt-noncopyable-resource
recipe: adopt-noncopyable-resource@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `adopt-ownership-parameter-contract@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-adopt-ownership-parameter-contract
recipe: adopt-ownership-parameter-contract@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `bound-cache-storage@1`

Applies explicit NSCache count/cost bounds at one exact cache lifecycle anchor.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: bound-cache-storage-intent
recipe: bound-cache-storage@1
cache:
  property: searchCache
  maximumCount: 1000
  maximumCostBytes: 67108864
  eviction: cost-and-count
  memoryPressure: clear
site: { path: Sources/Search/Cache.swift, anchor: "init() {", indentation: "    " }
ownership: in-place
```

## `capture-required-values@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-capture-required-values
recipe: capture-required-values@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `clear-transient-storage-at-lifecycle@1`

Clears one explicitly named optional or collection property at an explicitly anchored lifecycle point.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: clear-transient-storage-at-lifecycle-intent
recipe: clear-transient-storage-at-lifecycle@1
storage: { property: importBuffer, action: remove-all, capacity: release }
lifecycle: { event: importFinished }
site: { path: Sources/Import/Importer.swift, anchor: "func importFinished() {", indentation: "    " }
ownership: in-place
```

## `correct-swiftui-state-ownership@1`

Produces a strict, read-only semantic decision packet and never emits source operations.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-correct-swiftui-state-ownership
recipe: correct-swiftui-state-ownership@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `derive-representation-adapter@1`

Generates a complete bidirectional adapter for explicitly direct or renamed fields and abstains from lossy or transformed policy.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-persistence-adapter
recipe: derive-representation-adapter@1
types: { domain: Task, representation: PersistedTask }
fields:
  - { domain: id, representation: id, policy: direct }
  - { domain: title, representation: storedTitle, policy: renamed }
historicalFixtures: [Tests/Fixtures/task-v1.json]
imports: [Foundation]
output: Sources/Adapters/Task+PersistedTask.swift
ownership: managed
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

## `eliminate-intermediate-collections@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-eliminate-intermediate-collections
recipe: eliminate-intermediate-collections@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `enable-strict-memory-safety@1`

Adds the exact Xcode strict-memory-safety build setting at one explicitly anchored target configuration.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: enable-strict-memory-safety-intent
recipe: enable-strict-memory-safety@1
target: { name: App }
site:
  path: App.xcodeproj/project.pbxproj
  anchor: "SWIFT_VERSION = 6.0;"
  indentation: "                "
ownership: in-place
```

## `establish-task-ownership@1`

Produces a strict, read-only semantic decision packet and never emits source operations.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-establish-task-ownership
recipe: establish-task-ownership@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `establish-task-ownership@2`

Verifies supplied task lifecycle/capture/execution decisions and adds only missing cancellation and clearing statements at exact member methods.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-import-ownership
recipe: establish-task-ownership@2
task:
  owner: { symbol: TaskImportViewModel }
  property: importTask
  creationSite: startImport
lifecycle:
  ownerKind: view-model
  cancellationSites: [cancelImport, deinit]
  clearingSites: [importFinished, importFailed]
  replacementPolicy: cancel-before-replace
execution:
  detached: false
  inheritActor: true
  resultConsumer: importFinished
  errorConsumer: importFailed
capture:
  self: strong
  rationale: Required work keeps the owner alive until completion.
verification:
  tests: [TaskImportViewModelTests/importCompletes, TaskImportViewModelTests/cancelStopsImport]
  requireRetentionChainReview: true
ownership: in-place
```

## `evolve-codable-model@1`

Adds one optional same-key property to an exact synthesized-Codable struct, bound to old/new JSON payloads and explicit compatibility tests.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-note-evolution
recipe: evolve-codable-model@1
target: { symbol: Task }
property: { name: note, type: String?, codingKey: note, missingKeyDefault: 'nil', access: public }
encodingPolicy: synthesized-omit-nil
historicalFixtures: [Tests/Fixtures/task-v1.json]
newPayloadFixtures: [Tests/Fixtures/task-v2.json]
compatibilityTests: [Tests/TaskCodableCompatibilityTests.swift]
unknownEnumPolicy: not-applicable
ownership: in-place
```

## `evolve-persistence-schema@1`

Produces a strict, read-only semantic decision packet and never emits source operations.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-evolve-persistence-schema
recipe: evolve-persistence-schema@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `harden-actor-reentrancy@1`

Produces a strict, read-only semantic decision packet and never emits source operations.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-harden-actor-reentrancy
recipe: harden-actor-reentrancy@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `introduce-autorelease-boundary@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-introduce-autorelease-boundary
recipe: introduce-autorelease-boundary@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `introduce-copy-on-write-storage@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-introduce-copy-on-write-storage
recipe: introduce-copy-on-write-storage@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `isolate-unsafe-memory-boundary@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-isolate-unsafe-memory-boundary
recipe: isolate-unsafe-memory-boundary@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `migrate-callback-to-async@1`

Produces a strict, read-only semantic decision packet and never emits source operations.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-migrate-callback-to-async
recipe: migrate-callback-to-async@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `optimize-measured-hot-path@1`

Produces a strict, read-only semantic decision packet and never emits source operations.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-optimize-measured-hot-path
recipe: optimize-measured-hot-path@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `propagate-concurrency-contract@1`

Produces a strict, read-only semantic decision packet and never emits source operations.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-propagate-concurrency-contract
recipe: propagate-concurrency-contract@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `propagate-dependency@1`

Applies exact, uniquely anchored dependency insertions at explicitly declared composition and forwarding sites.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: weather-service-propagation
recipe: propagate-dependency@1
dependency: { name: weatherService, type: WeatherService }
providers: { live: LiveWeatherService, test: StubWeatherService, preview: PreviewWeatherService }
sites:
  - { path: Sources/App/AppDependencies.swift, symbol: AppDependencies.weatherService, role: owner, anchor: "    // swiftassist:dependencies" }
ownership: in-place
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

## `replace-fixed-buffer-with-inline-array@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-replace-fixed-buffer-with-inline-array
recipe: replace-fixed-buffer-with-inline-array@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `replace-pointer-count-with-span@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-replace-pointer-count-with-span
recipe: replace-pointer-count-with-span@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `reserve-collection-capacity@1`

Adds an explicitly bounded capacity reservation at one exact source anchor.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: reserve-collection-capacity-intent
recipe: reserve-collection-capacity@1
collection: { name: result, bound: values.count }
site: { path: Sources/App/Builder.swift, anchor: "var result: [Item] = []", indentation: "    " }
evidence: []
ownership: in-place
```

## `reuse-working-buffer@1`

Produces a strict ownership-memory admission packet and deliberately performs no source mutation.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: inspect-reuse-working-buffer
recipe: reuse-working-buffer@1
target: { symbol: ExactTarget }
decisions: {}
evidence: []
ownership: in-place
```

## `scaffold-declarative-recipe@1`

Creates an explicitly incomplete declarative recipe and acceptance bundle; it grants no recipe authority until reviewed, tested, signed, admitted, and published.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: scaffold-selection-command
recipe: scaffold-declarative-recipe@1
candidateAssessmentSHA256: <64 lowercase hex characters>
candidateApprovalSHA256: <SHA-256 of signed reviewer approval JSON>
candidate:
  id: northstar-selection-command
  version: 1
  title: Northstar selection command
  summary: Adds the exact reviewed command surfaces.
  transformationClass: T1-explicit-policy
```

## `scaffold-swiftui-feature@1`

Creates one cohesive view-and-state-owner source with an injected async action and no generated domain behavior or protocol.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: task-progress-feature
recipe: scaffold-swiftui-feature@1
feature: { name: TaskProgress, title: Task Progress }
action: { name: refresh, label: Refresh }
output: Sources/Features/TaskProgressFeature.swift
ownership: one-shot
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
