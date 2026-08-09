# Ownership and Memory Engineering

Ownership and Memory Engineering is an implemented SwiftAssist 3 capability.
It joins source ownership relationships, normalized compiler ownership facts,
scenario-bound runtime observations, repository policy, review, and governed
transformations without allowing one evidence layer to impersonate another.

The capability does not replace Swift's ownership checker, prove a runtime leak
from syntax, or claim that Swift has Rust's memory model. It makes ownership and
lifetime decisions inspectable and keeps every generic source change behind
`swiftassist transform apply`.

The normative ownership-contract rationale is
[swiftassist-ownership-contracts-change-review-proposal-v0.1.md](../swiftassist-ownership-contracts-change-review-proposal-v0.1.md),
building on
[swiftassist-ownership-memory-engineering-proposal-v0.1.md](../swiftassist-ownership-memory-engineering-proposal-v0.1.md).
This document describes the executable contract in the current repository.

## Authority model

| Operation | May write source? | Authority |
| --- | --- | --- |
| `inspect ownership`, `retention`, or `memory` | No | Evidence-labelled repository intelligence |
| `inspect copies`, `allocation`, or `unsafe-boundaries` | No | Exact normalized facts for the supplied compiler build |
| `evidence generate-*`, `validate`, or `merge` | No | Evidence manifests only |
| `review memory` | No | Policy evaluation against an immutable baseline and current candidate |
| `rules --domain ownership-memory` | No | Registry discovery |
| `transform plan` | No | Content-addressed plan artifacts |
| `transform apply` | Yes | The sole generic source-write boundary after decisions and approvals |

A rule finding never authorizes a recipe. A policy declaration never authorizes
source mutation. A lower compiler site count or runtime sample never authorizes
publication by itself.

## Evidence ladder

| Layer | Establishes | Does not establish |
| --- | --- | --- |
| Syntax | Exact constructs, capture lists, stored handles, and explicit ownership modifiers | Semantic declaration identity, runtime roots, or optimizer results |
| Semantic/index | Declaration identity and resolved repository relationships within recorded coverage | Compiled operations or runtime footprint |
| Compiler ownership | Normalized ownership and allocation sites for one exact build | Execution frequency, peak footprint, or universal performance |
| Runtime memory | Samples and retained-root observations for one exact scenario | Behavior outside that build, fixture, and environment |
| Governed proof | That one authorized plan passed its declared checks | Correctness or performance beyond those checks |

Completeness is reported independently for identity, reference coverage,
lifecycle roots, compiler functions, source freshness, and runtime scenario
matching. SwiftAssist does not collapse those dimensions into a confidence or
memory-quality score.

Every source-only retaining path remains advisory. A closed path is a possible
static cycle, not a measured leak. Runtime retained-root observations are
appended as separate scenario evidence and never rewritten into universal
source facts.

## Source-only inspection

Start with the inexpensive source snapshot:

```bash
swiftassist inspect ownership TaskImportViewModel \
  --policy .swiftassist/memory.yml \
  --signature \
  --impact \
  --format agent

swiftassist inspect retention TaskImportViewModel \
  --policy .swiftassist/memory.yml \
  --max-depth 12 \
  --max-items 20 \
  --format agent
```

Both commands accept optional source paths after the subject. Omitting paths
uses normal repository discovery and configuration. The policy is discovered
automatically when `--policy` is omitted.

The immutable snapshot uses SHA-256-bound structural identities unless an
evidence overlay supplies a declaration USR. Edges are indexed by source,
destination, and kind; bounded retention traversal is deterministic. Ambiguous
declaration identity is reported rather than resolved by name proximity.

The snapshot represents:

- strong, weak, unowned, and unowned-unsafe references;
- stored closures, tasks, Combine cancellables, observers, caches, and unsafe
  storage boundaries;
- capture strength and source-visible cancellation or clearing sites;
- explicit `borrowing`, `consuming`, and `inout` parameter contracts;
- `~Copyable` declarations and declared unique-resource lifecycles;
- `~Escapable` and `Span` lifetime-view relationships;
- lifecycle roots supplied by repository memory policy.
- normalized ownership contracts, ownership zones, derived API ownership
  signatures, and contract evaluations.

`--signature` adds an evidence-labelled callable signature. `--impact` keeps
resolved typed semantic calls, requirements, and conformances separate from
conservative source-index name matches. Without a versioned workspace evidence
overlay, resolved impact is empty with an explicit limitation.

`inspect context` discovers the memory policy and emits a bounded ownership
section whenever the subject intersects a contract or zone:

```bash
swiftassist inspect context TaskImportPipeline \
  --memory-policy .swiftassist/memory.yml \
  --workspace-evidence .swiftassist/workspace-evidence.json \
  --format agent
```

Compiler functions, compiler sites, runtime objects, and source declarations
remain distinct identities even when evidence links them.

## Joined inspection

Supply validated evidence when the question depends on compilation or measured
execution:

```bash
swiftassist inspect memory TaskImportPipeline \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --runtime-memory-evidence .swiftassist/runtime-memory.json \
  --policy .swiftassist/memory.yml \
  --workspace-evidence .swiftassist/workspace-evidence.json \
  --budget-bytes 12000 \
  --format agent

swiftassist inspect copies TaskGraph \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --format agent

swiftassist inspect allocation TaskAvailabilityEvaluator \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --format agent

swiftassist inspect unsafe-boundaries \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --policy .swiftassist/memory.yml \
  --format agent
```

`inspect memory` works without either evidence file and discloses the missing
capabilities. `copies`, `allocation`, and `unsafe-boundaries` deliberately
require compiler-ownership evidence because their public result is a compiled
fact query, not a source heuristic.

