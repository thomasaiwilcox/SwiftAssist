# SwiftAssist v3 Rule Registry (analysis schema 2)

Generated from the executable registry. Do not edit rule counts by hand.

| Rule ID | Category | Roles | Evidence | Provenance | Required capabilities | Fix policy |
| --- | --- | --- | --- | --- | --- | --- |
| `arc-churn` | performance | production, test | advisory | syntax | syntax | none |
| `collection-capacity-opportunity` | performance | production, test | advisory | syntax | syntax | none |
| `combine-retain-cycle` | memory | production, test | advisory | syntax | syntax | review-only |
| `container-in-loop` | performance | production, test | advisory | syntax | syntax | none |
| `copy-on-write` | performance | production, test | advisory | syntax | syntax | none |
| `escaping-reference` | memory | production, test | advisory | syntax | syntax | none |
| `exclusive-access` | memory | production, test | deterministic | compiler | compiler | none |
| `large-value-type` | performance | production, test | advisory | syntax | syntax | none |
| `protocol-existential` | performance | production, test | advisory | syntax | syntax | none |
| `repeated-allocation` | performance | production, test | advisory | syntax | syntax | none |
| `stored-closure-owner-cycle` | memory | production, test | advisory | syntax | syntax | none |
| `stored-task-retention-chain` | memory | production, test | advisory | syntax | syntax | none |
| `strict-memory-safety-disabled` | safety | production, test | deterministic | project-graph | project-evidence | none |
| `string-concatenation-loop` | performance | production, test | advisory | syntax | syntax | none |
| `subscription-owner-cycle` | memory | production, test | advisory | syntax | syntax | none |
| `task-lifecycle-undeclared` | memory | production, test | advisory | syntax | syntax | none |
| `unowned-async` | concurrency | production, test | advisory | syntax | syntax | review-only |
| `unowned-capture` | safety | production, test | advisory | syntax | syntax | none |
| `unowned-lifetime-unproven` | memory | production, test | advisory | syntax | syntax | none |
| `weak-delegate` | memory | production, test | advisory | syntax | syntax | none |
| `weak-self-capture` | memory | production, test | advisory | syntax | syntax | none |

Total registered rules: 21

## `arc-churn`

Reports explicit reference allocations and capture leads in loops. Aggregate collection-operation leads require an explicitly annotated hot path by default; iterator expressions are excluded because they execute once.

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `checkArrayOperations` | `boolean` | true | — |
| `checkClosureCaptures` | `boolean` | false | — |
| `checkHigherOrderFunctions` | `boolean` | false | — |
| `checkHotPaths` | `boolean` | true | — |
| `checkOptionalChaining` | `boolean` | false | — |
| `checkPropertyAccess` | `boolean` | false | — |
| `maxRetainsInLoop` | `integer` | 10 | — |
| `requireHotPathAnnotation` | `boolean` | true | — |

## `collection-capacity-opportunity`

Reports empty local collections populated from a visible sequence without an explicit capacity decision

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `info` severity
- Fix policy: `none`

## `combine-retain-cycle`

Reports owner-stored Combine subscription chains whose sink closure strongly captures that owner

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `review-only`

## `container-in-loop`

Reports non-empty standard-library container construction inside explicitly performance-critical loops

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `requireHotPathAnnotation` | `boolean` | true | — |

## `copy-on-write`

Reports undocumented copy-on-write collection aliases that are subsequently mutated within one covered function

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `info` severity
- Fix policy: `none`

## `escaping-reference`

Identifies syntax-proven escaping closures whose captures may extend object lifetimes

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `allowCapturingSelf` | `boolean` | false | — |
| `allowWeakReferences` | `boolean` | true | — |
| `maxClosureCaptureCount` | `integer` | 5 | — |

## `exclusive-access`

Reports compiler-diagnosed overlapping accesses that violate Swift's exclusivity law

- Category: `memory`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `none`

## `large-value-type`

Reports duplicate bindings of large local value types inside explicitly performance-critical callables

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `info` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `maxStructSize` | `integer` | 256 | — |
| `requireHotPathAnnotation` | `boolean` | true | — |

## `protocol-existential`

Reports explicit existential types in declared hot paths where dispatch or boxing cost is unmeasured

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `info` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `requireHotPathAnnotation` | `boolean` | true | — |

## `repeated-allocation`

Detects repeated allocations and performance anti-patterns that can impact performance

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `checkArrayGrowth` | `boolean` | true | — |
| `checkClosureAllocation` | `boolean` | true | — |
| `checkStringConcatenation` | `boolean` | true | — |
| `maxArrayLiteralSize` | `integer` | 10 | — |
| `maxLoopAllocations` | `integer` | 3 | — |

## `stored-closure-owner-cycle`

Reports a closed static owner-to-stored-closure-to-owner retaining path

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `stored-task-retention-chain`

Reports a closed static owner-to-stored-task-to-closure-to-owner retaining path

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `strict-memory-safety-disabled`

Validates strict memory safety enablement for an exact target and build configuration from authoritative project evidence

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-evidence`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

## `string-concatenation-loop`

Detects syntactically proven String values rebuilt from their prior value inside potentially unbounded loops

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `subscription-owner-cycle`

Reports a closed static owner-to-subscription-to-callback-to-owner retaining path

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `task-lifecycle-undeclared`

Reports stored task handles with no source-visible cancellation or clearing path

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `unowned-async`

Detects dangerous use of [unowned self] in async closures that may outlive the object

- Category: `concurrency`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `review-only`

## `unowned-capture`

Flags [unowned self] in escaping closures as potentially unsafe; prefer [weak self]

- Category: `safety`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `unowned-lifetime-unproven`

Reports unowned ownership edges for which source syntax cannot establish lifetime dominance

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `weak-delegate`

Reports strong stored instance properties with delegate-like names or types for ownership review

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `weak-self-capture`

Detects closures stored by a reference type that strongly capture self

- Category: `memory`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`
