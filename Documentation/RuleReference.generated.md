# SwiftAssist v3 Rule Registry (analysis schema 2)

Generated from the executable registry. Do not edit rule counts by hand.

| Rule ID | Category | Roles | Evidence | Provenance | Required capabilities | Fix policy |
| --- | --- | --- | --- | --- | --- | --- |
| `actor-isolation` | concurrency | production, test | deterministic | compiler | compiler | none |
| `actor-reentrancy-issue` | concurrency | production, test | advisory | syntax | syntax | none |
| `api-availability` | safety | production, test | deterministic | compiler | compiler | none |
| `app-extension-api` | safety | production, test | deterministic | compiler | compiler | none |
| `apple-build-configuration` | architecture | production, test | deterministic | project-graph | project-evidence | none |
| `apple-bundle-resource` | safety | production, test | deterministic | project-graph | project-evidence | none |
| `apple-persistence-configuration` | safety | production, test | deterministic | project-graph | project-evidence | none |
| `apple-privacy-metadata` | security | production, test | deterministic | project-graph | project-evidence | none |
| `apple-target-capability` | safety | production, test | deterministic | project-graph | project-evidence | none |
| `arc-churn` | performance | production, test | advisory | syntax | syntax | none |
| `assertion-coverage` | testing | test | advisory | syntax | syntax | none |
| `async-test-timeout` | testing | test | deterministic | syntax | syntax | none |
| `circular-dependency` | architecture | production, test | deterministic | project-graph | project-graph, syntax | none |
| `code-duplication` | duplication | production, test | advisory | project-graph | project-graph, syntax | none |
| `collection-capacity-opportunity` | performance | production, test | advisory | syntax | syntax | none |
| `combine-retain-cycle` | memory | production, test | advisory | syntax | syntax | review-only |
| `concealed-error` | safety | production, test | advisory | syntax | syntax | none |
| `container-in-loop` | performance | production, test | advisory | syntax | syntax | none |
| `copy-on-write` | performance | production, test | advisory | syntax | syntax | none |
| `coupling-metrics` | architecture | production, test | advisory | project-graph | project-graph, syntax | none |
| `critical-section-await` | concurrency | production, test | deterministic | compiler | compiler | none |
| `cyclomatic-complexity` | complexity | production, test | deterministic | syntax | syntax | none |
| `data-race` | concurrency | production, test | deterministic | compiler | compiler | none |
| `dead-code` | architecture | production, test | advisory | project-graph | project-graph, syntax | review-only |
| `deprecated-api` | safety | production, test | deterministic | compiler | compiler | none |
| `deterministic-code` | testing | test | advisory | syntax | syntax | none |
| `dynamic-cast` | safety | production, test | advisory | syntax | syntax | none |
| `eager-file-materialization` | performance | production, test | advisory | syntax | syntax | none |
| `escaping-reference` | memory | production, test | advisory | syntax | syntax | none |
| `exclusive-access` | memory | production, test | deterministic | compiler | compiler | none |
| `fatal-error` | safety | production, test | deterministic | syntax | syntax | none |
| `file-family-drift` | architecture | production, test | deterministic | project-graph | project-graph, syntax | none |
| `file-fragmentation` | architecture | production, test | advisory | project-graph | project-graph, syntax | none |
| `file-length` | complexity | production, test | deterministic | syntax | syntax | none |
| `fire-and-forget-task` | concurrency | production, test | advisory | syntax | syntax | none |
| `flaky-test-pattern` | testing | test | advisory | syntax | syntax | none |
| `force-cast` | safety | production, test | deterministic | syntax | syntax | review-only |
| `force-try` | safety | production, test | deterministic | syntax | syntax | review-only |
| `force-unwrap` | safety | production, test | deterministic | syntax | syntax | review-only |
| `foundation-in-core` | architecture | production, test | deterministic | project-graph | project-graph, syntax | none |
| `function-length` | complexity | production, test | deterministic | syntax | syntax | none |
| `global-state` | architecture | production, test | deterministic | compiler | compiler | none |
| `god-class` | architecture | production, test | advisory | syntax | syntax | none |
| `hardcoded-secrets` | security | production, test | advisory | syntax | syntax | none |
| `hot-path-validation` | performance | production, test | advisory | syntax | syntax | none |
| `import-direction` | architecture | production, test | deterministic | project-graph | project-graph, syntax | none |
| `insecure-crypto` | security | production, test | deterministic | semantic | semantic | none |
| `large-value-type` | performance | production, test | advisory | syntax | syntax | none |
| `layered-dependencies` | architecture | production, test | deterministic | project-graph | project-graph, syntax | none |
| `main-actor-blocking` | concurrency | production, test | deterministic | compiler | compiler | none |
| `main-thread-ui` | concurrency | production, test | deterministic | compiler | compiler | none |
| `module-boundary` | architecture | production, test | deterministic | project-graph | project-graph, syntax | none |
| `mutable-static` | safety | production, test | deterministic | compiler | compiler | none |
| `nesting-depth` | complexity | production, test | deterministic | syntax | syntax | none |
| `non-sendable-capture` | concurrency | production, test | deterministic | compiler | compiler | none |
| `optional-chaining-depth` | complexity | production, test | deterministic | syntax | syntax | none |
| `parameter-count` | complexity | production, test | deterministic | syntax | syntax | none |
| `post-read-size-limit` | safety | production, test | advisory | syntax | syntax | none |
| `print-in-production` | safety | production | deterministic | syntax | syntax | review-only |
| `protocol-existential` | performance | production, test | advisory | syntax | syntax | none |
| `regex-compilation-in-loop` | performance | production, test | advisory | syntax | syntax | none |
| `repeated-allocation` | performance | production, test | advisory | syntax | syntax | none |
| `resource-leak` | safety | production, test | advisory | syntax | syntax | review-only |
| `sensitive-logging` | security | production, test | advisory | syntax | syntax | none |
| `sql-injection-pattern` | security | production, test | advisory | syntax | syntax | none |
| `stored-closure-owner-cycle` | memory | production, test | advisory | syntax | syntax | none |
| `stored-task-retention-chain` | memory | production, test | advisory | syntax | syntax | none |
| `strict-memory-safety-disabled` | safety | production, test | deterministic | project-graph | project-evidence | none |
| `string-concatenation-loop` | performance | production, test | advisory | syntax | syntax | none |
| `subscription-owner-cycle` | memory | production, test | advisory | syntax | syntax | none |
| `swallowed-error` | safety | production, test | advisory | syntax | syntax | none |
| `swiftui-view-body-complexity` | complexity | production, test | advisory | syntax | syntax | none |
| `task-detached` | concurrency | production, test | advisory | syntax | syntax | none |
| `task-lifecycle-undeclared` | memory | production, test | advisory | syntax | syntax | none |
| `test-isolation` | testing | test | advisory | syntax | syntax | none |
| `try-optional-usage` | safety | production, test | advisory | syntax | syntax | none |
| `unbounded-document-read` | safety | production, test | advisory | syntax | syntax | none |
| `unimplemented-code` | safety | production, test | deterministic | syntax | syntax | none |
| `unowned-async` | concurrency | production, test | advisory | syntax | syntax | review-only |
| `unowned-capture` | safety | production, test | advisory | syntax | syntax | none |
| `unowned-lifetime-unproven` | memory | production, test | advisory | syntax | syntax | none |
| `unsafe-documentation` | safety | production, test | deterministic | syntax | syntax | none |
| `unstructured-task` | concurrency | production, test | advisory | syntax | syntax | none |
| `weak-delegate` | memory | production, test | advisory | syntax | syntax | none |
| `weak-self-capture` | memory | production, test | advisory | syntax | syntax | none |

