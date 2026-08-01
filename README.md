# SwiftAssist 3

SwiftAssist is a local-first deterministic engineering engine for Swift 6+.
It helps humans and coding agents understand a repository with bounded context,
prove what the available evidence supports, and carry out explicitly authorised
mechanical changes without handing source mutation to a language model.

StrictSwift v2 has become SwiftAssist v3. The existing analyser, evidence
formats, `recompose` workflow, core module import, configuration locations, and
legacy executable remain compatible during the migration window.

## Product model

SwiftAssist has four deliberately separated planes:

| Plane | Responsibility | Authority |
| --- | --- | --- |
| Analysis | Rules, findings, baselines, CI, SARIF, Xcode and agent reports | Read-only |
| Intelligence | Symbols, references, construction sites, conformers, switches, tests, impact and context | Read-only; completeness is evidence-labelled |
| Execution | Typed intent, recipes, plans, verification, atomic publication and recovery | Explicit `transform apply` only |
| Evidence | Syntax, project graph, SourceKit, index, compiler and Apple project facts | Capability-specific; missing evidence causes abstention |

The central contract is:

> The agent decides. SwiftAssist plans and proves. The agent approves. SwiftAssist
> applies. The agent writes only the bespoke behaviour that cannot be derived.

## Install

SwiftAssist requires Swift 6.0 or newer.

```bash
git clone https://github.com/thomasaiwilcox/SwiftAssist.git
cd SwiftAssist
swift build -c release
.build/release/swiftassist --version
```

Public package products are:

- `swiftassist` and compatibility alias `strictswift`;
- `swiftassist-lsp` and compatibility alias `strictswift-lsp`;
- `SwiftAssistCore` (`import SwiftAssistCore`) and compatibility product/module
  `StrictSwiftCore` for existing clients;
- `SwiftAssistPlugin` and compatibility alias `StrictSwiftPlugin`.

## Analyse

Create `.swiftassist.yml` (legacy `.strictswift.yml` is also discovered):

```yaml
schema: 2
profile: standard

include: [Sources/, Tests/]
exclude: ["**/*.generated.swift"]

semanticMode: auto
requiredCapabilities: [syntax, project-graph]
```

Then run:

```bash
swiftassist check Sources Tests --scope all
swiftassist ci Sources --format sarif
swiftassist rules --format markdown
swiftassist evidence validate .swiftassist/compiler-evidence.json --project-root .
```

Every rule declares evidence tier, provenance, required capabilities, source
roles and fix policy in the immutable registry. Deterministic findings may gate
CI when their evidence exists. Advisory findings never gate. Missing evidence
produces an explicit skipped-rule record rather than a lexical guess.

The complete analyser contract is documented in
[RuleReference.generated.md](Documentation/RuleReference.generated.md),
[Configuration.md](Documentation/Configuration.md), and
[CompilerEvidence.md](Documentation/CompilerEvidence.md).

## Inspect a repository with bounded context

`inspect` builds one immutable source snapshot and returns compact,
deterministically ordered packets:

```bash
swiftassist inspect symbol Task --format agent
swiftassist inspect references Task.environmentConstraint --format agent
swiftassist inspect construction-sites Task --format agent
swiftassist inspect conformers TaskRepository --format agent
swiftassist inspect representations Task --format agent
swiftassist inspect tests-for TaskRepository --format agent
swiftassist inspect impact Task --budget-bytes 12000 --max-items 20 --format agent
swiftassist inspect context TaskAvailabilityEvaluator --budget-bytes 12000 --format agent
```

Syntax-only references, representations, construction sites, tests, and switch
associations are marked conservative or not-proven-complete. SwiftAssist never
promotes name similarity into semantic identity.

`inspect context` includes applicable review policy and relevant accepted review
artifacts. Feature intent can be attached with `--specification feature.yml`; symbol
lineage is available through `inspect provenance`.

Declare authoritative representation families in
`.swiftassist/representations.yml` when propagation must cross names that do not
encode a relationship:

```yaml
schema: 1
format: swiftassist-representation-registry
families:
  - id: task
    canonical: { module: Domain, symbol: Task }
    projections:
      - { module: Persistence, symbol: DatabaseRow, policy: lossless }
      - { module: Export, symbol: TaskExport, policy: versioned-export }
```

## Review change quality

`review` compares an immutable baseline with the working tree without acquiring
source-mutation authority:

```bash
swiftassist review change --base main --specification feature.yml --output .swiftassist/reviews/current
swiftassist review challenge --review .swiftassist/reviews/current/review.json --specification feature.yml --maximum-mutations 8 --output .swiftassist/reviews/current/challenge
swiftassist review compare baseline-review.json candidate-review.json
```

Review artifacts separate deterministic inventory, explicit policy checks, advisory
architecture leads, and unproven product claims. Optional policy lives in
`.swiftassist/review.yml`; no budget is inferred when one is not declared.
Bounded mutations run only in disposable shadow workspaces and are network-isolated
by default. Survivors become a process failure only with the explicit
`--fail-on-survivor` flag. See [QualityGovernance.md](Documentation/QualityGovernance.md),
the [acceptance map](Documentation/QualityGovernanceAcceptance.md), and the
[versioned proposal](swiftassist-change-quality-governance-proposal-v0.1.md).

`inspect representations` reports declared families as authoritative and keeps
syntax-name candidates in a separate conservative group. `add-stored-property`
uses the registry when its intent does not provide an explicit representation
list. Lossy projections require a written `lossPolicy`.

## Transform with typed intent

List the executable recipe registry:

```bash
swiftassist transform recipes --format markdown
swiftassist transform explain-recipe add-stored-property@1
```

Create a non-Turing-complete YAML or JSON intent:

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

