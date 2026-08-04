# Change quality governance

SwiftAssist implements the change-governance design in
[`swiftassist-change-quality-governance-proposal-v0.1.md`](../swiftassist-change-quality-governance-proposal-v0.1.md).
The proposal is the normative rationale; this document is the operational contract.
The requirement-to-code proof map is in
[`QualityGovernanceAcceptance.md`](QualityGovernanceAcceptance.md).

## Command family

```bash
swiftassist inspect context TaskAvailabilityEvaluator --specification feature.yml
swiftassist review change --base main --specification feature.yml \
  --output .swiftassist/reviews/environmental-context
swiftassist review challenge \
  --review .swiftassist/reviews/environmental-context/review.json \
  --specification feature.yml --maximum-mutations 8 \
  --output .swiftassist/reviews/environmental-context/challenge
swiftassist review compare baseline-health.json candidate-health.json
swiftassist inspect provenance TaskAvailabilityEvaluator
```

`review change` is read-only. It resolves a locally available Git revision to an
exact commit without fetching, or accepts an explicit `--before` directory. It
independently snapshots that baseline and the exact dirty/untracked candidate,
records canonical content/source/topology identities, and leaves the active checkout
unchanged. Operational artifacts, VCS data, builds, dependencies, and scratch roots
are excluded by a recorded canonical exclusion contract. Symlinks and escaping paths
are rejected.
In-scope Git submodules are rejected rather than silently producing an incomplete
baseline. Git LFS smudging is disabled; review binds whichever pointer or materialized
bytes already exist locally and records that limitation without fetching.

The report includes exact file and byte-identical move inventory, analyzed versus
not-analyzed selection, source role and target, source-accurate declaration headers,
syntax-public surface, import and conservative conformance deltas, configured findings,
typed pattern comparisons, conceptual-overlap packets, requirement outcomes, validated
transformation lineage, health dimensions, capability abstentions, and limitations.
It never infers authorship or product intent.

With `--output DIRECTORY`, change review writes `request.json`, `review.json`, and
`health.json`. Agent output is byte-bounded; overflow is retained as a complete
SHA-256-addressed artifact under `.swiftassist/artifacts/reports`.
Agent mode always emits a compact index and an artifact reference; it never substitutes
the full persisted report merely because that report happens to fit the byte budget.

## Review policy

Discovery prefers `.swiftassist/review.yml` and accepts `.strictswift/review.yml`
during compatibility. No undeclared budget or architecture is inferred.

```yaml
schema: 1
format: swiftassist-review-policy
budgets:
  maximumAddedSwiftFiles: 8
  maximumAddedDeclarations: 20
  maximumAddedProtocols: 1
  maximumSyntaxPublicAPIGrowth: 2
  maximumAddedImports: 4
patterns:
  - id: repository
    subjects: [{ module: Domain, nameSuffix: Repository }]
    exemplars: [{ module: Domain, symbol: TaskRepository }]
    compare:
      - declaration-kind
      - isolation
      - method-effects
      - observation-return-shape
      - syntax-public-surface
exceptions:
  - id: legacy-callback-observation
    check: pattern-divergence
    symbols: [LegacyCloudKitAdapter]
    rationale: Required by the pre-concurrency compatibility layer.
    approvedBy: architecture-review-184
    reviewAfter: 2027-01-01
testRunners:
  - id: package-tests
    kind: swiftpm
    timeoutSeconds: 600
allowNetworkPackageResolution: false
```

Review policy owns only change budgets, declared exemplar comparisons, scoped
exceptions, and typed test runners. Dependency and source policy remain in the normal
analysis configuration; transformation policy remains separate. Exceptions apply only
to their named review check, expire deterministically, suppress no ordinary rule, and
grant no transformation authority.

## Feature specification and governed context

```yaml
schema: 1
format: swiftassist-feature-specification
id: environmental-task-filtering
scope:
  allowedPaths: [Sources/Context/**, Tests/ContextTests/**]
requirements:
  - id: unconstrained-visible
    statement: Tasks without an environmental constraint remain visible.
constraints:
  - id: domain-weatherkit-boundary
    kind: forbidden-import
    paths: [Sources/Domain/**]
    value: WeatherKit
requiredEvidence:
  - id: unconstrained-task-test
    requirement: unconstrained-visible
    kind: test-runner
    runner: package-tests
    selector: TaskAvailabilityEvaluatorTests/unconstrainedTaskRemainsVisible
```

`inspect context` always returns a governed packet containing applicable review policy,
declared exemplars and exceptions, proposal references, and relevant accepted saved
reviews. An explicit specification adds scope and requirement text before work begins.

Review evaluates typed structural constraints. Natural-language requirements remain
`unproven` until their declared runner executes against the exact candidate. Challenge
records `satisfied`, `violated`, `review`, `unproven`, or `unassessable`, retaining the
selector, argv, result, duration, and output identity for accepted evidence. A passing
command proves only its declared observation, not the natural-language product claim.

## Bounded test challenge