Total registered rules: 85

## `actor-isolation`

Detects potential actor isolation violations

- Category: `concurrency`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

## `actor-reentrancy-issue`

Reports actor-state mutation followed by a branch-compatible suspension and later state access

- Category: `concurrency`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `api-availability`

Reports compiler-proven API use unavailable for the target's effective deployment platform and version

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

## `app-extension-api`

Reports compiler-proven use of APIs unavailable to the effective app-extension target

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

## `apple-build-configuration`

Validates resolved language, concurrency, deployment, optimization, and build settings against explicit project policy

- Category: `architecture`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-evidence`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `requiredBuildSettings` | `string-array` | [] | — |

## `apple-bundle-resource`

Validates asset, localization, privacy, icon, and declared resource membership from authoritative project evidence

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-evidence`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `requiredResources` | `string-array` | [] | — |

## `apple-persistence-configuration`

Validates persistence, CloudKit, iCloud, schema, and multi-target storage contracts from authoritative project evidence

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-evidence`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `requiredPersistenceFacts` | `string-array` | [] | — |

## `apple-privacy-metadata`

Validates purpose strings and privacy-manifest requirements from authoritative target and SDK evidence

- Category: `security`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-evidence`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `requiredNonEmptyInfoPlistKeys` | `string-array` | [] | — |
| `requiredPrivacyAccessedAPITypes` | `string-array` | [] | — |

