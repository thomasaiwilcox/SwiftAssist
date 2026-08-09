# Ownership and Memory Policy

`.swiftassist/memory.yml` is an optional strict repository declaration. It
defines general ownership contracts and zones alongside lifecycle,
unique-resource, cache, unsafe-boundary, protected-hot-path, and runtime-budget
contracts. It does not infer product intent and grants no
transformation authority.

Memory review requires either a discovered policy or an explicit `--policy`.
Inspection may run without one and reports policy coverage as unavailable.

## Discovery

Discovery uses the first existing path in this order:

1. `.swiftassist/memory.yml`
2. `.swiftassist/memory.yaml`
3. `.strictswift/memory.yml`
4. `.strictswift/memory.yaml`

The `.strictswift` forms are compatibility paths. An explicit `--policy` must
resolve inside the repository root; symlink or parent traversal escapes are
rejected.

## Complete example

```yaml
schema: 2
format: swiftassist-memory-policy

ownershipZones:
  - id: persistence-resources
    paths:
      - Sources/Persistence/**
    mode: resource-strict
    requirements:
      compilerOwnershipEvidenceOnChange: required
  - id: domain-ownership
    paths:
      - Sources/Domain/**
    mode: ownership-aware

ownershipContracts:
  - id: write-transaction
    subject:
      module: Persistence
      symbol: WriteTransaction
      kind: resource
    model: unique
    transfer:
      mode: permitted
    lifetime: explicit-terminal-operation
    escape:
      storedClosure: forbidden
      detachedTask: forbidden
      objectiveC: forbidden
  - id: task-repository-root
    subject:
      module: Domain
      symbol: TaskRepository
      kind: service
    model: repository-root
    lifetime: application
    permittedOwners:
      - DependencyContainer
    forbiddenOwners:
      - TaskRowViewModel

strictMemorySafety:
  requiredTargets:
    - AppCore
  permittedUnsafeBoundaries:
    - id: sqlite-row-buffer
      symbol: Persistence.SQLiteRowBuffer
      rationale: Bounds-checked adapter around the SQLite C row API.
      approvedBy: architecture-review-221
      reviewAfter: 2027-02-01

hotPaths:
  - id: task-availability
    symbols:
      - Domain.TaskAvailabilityEvaluator.evaluate
    requireCompilerOwnershipEvidenceOnChange: true
    compilerBudgets:
      maximumCopySiteDelta: 0
      maximumDestroySiteDelta: 0
      maximumRetainSiteDelta: 0
      maximumReleaseSiteDelta: 0
      maximumHeapAllocationSiteDelta: 0
      maximumBoxAllocationSiteDelta: 0
      maximumClosureContextSiteDelta: 0
    runtimeScenarios:
      - availability-20000

lifecycles:
  - id: task-import
    owner: Features.Import.TaskImportViewModel
    member: importTask
    kind: stored-task
    cancellation:
      - cancelImport
      - deinit
    clearing:
      - importFinished
      - importFailed
    resultConsumer: importFinished
    errorConsumer: importFailed
    replacementPolicy: cancel-before-replace

uniqueResources:
  - type: Persistence.WriteTransaction
    terminalOperations:
      - commit
      - rollback
    destructionFallback: rollback
    transferable: true

caches:
  - symbol: Search.SearchIndexCache
    maximumCount: 10000
    maximumCostBytes: 67108864
    eviction: cost-and-memory-pressure
    memoryPressureAction: clear

runtimeBudgets:
  - scenario: availability-20000
    metric: peak-footprint-bytes
    minimumSamples: 7
    statistic: median
    maximumVariance: 1000000000000
    maximumAbsoluteValue: 220000000
    maximumAbsoluteRegression: 8000000
    maximumRelativeRegression: 0.05
```

## Field contracts

| Section | Declares | Review behavior |
| --- | --- | --- |
| `ownershipZones` | Gradually adopted path scopes with explicit expanded requirements | Changed governed paths require only the evidence and declarations specified by the mode and requirements |
| `ownershipContracts` | Stable subjects, ownership model, transfer, escape, lifetime, and permitted or forbidden owners | Resolved introduced violations may gate; ambiguous or incomplete semantic identity cannot |
| `strictMemorySafety.requiredTargets` | Targets that must have strict memory safety enabled | Requires matching candidate project evidence when relevant target source changes |
| `permittedUnsafeBoundaries` | Scoped, justified, approved unsafe symbols with review dates | Expired exceptions and compiler-observed unsafe sites outside policy are gateable |
| `hotPaths` | Symbol scopes protected by evidence and compiler-site budgets | Requirements activate only when changed source overlaps a declared symbol's source path |
| `lifecycles` | Owner/member kind, cancellation, clearing, consumers, and replacement policy | Exact declared source contract drift is gateable; absent product semantics are not invented |
| `uniqueResources` | Types whose copying and terminal behavior are governed | Declared types must be noncopyable and expose the terminal/fallback contract within covered source |
| `caches` | Count/cost bound, eviction, and memory-pressure behavior | Declared cache drift is gateable; undeclared cache-like source remains advisory |
| `runtimeBudgets` | Scenario/metric samples, statistic, variance, and absolute/relative limits | Missing, insufficient, incomparable, or over-budget evidence fails the explicit policy |