The shared `swiftassist-workspace-evidence-overlay` schema is strict,
source-snapshot-bound, and carries typed semantic relations. It is not an
ownership-only manifest, and the rule-specific resolved-call export is never
reinterpreted as a general call graph. Compiler facts join a signature only by
covered function identity. Runtime retained roots join a subject only through
an explicit matching `allocationSiteIdentity`.

Agent and JSON output is byte-bounded. Overflow is persisted as a complete
SHA-256-addressed report artifact instead of being silently truncated.

## Evidence production

Compiler ownership evidence is produced from an explicit generation spec and a
compiler-family adapter's normalized artifact. Runtime memory evidence comes
from an external benchmark, profiler, or application scenario producer.
Ordinary analysis and the build plugin do not silently run either producer.

```bash
swiftassist evidence generate-compiler-ownership \
  .swiftassist/compiler-ownership-spec.json \
  --project-root . \
  --output .swiftassist/compiler-ownership.json

swiftassist evidence validate .swiftassist/compiler-ownership.json \
  --kind compiler-ownership \
  --project-root .

swiftassist evidence validate .swiftassist/runtime-memory.json \
  --kind runtime-memory \
  --project-root .
```

See [CompilerOwnershipEvidence.md](CompilerOwnershipEvidence.md) and
[RuntimeMemoryEvidence.md](RuntimeMemoryEvidence.md) for the strict schemas,
producer boundary, matching rules, and privacy contract.

## Memory review

Memory review compares the exact current repository with either a local Git
revision or an explicit before-directory. It requires a memory policy and never
fetches a baseline.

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
  --output .swiftassist/reviews/memory \
  --format agent
```

Use `--before DIRECTORY` instead of `--base` when the baseline is already a
disposable export. Baseline and candidate compiler evidence must be supplied as
a pair; runtime evidence has the same pairing rule. Project evidence describes
the candidate's effective strict-memory-safety target settings.

The report keeps these dimensions independent:

- ownership edges added and removed;
- static cycle-candidate delta;
- compiler copy, destroy, ARC, allocation, box, and context-site deltas;
- runtime metric deltas;
- compiler-observed unsafe-site delta;
- lifecycle, unique-resource, cache, hot-path, and unsafe-exception policy
  outcomes;
- normalized contract and zone changes, contract-evaluation changes, derived
  signature changes, and alias or escape deltas;
- evidence freshness, scope, and comparability.

Missing or incomparable evidence fails only when an explicit policy requires
that evidence for the changed scope. An advisory cycle, cache lead, process
termination observation, or unsafe-surface inventory does not become a gate by
being severe or surprising.

The complete report is written as `memory-review.json`. Agent output includes a
bounded index and an artifact reference. See [MemoryPolicy.md](MemoryPolicy.md)
for policy field and gating semantics.

Located findings can also be rendered as `--format sarif` or `--format xcode`.
Repository-level limitations without an exact location are deliberately not
fabricated as source diagnostics; SARIF records their omission as invocation
warnings.

When a passing review needs a durable audit envelope, request a proof beneath
the existing output directory:

```bash
swiftassist review memory \
  --base main \
  --policy .swiftassist/memory.yml \
  --output .swiftassist/reviews/ownership-change \
  --ownership-proof-intent import-pipeline-v2 \
  --proof-contract write-transaction task-import \
  --decision-reference architecture-review-221 \
  --format agent
```

Add `--transformation-proof PATH` only after an authorised apply. The emitted
`ownership-change-proof.json` validates and references the existing passing
`TransformationProofBundle`; it does not duplicate publication proof or grant
new mutation authority.

## Rules, recipes, and scenarios

Discover the executable state instead of maintaining a second catalog:

```bash
swiftassist rules --domain ownership-memory --format markdown
swiftassist transform recipes --domain ownership-memory --format markdown
swiftassist scenarios list --domain ownership-memory --format markdown
```

The applying recipes are narrow, review or decisions-required operations:

- `enable-strict-memory-safety@1`;
- `reserve-collection-capacity@1`;
- `clear-transient-storage-at-lifecycle@1`;
- `bound-cache-storage@1`;
- `establish-task-ownership@2`.

None is automatic by default. Modern ownership modifiers, noncopyable
resources, `Span`, `InlineArray`, custom COW, working-buffer reuse,
collection-pipeline rewriting, autorelease boundaries, and unsafe-boundary
isolation remain typed read-only admission milestones. Their plans explain
missing decisions and evidence but contain no source operations.

`establish-task-ownership@2` verifies the supplied owner, cancellation,
clearing, replacement, result/error, actor inheritance, detached intent,
capture choice, and test decisions. It may add only missing declared
cancellation and clearing statements. It never chooses or rewrites capture
strength.

`SA-MEM-01` through `SA-MEM-20` define positive, negative, and safe-refusal
platform contracts. `SA-SCENARIO-10` is the executable plan/apply task-ownership
scenario. Generated details live in
[ScenarioReference.generated.md](ScenarioReference.generated.md).

## Safe interpretation

- Use `weak` and `unowned` for lifecycle semantics, never as generic speed
  fixes.
- Do not recommend class-to-struct, custom COW, `Span`, `InlineArray`, raw
  memory, or ownership modifiers from source shape alone.
- A compiler site is present for one normalized build; it is not an execution
  count.
- A runtime sample is an observation under one producer, fixture, build, and
  environment; it is not a universal application property.
- A performance claim requires matched evidence for the claimed dimension.
  Compilation proves neither lower memory use nor improved user experience.
- Safe Swift remains the default. Unsafe scope may expand only through an
  explicit reviewed design and never as a speculative optimization.

SwiftAssist's legacy lexical `OwnershipGraph` remains an advisory compatibility
provider. The indexed immutable ownership-memory snapshot is the source model
for this capability.