## `apple-target-capability`

Validates target capabilities, entitlements, background modes, and shared-container alignment from authoritative project evidence

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-evidence`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `requiredAppGroups` | `string-array` | [] | — |
| `requiredBackgroundModes` | `string-array` | [] | — |
| `requiredEntitlements` | `string-array` | [] | — |
| `requiredICloudContainers` | `string-array` | [] | — |
| `requiredInfoPlistValues` | `string-array` | [] | — |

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

## `assertion-coverage`

Detects test methods without any assertions, which may indicate incomplete tests

- Category: `testing`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `assertionFunctionNames` | `string-array` | [] | — |

## `async-test-timeout`

Detects excessive timeouts and sleep calls in test code that slow down test suites

- Category: `testing`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `maxSleepSeconds` | `double` | 5.0 | — |
| `maxTimeoutSeconds` | `double` | 30.0 | — |

## `circular-dependency`

Detects cycles in the configured source-module import graph

- Category: `architecture`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `sourceModuleMappings` | `string-array` | [] | — |

## `code-duplication`

Finds repeated implementation regions that may benefit from a shared abstraction

- Category: `duplication`
- Evidence: `advisory`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `analyzeFuzzyTestMatches` | `boolean` | false | — |
| `analyzeTests` | `boolean` | true | — |
| `compareAcrossModules` | `boolean` | false | — |
| `excludeGenerated` | `boolean` | true | — |
| `maxCandidatesPerRegion` | `integer` | 64 | — |
| `minimumBehavioralSimilarity` | `double` | 0.8 | — |
| `minimumStatements` | `integer` | 6 | — |
| `minimumStructuralSimilarity` | `double` | 0.82 | — |
| `minimumTokens` | `integer` | 50 | — |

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

## `concealed-error`

Detects errors that are caught but not properly handled; encourages explicit error propagation or recovery

- Category: `safety`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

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

## `coupling-metrics`

Detects types with problematic coupling characteristics

- Category: `architecture`
- Evidence: `advisory`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `instabilityThreshold` | `double` | 0.8 | — |
| `maxAfferentCoupling` | `integer` | 15 | — |
| `maxEfferentCoupling` | `integer` | 12 | — |

## `critical-section-await`

Reports await expressions proven to execute while a resolved lock is held

- Category: `concurrency`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `none`

## `cyclomatic-complexity`

Enforces an exact per-callable cyclomatic complexity limit

- Category: `complexity`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `checkAccessors` | `boolean` | false | — |
| `checkInitializers` | `boolean` | true | — |
| `excludeGenerated` | `boolean` | true | — |
| `excludeTestFunctions` | `boolean` | true | — |
| `ignoreSingleSwitchMappings` | `boolean` | true | — |
| `maxComplexity` | `integer` | 10 | — |

## `data-race`

Reports compiler-diagnosed mutation of captured local state in concurrently executing code

- Category: `concurrency`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `none`

## `dead-code`

Identifies unused functions, types, and properties across the codebase

- Category: `architecture`
- Evidence: `advisory`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `review-only`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `entryPointAttributes` | `string-array` | — | — |
| `entryPointFilePatterns` | `string-array` | — | — |
| `ignoredPatterns` | `string-array` | — | — |
| `ignoredPrefixes` | `string-array` | — | — |
| `minimumConfidence` | `string` | high | high, low, medium |
| `mode` | `string` | — | executable, hybrid, library |
| `treatOpenAsEntryPoint` | `boolean` | — | — |
| `treatPublicAsEntryPoint` | `boolean` | — | — |

## `deprecated-api`

Detects calls to deprecated APIs; encourages migration to recommended alternatives

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `info` severity
- Fix policy: `none`

## `deterministic-code`

Advises on implicit clocks and randomness in tests

- Category: `testing`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `dynamic-cast`

Identifies scopes that repeatedly inspect the same value with runtime type operations

- Category: `safety`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `info` severity
- Fix policy: `none`

## `eager-file-materialization`

Detects whole-file Data reads used only for hashing, byte equality, or unchanged file copying

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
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

## `fatal-error`

Reports unqualified or Swift-qualified fatalError, preconditionFailure, and assertionFailure call spellings

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `none`

## `file-family-drift`

Enforces explicitly configured source-family layout without inferring architecture

- Category: `architecture`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `none`

## `file-fragmentation`

Reports cohesive source families whose physical split increases navigation cost

- Category: `architecture`
- Evidence: `advisory`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

## `file-length`

Enforces an exact physical source-line limit per file

- Category: `complexity`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `excludeGenerated` | `boolean` | true | — |
| `maxFileLength` | `integer` | 400 | — |

## `fire-and-forget-task`

Reports Task handles that are immediately discarded, preventing cancellation and result observation

- Category: `concurrency`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `flaky-test-pattern`

Detects patterns that commonly cause flaky or non-deterministic tests

- Category: `testing`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `force-cast`

Detects force casts (as!) that can crash at runtime; use conditional casting (as?) or guard let instead

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `review-only`

## `force-try`

Detects force try statements which can crash the application

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `review-only`

## `force-unwrap`

Detects force unwrapping of optional values

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `review-only`

## `foundation-in-core`

Enforces configured forbidden modules in configured path components

- Category: `architecture`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `forbiddenModules` | `string-array` | [] | — |
| `restrictedPathComponents` | `string-array` | [] | — |

## `function-length`

Enforces an exact physical source-line span for each callable

- Category: `complexity`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `checkAccessors` | `boolean` | false | — |
| `checkInitializers` | `boolean` | true | — |
| `excludeGenerated` | `boolean` | true | — |
| `excludeTestFunctions` | `boolean` | true | — |
| `maxFunctionLength` | `integer` | 50 | — |

## `global-state`

Detects compiler-diagnosed nonisolated mutable variables at file scope

- Category: `architecture`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

## `god-class`

Advises when class metrics from multiple evidence dimensions corroborate an architectural review lead

- Category: `architecture`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `maxDependencies` | `integer` | 10 | — |
| `maxLines` | `integer` | 200 | — |
| `maxMethods` | `integer` | 15 | — |
| `maxProperties` | `integer` | 15 | — |
| `minimumExceededMetrics` | `integer` | 2 | — |

## `hardcoded-secrets`

Reports secret-shaped literals and sensitive literal bindings for credential review

- Category: `security`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

## `hot-path-validation`

Validates that @hotPath annotated code meets strict performance requirements

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `flagAsyncInHotPath` | `boolean` | true | — |
| `flagHeapAllocations` | `boolean` | true | — |
| `maxComplexityInHotPath` | `integer` | 5 | — |
| `maxLengthInHotPath` | `integer` | 30 | — |
| `maxNestingInHotPath` | `integer` | 3 | — |

## `import-direction`

Enforces configured forbidden modules, anchored module globs, test imports, and import-count limits

- Category: `architecture`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `allowTestImports` | `boolean` | true | — |
| `forbiddenImportPatterns` | `string-array` | [] | — |
| `forbiddenImports` | `string-array` | [] | — |
| `maxImportsPerFile` | `integer` | — | — |

## `insecure-crypto`

Reports semantically resolved references to explicitly prohibited cryptographic APIs

- Category: `security`
- Evidence: `deterministic`
- Provenance: `semantic`
- Required capabilities: `semantic`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `prohibitedCryptoAPIs` | `string-array` | [] | — |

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

## `layered-dependencies`

Enforces configured forbidden dependencies between explicitly mapped layers

- Category: `architecture`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `forbiddenLayerDependencies` | `string-array` | [] | — |
| `moduleLayerMappings` | `string-array` | [] | — |
| `sourceLayerMappings` | `string-array` | [] | — |

## `main-actor-blocking`

Detects blocking calls (sync I/O, sleep, etc.) on the main actor/thread

- Category: `concurrency`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

## `main-thread-ui`

Detects compiler-diagnosed mutations of main actor-isolated AppKit or UIKit properties

- Category: `concurrency`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `none`

## `module-boundary`

Enforces configured forbidden modules and directed module import boundaries

- Category: `architecture`
- Evidence: `deterministic`
- Provenance: `project-graph`
- Required capabilities: `project-graph`, `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `forbiddenModuleDependencies` | `string-array` | [] | — |
| `forbiddenModules` | `string-array` | [] | — |
| `maxModuleDependencies` | `integer` | — | — |
| `sourceModuleMappings` | `string-array` | [] | — |