IDs for hot paths, lifecycles, and unsafe exceptions are lowercase identifiers
using letters, digits, and hyphens. A lifecycle ID may be omitted; SwiftAssist
derives one from its owner and member. IDs remain review and report identities,
not source symbols.

Schema 1 remains readable with unchanged behavior and rejects schema-2-only
keys. Schema 2 normalizes general and specialized declarations into one
canonical contract registry. Compatible declarations merge; contradictory
ones fail loading rather than producing duplicate findings.

Zone modes are `arc-normal`, `ownership-aware`, `resource-strict`,
`lifetime-strict`, and `unsafe-isolated`. They expand to concrete requirements
during loading; they are not vague severity presets. `unspecified` contracts
and an `arc-normal` zone assert no failure condition.

Compiler-site deltas are non-negative maximums. A value of `0` means the
candidate may introduce no additional normalized sites of that kind. It does
not require that the absolute site count be zero.

Runtime relative regression is a fraction: `0.05` permits at most a five
percent increase. Variance is computed over the candidate's raw samples using
the population formula. At least one absolute or regression limit is required
for every runtime budget; SwiftAssist supplies no implicit threshold.

## Validation and strict decoding

The loader rejects:

- unsupported schema or format values;
- unknown YAML keys;
- duplicate IDs, lifecycle owner/member scopes, resource types, cache symbols,
  or runtime scenario/metric scopes;
- empty symbols, operations, policies, or target names;
- negative compiler or runtime budgets;
- non-positive sample, count, or cost bounds;
- cache declarations without a count or cost bound;
- resource declarations without terminal operations;
- malformed or impossible `YYYY-MM-DD` review dates;
- runtime budgets without an explicit absolute or regression limit;
- duplicate contract or zone IDs, conflicting normalized declarations, unsafe
  path globs, and ambiguous parameter subjects;
- target or operation transfer modes without their required finite allowlist;
- contradictory external, borrowed-view, repository-root, or terminal lifetime
  combinations.

The exact loaded bytes and a canonical normalized representation have separate
SHA-256 identities in inspection and review output. Equivalent schema-2 YAML
ordering has the same normalized identity while retaining its distinct exact
byte identity.

## Review behavior

```bash
swiftassist review memory \
  --base main \
  --policy .swiftassist/memory.yml \
  --baseline-compiler-ownership-evidence baseline-ownership.json \
  --compiler-ownership-evidence candidate-ownership.json \
  --baseline-runtime-memory-evidence baseline-runtime.json \
  --runtime-memory-evidence candidate-runtime.json \
  --baseline-workspace-evidence baseline-semantic.json \
  --workspace-evidence candidate-semantic.json \
  --project-evidence .swiftassist/project-evidence.json \
  --evaluation-date 2026-08-04 \
  --output .swiftassist/reviews/memory \
  --format agent
```

`--evaluation-date` makes expiry checks reproducible. Baseline and candidate
compiler evidence are a pair, as are baseline and candidate runtime evidence.
Shared workspace semantic overlays are also paired and snapshot-bound when
supplied. They are required for resolved owner, alias, actor-transfer, and call
impact claims; without them those dimensions are explicitly unassessable.
The project-evidence manifest describes the candidate's effective target
settings and is needed for strict-memory-safety target enforcement.

Memory review exits unsuccessfully only for a `failed`, gateable finding.
Advisory observations remain visible without changing the result. Comparability
is checked before a budget is evaluated. Different toolchains, target modes,
producer contracts, fixtures, or environments are never silently compared.

Typical gateable policy findings include:

- missing or incomplete evidence for a changed protected hot path;
- incomparable compiler or runtime evidence where a declared budget applies;
- compiler ownership or runtime budget regression;
- insufficient runtime samples or excessive declared variance;
- strict memory safety disabled for a required changed target;
- expired or undocumented unsafe boundaries;
- lifecycle, unique-resource, terminal-path, or declared cache drift.

Typical advisory findings include static cycle-candidate growth, observed
runtime process termination outside a declared budget, unsafe API surface
inventory without a matching gate, and cache-like source for which no policy
was declared.

## Exceptions and authority

Unsafe exceptions are scoped, justified, approved, dated, and separately
visible. They suppress no unrelated rule and grant no transformation authority.
An expired exception is gateable. Compiler-observed unsafe sites outside every
accepted boundary are gateable only because the exact repository policy
requires that coverage.

Hot-path evidence is required only when changed source overlaps the declared
symbol scope. Missing, stale, partial, or incomparable evidence fails an
explicit evidence requirement; it never becomes a guessed performance finding.