```bash
swiftassist review operators --format markdown
swiftassist review challenge --review review.json --tests full \
  --maximum-mutations 8 --output challenge-artifacts
swiftassist review challenge --review review.json --tests selected \
  --specification feature.yml --policy .swiftassist/review.yml
```

The versioned registry has six SwiftSyntax-only operators: Boolean literal inversion,
comparison-boundary change, emitted-event removal, empty collection return, optional
`nil` return, and state-transition removal. The generated registry is
[`MutationOperatorReference.generated.md`](MutationOperatorReference.generated.md).
There is no text fallback.

Challenge rejects stale review, policy, specification, and changed-file identities. It
runs only when the policy and specification supplied to challenge match the identities
bound by the review; re-supply those files when the review used them. It
runs a green unmutated control in a disposable workspace, then uses a fresh workspace
for every mutation. Parse, build, and test are distinct phases; results are `invalid`,
`killed`, `survived`, `timed-out`, or `unassessable`. Commands, argv, and complete logs
are content-bound. `--output DIRECTORY` writes `challenge.json` and `logs/HASH.log`.
The agent envelope contains outcome and command identities but omits mutation snippets
and complete output; those remain in its referenced artifact.
The active candidate is checked before and after and is never published.
Every challenge command is additionally denied filesystem writes beneath the active
candidate root. Relative repository-authored executables are confined to the disposable
workspace; an explicitly configured absolute executable still cannot edit candidate
source through the challenge process.

Network access is denied by default. The CLI flag
`--allow-network-package-resolution` is accepted only when the bound repository policy
also sets `allowNetworkPackageResolution: true`. Selected mode uses only explicit typed
selectors; it never promotes name-based relevance guesses to completeness. Shared
generated implementation/test lineage is recorded as a limitation.

Survivors are reported without a failing process status by default. Use
`--fail-on-survivor` only as an explicit caller policy. No operator is promoted as a CI
gate by this implementation; representative survivors require manual adjudication
before such guidance is adopted.

## Health, overlap, and provenance

`health.json` is portable and contains independent metrics with unit, scope, evidence,
completeness, configuration, registry, and snapshot identities. It covers source roles
and targets, declaration kinds, syntax-public surface, protocols and conservative
single-conformer candidates, imports and cycle candidates, configured findings,
suppressions, baselines, exceptions, fragmentation, duplication, conceptual overlap,
validated managed bytes, proof command durations, declared feature footprint, and
explicit matched benchmark context bytes where evidence exists.

`review compare` accepts only compatible schema, scope, policy, configuration, and
registry identities. Mutation comparisons additionally require the same normalized
runner, selector, timeout, and network-policy identity. It compares dimensions
independently, optionally including two compatible challenge artifacts for mutation
trends. It emits no aggregate entropy or
quality score and stores no implicit history.

Conceptual-overlap candidates are bucketed by module and nominal kind and retain
independent shared members, referenced concepts, consumers, tests, differences,
completeness, and advisory status. `inspect provenance` links only validated local
plans, matching proofs, and strict accepted review artifacts. Generated-looking names
or headers without validated lineage remain candidates, never proven authorship.

## Evidence and authority

- Exact bytes, syntax facts, explicit policy checks, and exact command observations are
  deterministic within their recorded boundary.
- Exemplar divergence, conceptual overlap, fragmentation, test-quality interpretation,
  and health trends are advisory and never change review exit status.
- Missing semantic, index, compiler, test, topology, or product evidence produces an
  abstention, limitation, `unproven`, or `unassessable` result.
- `review change` fails only for invalid/stale inputs, configured gateable analysis, or
  violated deterministic policy/specification constraints.
- Analysis and review remain read-only. `transform apply` is still the sole generic
  source-write boundary; challenge mutations exist only in disposable workspaces.

Real-product acceptance must use a pinned commit in a disposable export/worktree with
recorded hashes, workload limits, and retained adjudication. Read-only review comes
first. A real-product mutation campaign requires separate user authorization and must
never target the active product checkout.

## Ownership and memory review

`swiftassist review memory` is a first-class sibling of change review. It uses
the same immutable-baseline and active-workspace protections but evaluates the
separate `.swiftassist/memory.yml` contract, source ownership-edge deltas,
compiler-ownership evidence, runtime-memory scenarios, unsafe boundaries, and
strict-memory-safety project evidence.

```bash
swiftassist review memory \
  --base main \
  --policy .swiftassist/memory.yml \
  --baseline-compiler-ownership-evidence baseline-ownership.json \
  --compiler-ownership-evidence candidate-ownership.json \
  --baseline-runtime-memory-evidence baseline-runtime.json \
  --runtime-memory-evidence candidate-runtime.json \
  --output .swiftassist/reviews/memory \
  --format agent
```

Memory review is not folded into `health.json` and produces no aggregate score.
Its missing or incomparable evidence becomes a gate only when the memory policy
requires that evidence for a changed protected scope. See
[OwnershipMemory.md](OwnershipMemory.md) and [MemoryPolicy.md](MemoryPolicy.md).