## `mutable-static`

Detects compiler-diagnosed nonisolated mutable static stored properties

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

## `nesting-depth`

Enforces an exact maximum control-flow nesting depth per callable

- Category: `complexity`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `countClosureNesting` | `boolean` | false | — |
| `countSwitchCases` | `boolean` | false | — |
| `excludeTestFunctions` | `boolean` | true | — |
| `maxNestingDepth` | `integer` | 5 | — |

## `non-sendable-capture`

Detects non-Sendable types captured in asynchronous contexts which can cause data races

- Category: `concurrency`
- Evidence: `deterministic`
- Provenance: `compiler`
- Required capabilities: `compiler`
- Source roles: `production`, `test`
- Default: enabled at `error` severity
- Fix policy: `none`

## `optional-chaining-depth`

Enforces an exact optional-chaining depth per postfix expression

- Category: `complexity`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `maxDepth` | `integer` | 4 | — |

## `parameter-count`

Enforces an exact declared-parameter limit per callable

- Category: `complexity`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `checkInitializers` | `boolean` | true | — |
| `excludeTestFunctions` | `boolean` | true | — |
| `maxParameterCount` | `integer` | 5 | — |

## `post-read-size-limit`

Detects Data(contentsOf:) reads followed by a guard size limit that cannot bound the read