Plan, inspect the bounded result, approve the semantic contract, and apply:

```bash
swiftassist transform plan .swiftassist/intents/task-environment.yml
swiftassist transform explain stored-property-policy \
  --plan .swiftassist/runs/task-environment-constraint/plan.json
swiftassist transform apply \
  .swiftassist/runs/task-environment-constraint/plan.json \
  --approve stored-property-policy
```

Planning writes this bundle and never changes source:

```text
.swiftassist/runs/INTENT_ID/
  intent.json
  plan.json
  blobs/SHA256
  logs/
  proof.json
```

Generated source and full command logs stay in artefacts; agent output contains
only stable IDs, counts, decisions, approvals, affected paths/symbols, hashes,
manual extension points and mechanical-expansion metrics.

Before publication, `transform apply`:

1. validates schema, registry, intent, project, topology, source and blob hashes;
2. recreates the recipe plan and rejects stale or tampered operations;
3. requires every bounded decision and review approval;
4. creates an exact shadow of dirty and untracked working state;
5. establishes a configured green build/test/SwiftAssist baseline;
6. applies only declared operations and parses changed Swift;
7. rejects undeclared workspace changes;
8. replans the transformed shadow to prove idempotence;
9. reruns verification;
10. revalidates the real workspace and publishes under a durable rollback journal.

A failed gate publishes nothing. Recover an interrupted publication with:

```bash
swiftassist transform recover
```

## Built-in recipe portfolio

The canonical, generated details are in
[TransformationReference.generated.md](Documentation/TransformationReference.generated.md).
The v3 registry includes:

- `recompose-source-family@1`: adapter over the proven T0 source-family campaign;
- `derive-test-double@1`: managed actor-isolated doubles for bounded async protocols;
- `add-enum-case@1`: review-only enum propagation with explicit switch uncertainty;
- `add-stored-property@1`: review-only exact nominal/representation propagation;
- `actor-backed-repository@1`: cohesive constrained repository scaffold;
- `state-machine@1`: managed state/event decision tables with reachability and
  deterministic transition validation.

Recipes declare capabilities, ownership, assessment, change contract,
verification requirements and architecture budgets. Unsupported shapes block or
request a typed decision; they are never guessed.

Managed outputs can be checked without mutation:

```bash
swiftassist transform verify --managed
```

## Transformation policy

Optional `.swiftassist/transform.yml` keeps evolving execution policy separate
from stable analysis schema 2:

```yaml
schema: 1
format: swiftassist-transformation-policy

managedRoot: Sources/Generated/SwiftAssist
protectedPaths:
  - Sources/HandTuned/**

budgets:
  maximumFilesCreated: 4
  maximumTypesIntroduced: 4
  maximumProtocolsIntroduced: 1
  maximumGeneratedLines: 1500
  maximumGeneratedBytes: 128000

verification:
  build: true
  test: true
  strictSwiftCheck: true
  commandTimeoutSeconds: 600
```

Repository policy may narrow recipe budgets. It cannot bypass path confinement,
hashes, stale-source checks, approvals, shadow verification, declared diff,
idempotence or atomic recovery.

## Parallel agents and repository suites

Saved plans expose path and symbol overlap before agents edit the same surface:

```bash
swiftassist transform conflicts plan-a.json plan-b.json --format agent
```

Read-only suite planning supports independent repositories:

```yaml
schema: 1
format: swiftassist-transformation-suite
id: shared-domain-migration
repositories:
  - id: core
    path: ../NorthstarCore
    intents: [.swiftassist/intents/domain.yml]
  - id: app
    path: ../NorthstarApp
    intents: [.swiftassist/intents/domain-adapter.yml]
```

```bash
swiftassist transform suite-plan suite.yml --format agent
```

Each repository receives an independent content-addressed plan. Conflict and
blocked-state reporting happens before any repository is applied.

## Measure agent value

Matched benchmark records make context and repair savings reproducible:

```bash
swiftassist benchmark compare baseline.json assisted.json --format agent
```

The comparator rejects unmatched source snapshots, model settings, or methods
and applies explicit byte, token, compile-repair, and defect-regression gates.
See [AgentBenchmarks.md](Documentation/AgentBenchmarks.md) and
[TransformationAcceptance.md](Documentation/TransformationAcceptance.md).

## Recomposition and `fix`

`swiftassist recompose` remains supported with its schema-v1 plan/proof formats.
It is the reference T0 equivalence campaign and now also appears through the
generic recipe registry.

`swiftassist fix` remains intentionally separate. A rule finding, even a
deterministic one, does not prove a particular rewrite is semantically correct.
The single-finding automatic allowlist is not broadened by transformation
recipes.

## Build plugin and LSP

Attach the read-only build plugin:

```swift
.target(
    name: "MyTarget",
    plugins: [.plugin(name: "SwiftAssistPlugin", package: "SwiftAssist")]
)
```

The plugin runs analysis and emits declared report/stamp outputs. It never
invokes `transform apply` or rewrites checked-in source.

`swiftassist-lsp` publishes diagnostics under the SwiftAssist source identifier
and accepts both `swiftassist` and legacy `strictswift` editor settings during
the compatibility window.

## Development

```bash
Scripts/run-tests.sh
swift build -c release --scratch-path /tmp/swiftassist-release
Scripts/run-performance-gates.sh /tmp/swiftassist-release/release/swiftassist
swiftassist rules --format markdown --output Documentation/RuleReference.generated.md
swiftassist transform recipes --format markdown \
  --output Documentation/TransformationReference.generated.md
```

See [TransformationEngine.md](Documentation/TransformationEngine.md),
[Migration-v3.md](Documentation/Migration-v3.md), and [AGENTS.md](AGENTS.md).

SwiftAssist is available under the [MIT License](LICENSE).