- Category: `safety`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `print-in-production`

Reports unqualified or Swift-qualified print, dump, and debugPrint calls in non-test source outside exact #if DEBUG clauses

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`
- Default: enabled at `warning` severity
- Fix policy: `review-only`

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

## `regex-compilation-in-loop`

Detects regex compilation inside loops which is expensive

- Category: `performance`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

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

## `resource-leak`

Reports opened Foundation streams and Swift System file descriptors without visible cleanup or ownership transfer

- Category: `safety`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `review-only`

## `sensitive-logging`

Detects logging of sensitive data like passwords, tokens, API keys, and PII

- Category: `security`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

## `sql-injection-pattern`

Reports interpolated SQL statement literals whose parameter binding and input trust are unproven

- Category: `security`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `error` severity
- Fix policy: `none`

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

## `swallowed-error`

Reports unexplained empty and logging-only catch blocks for control-flow review

- Category: `safety`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `swiftui-view-body-complexity`

Detects overly complex SwiftUI View body properties that should be extracted

- Category: `complexity`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `maxComplexity` | `integer` | 10 | — |

## `task-detached`

Discourages Task.detached unless explicitly documented; prefer structured concurrency

- Category: `concurrency`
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

## `test-isolation`

Detects shared mutable state between tests that can cause flaky or order-dependent tests

- Category: `testing`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `try-optional-usage`

Reports discarded try? errors unless cleanup is proven or a best-effort reason is documented

- Category: `safety`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `unbounded-document-read`

Detects eager Data or String file reads passed to known structured-document decoders

- Category: `safety`
- Evidence: `advisory`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: disabled at `warning` severity
- Fix policy: `none`

## `unimplemented-code`

Inventories TODO:/FIXME: debt markers separately from exact fatalError placeholder messages

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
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

## `unsafe-documentation`

Requires documentation for unsafe operations explaining why they are safe

- Category: `safety`
- Evidence: `deterministic`
- Provenance: `syntax`
- Required capabilities: `syntax`
- Source roles: `production`, `test`
- Default: enabled at `warning` severity
- Fix policy: `none`

| Option | Type | Default | Allowed values |
| --- | --- | --- | --- |
| `operations` | `string-array` | [force-cast, force-try, force-unwrap, unchecked-sendable, unsafe-bit-cast, unsafe-pointer, unsafely-unwrapped] | force-cast, force-try, force-unwrap, unchecked-sendable, unsafe-bit-cast, unsafe-pointer, unsafely-unwrapped |

## `unstructured-task`

Detects unstructured Task creation that should use structured concurrency

- Category: `concurrency`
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
