# SwiftAssist 3

SwiftAssist is a local-first deterministic engineering engine for Swift 6+.
It combines evidence-tiered static analysis, bounded repository intelligence,
change-quality review, executable engineering scenarios, and explicitly
authorised multi-file transformations.

SwiftAssist is designed for both humans and coding agents. It reduces the
amount of repository context an agent needs, makes uncertainty visible, and
keeps source mutation behind a typed, reproducible, verified apply boundary.

> The agent makes the semantic decisions. SwiftAssist performs only the
> bounded mechanical work supported by the declared intent and available
> evidence.

## What SwiftAssist does

| Capability | Command | Source authority |
| --- | --- | --- |
| Interactive analysis | `swiftassist check` | Read-only |
| Deterministic CI analysis | `swiftassist ci` | Read-only |
| Baselines, rule discovery, explanations, and feedback | `baseline`, `rules`, `explain`, `feedback` | Metadata only |
| Compiler and Apple project evidence | `swiftassist evidence` | Reads exported evidence; writes manifests only |
| Ownership and memory engineering | `inspect memory`, `review memory` | Read-only evidence and policy; changes require transformation apply |
| Repository intelligence | `swiftassist inspect` | Read-only |
| Change-quality and mutation review | `swiftassist review` | Read-only; mutations use disposable workspaces |
| Recipe opportunity evidence | `swiftassist opportunities` | Governance artifacts only; scaffold is read-only |
| Trusted custom-recipe governance | `swiftassist recipes` | Signed governance artifacts only; no product source |
| Engineering scenario catalog | `swiftassist scenarios` | Read-only |
| Typed transformation planning | `swiftassist transform plan` | Writes plan artefacts, never source |
| Verified transformation publication | `swiftassist transform apply` | The generic source-write boundary |
| Managed-source drift verification | `swiftassist transform verify --managed` | Read-only |
| Multi-plan and multi-repository coordination | `transform conflicts`, `transform suite-plan` | Read-only planning |
| Matched agent-value benchmarks | `swiftassist benchmark compare` | Read-only |
| Legacy deterministic recomposition | `swiftassist recompose` | Source changes only through `recompose apply` |
| Build plugin and LSP diagnostics | `SwiftAssistPlugin`, `swiftassist-lsp` | Analysis only |

SwiftAssist does not infer permission to change source from a finding. The
`fix` command has an intentionally empty automatic allowlist, and neither the
build plugin nor the LSP can invoke a transformation.

## Authority and evidence model

SwiftAssist separates four planes:

| Plane | Responsibility | Contract |
| --- | --- | --- |
| Analysis | Rules, findings, baselines, CI, SARIF, Xcode and agent reports | Read-only |
| Intelligence | Symbols, references, construction sites, conformers, representations, tests, impact and context | Read-only; completeness is evidence-labelled |
| Review | Diff inventory, policy checks, intent evidence, architecture leads, health trends and bounded mutation challenge | Read-only against the active repository |
| Execution | Typed intent, immutable plans, shadow verification, atomic publication and recovery | Explicit apply commands only |

Claims are tied to capabilities and provenance:

- `syntax` provides exact parsed source facts but not semantic identity;
- `project-graph` provides discovered target and dependency structure, with an
  explicit authoritative or degraded status;
- `semantic` uses SourceKit where reliable and degrades explicitly when it is
  unavailable or exceeds its budget;
- `compiler` accepts hash-bound compiler diagnostic evidence;
- `index` can strengthen reference and identity completeness when supplied;
- `project-evidence` carries exported Apple build, target, capability,
  resource, privacy, and persistence facts.
- `compiler-ownership` carries normalized ownership, copy, ARC, allocation,
  lifetime, and unsafe sites for one exact build;
- `runtime-memory` carries scenario-bound samples and retained-root
  observations for one exact build, fixture, and environment.

Deterministic findings may gate only when their required evidence is present.
Advisory findings never gate. An unavailable capability produces an explicit
skipped-rule or limitation record rather than a lexical guess.

## Installation

SwiftAssist requires Swift 6.0 or newer and currently targets macOS 15 or
later.

```bash
git clone https://github.com/thomasaiwilcox/SwiftAssist.git
cd SwiftAssist
swift build -c release --product swiftassist
.build/release/swiftassist --version
```

To install it for the current user:

```bash
mkdir -p ~/.local/bin
install -m 755 .build/release/swiftassist ~/.local/bin/swiftassist
```

The primary package products are:

- executable: `swiftassist`;
- LSP executable: `swiftassist-lsp`;
- module/product: `SwiftAssistCore`;
- build plugin: `SwiftAssistPlugin`.

Compatibility details for existing package clients and configuration are
documented in [Migration-v3.md](Documentation/Migration-v3.md).

## Quick start

Create `.swiftassist.yml`:

```yaml
schema: 2
profile: standard

include:
  - Sources/
  - Tests/
exclude:
  - "**/*.generated.swift"

semanticMode: auto
requiredCapabilities:
  - syntax
  - project-graph
```

Run local analysis, changed-code analysis, and CI output:

```bash
swiftassist check Sources Tests --scope all
swiftassist check Sources Tests --scope all --only-changed --base main
swiftassist ci Sources --format sarif
```

When SwiftPM builds into an isolated scratch directory, pass that directory to
semantic analysis instead of copying build artifacts into the repository:

```bash
swiftassist check Sources --semantic full --semantic-strict \
  --semantic-build-path /tmp/swiftassist-build
```

Inspect the executable registries rather than hard-coding rule or recipe
counts:

```bash
swiftassist rules --format markdown
swiftassist transform recipes --format markdown
swiftassist review operators --format markdown
swiftassist scenarios list --format markdown
swiftassist rules --domain ownership-memory --format markdown
swiftassist transform recipes --domain ownership-memory --format markdown
swiftassist scenarios list --domain ownership-memory --format markdown
```

## Static analysis

The immutable rule registry covers Swift safety, concurrency, memory,
performance, complexity, architecture, dependencies, security, testing, and
Apple project configuration. Each rule declares:

- source roles (`production`, `test`, or both);
- evidence tier and provenance;
- required capabilities;
- default enablement and severity;
- strict option schema;
- fix policy.

Useful workflows include:

```bash
# Interactive analysis with compact agent output
swiftassist check Sources --format agent --context-lines 2

# Analyze tests separately under the relaxed test policy
swiftassist check Tests --scope tests --test-policy relaxed

# Require specific evidence in CI
swiftassist ci Sources \
  --require-capabilities syntax,project-graph,compiler \
  --compiler-evidence .swiftassist/compiler-evidence.json \
  --format sarif

# Capture stable SwiftPM diagnostics from a current build description
# (non-Sendable coverage requires Swift 6 or complete Swift 5 concurrency diagnostics)
swiftassist evidence capture-swiftpm-diagnostics Sources \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --output .swiftassist/compiler-diagnostics.json

# Export and directly consume SourceKit-resolved blocking and critical-section evidence
swiftassist evidence export-resolved-calls Sources \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --output .swiftassist/resolved-calls.json
swiftassist check Sources \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --compiler-evidence .swiftassist/resolved-calls.json

# Compose captured diagnostics and direct SourceKit facts without synthetic invocations
swiftassist evidence merge \
  .swiftassist/compiler-diagnostics.json \
  .swiftassist/resolved-calls.json \
  --kind compiler \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --output .swiftassist/compiler-evidence-bundle.json
swiftassist check Sources \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --compiler-evidence .swiftassist/compiler-evidence-bundle.json

# Establish or update a known-finding baseline
swiftassist baseline Sources Tests --scope all
swiftassist baseline Sources Tests --scope all --update

# Discover or explain registry entries
swiftassist rules --format json
swiftassist explain actor-isolation
```

Analysis caches are incremental by default. `--no-cache` disables the analysis
cache, while `--no-violation-cache` prevents writing the last-run finding
cache. Reports are available as human, JSON, agent, SARIF, and Xcode output;
`ci` additionally provides deterministic CI-oriented JSON.

The full contracts are documented in
[Configuration.md](Documentation/Configuration.md),
[RuleReference.md](Documentation/RuleReference.md), and the generated
[rule registry](Documentation/RuleReference.generated.md).

## Evidence manifests

SwiftAssist does not treat an arbitrary compiler log, project-file text match,
or inferred target layout as authoritative. Ordinary analysis never launches a
compiler or build. The explicit `evidence` command family captures or
normalizes exported facts into versioned manifests bound to source and input
hashes:

```bash
swiftassist evidence generate-compiler compiler-spec.json \
  --project-root . \
  --output .swiftassist/compiler-evidence.json

swiftassist evidence generate-project project-spec.json \
  --project-root . \
  --output .swiftassist/project-evidence.json

swiftassist evidence validate .swiftassist/compiler-evidence.json \
  --kind compiler \
  --project-root .

swiftassist evidence merge \
  .swiftassist/App.json \
  .swiftassist/Widget.json \
  --kind project \
  --project-root . \
  --output .swiftassist/project-evidence.json

swiftassist evidence generate-compiler-ownership ownership-spec.json \
  --project-root . \
  --output .swiftassist/compiler-ownership.json

swiftassist evidence validate .swiftassist/runtime-memory.json \
  --kind runtime-memory \
  --project-root .
```

Compiler manifests record completed invocations, stable diagnostics, per-rule
coverage, and exact source hashes. Apple project manifests can carry exported
target membership, build settings, entitlements, Info.plist, resources,
privacy metadata, persistence configuration, and other project facts. See
[CompilerEvidence.md](Documentation/CompilerEvidence.md) and
[ProjectEvidence.md](Documentation/ProjectEvidence.md).

Ownership and memory contracts are documented in
[OwnershipMemory.md](Documentation/OwnershipMemory.md),
[CompilerOwnershipEvidence.md](Documentation/CompilerOwnershipEvidence.md),
[RuntimeMemoryEvidence.md](Documentation/RuntimeMemoryEvidence.md), and
[MemoryPolicy.md](Documentation/MemoryPolicy.md).

The source-only workflow is inexpensive and advisory; add compiled and runtime
evidence only when the engineering question requires it:

```bash
swiftassist inspect retention TaskImportViewModel --format agent
swiftassist inspect ownership TaskRepository.save \
  --policy .swiftassist/memory.yml --signature --impact --format agent
swiftassist inspect memory TaskAvailabilityEvaluator \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --runtime-memory-evidence .swiftassist/runtime-memory.json \
  --policy .swiftassist/memory.yml \
  --format agent
swiftassist review memory \
  --base main \
  --policy .swiftassist/memory.yml \
  --output .swiftassist/reviews/memory \
  --format agent
```

`review memory` evaluates only declared repository contracts. It does not
invent lifecycle policy, performance budgets, or a memory-quality score.
Schema-2 policies add opt-in ownership zones, stable ownership contracts,
derived signature review, and separated resolved/conservative impact while
preserving schema-1 behavior and the existing transformation boundary.

## Repository intelligence for humans and agents

`inspect` builds an immutable workspace snapshot and emits compact,
deterministically ordered packets:

```bash
swiftassist inspect symbol Task --format agent
swiftassist inspect references Task.environmentConstraint --format agent
swiftassist inspect construction-sites Task --format agent
swiftassist inspect conformers TaskRepository --format agent
swiftassist inspect representations Task --format agent
swiftassist inspect tests-for TaskRepository --format agent
swiftassist inspect impact Task --budget-bytes 12000 --max-items 20 --format agent
swiftassist inspect context TaskAvailabilityEvaluator \
  --specification feature.yml \
  --budget-bytes 12000 \
  --format agent
swiftassist inspect provenance TaskAvailabilityEvaluator --format agent
```

Packets include stable identities, paths, source ranges, hashes, evidence, and
limitations. Syntax-name matches remain conservative. Context reports can
include a feature specification, applicable review policy, accepted review
artefacts, syntax-applicable recipes, and bounded source context. Recipes that
require semantic intent, runtime measurements, configured representation
families, or other external evidence remain available through the registry but
are not presented as declaration-context candidates.

Authoritative representation families can be declared in
`.swiftassist/representations.yml`:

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

Declared relationships are authoritative within the bound registry. Inferred
representation candidates remain separate, and every lossy projection requires
an explicit written loss policy.

## Change-quality governance

`review` compares an immutable baseline with the current working tree. It
combines exact diff inventory with explicit policy checks, requirement evidence,
advisory architecture leads, conceptual overlap, fragmentation, repository
health, and provenance:

```bash
swiftassist review change \
  --base main \
  --specification feature.yml \
  --output .swiftassist/reviews/current \
  --format agent

swiftassist review compare \
  baseline-review.json \
  candidate-review.json \
  --format agent
```

Optional policy lives in `.swiftassist/review.yml`. No architecture budget or
exception is inferred when the repository has not declared one. Findings keep
deterministic, policy-deterministic, advisory, and unproven conclusions
separate.

### Bounded mutation challenge

Changed production code can be challenged in disposable workspaces:

```bash
swiftassist review operators --format markdown

swiftassist review challenge \
  --review .swiftassist/reviews/current/review.json \
  --maximum-mutations 8 \
  --tests full \
  --output .swiftassist/reviews/current/challenge \
  --format agent
```

The current bounded operators invert Boolean literals, swap strict/inclusive
comparison boundaries, remove standalone emitted events, replace non-empty
array returns with empty arrays, replace explicit optional values with `nil`,
and remove standalone state assignments. Candidates are hash-bound to the
review and selected policy, applied outside the active workspace, and run
without network package resolution unless explicitly authorised.

A surviving mutation is evidence that the selected tests did not distinguish
that mutation. It is not automatically a product defect. Survivors fail the
command only when `--fail-on-survivor` is supplied. See
[QualityGovernance.md](Documentation/QualityGovernance.md), the
[acceptance map](Documentation/QualityGovernanceAcceptance.md), and the
[generated mutation reference](Documentation/MutationOperatorReference.generated.md).

## Recipe opportunity evidence

After authorised bespoke work, SwiftAssist can bind a recipe gap to an exact
change review and optional transformation plan/proof:

```bash
swiftassist opportunities record observation.yml --format agent
swiftassist opportunities report --topic command-propagation --format markdown
swiftassist opportunities assess assessment.yml --format agent
swiftassist opportunities scaffold ASSESSMENT-ID --format markdown
swiftassist opportunities approve ASSESSMENT-ID --signer reviewer=/path/to/key
swiftassist opportunities cluster
swiftassist opportunities compare --repository /authorised/other/repository
swiftassist opportunities gaps
swiftassist opportunities value
swiftassist opportunities unresolved
```

Observations and assessments are immutable, content-identified governance
artifacts. Assessment requires an explicit disposition for every valid
observation in the topic, preserves negative and contradictory evidence, and
may recommend a recipe, skill, component, rule, policy, declaration,
documentation, or continued bespoke work. Signed append-only events govern
merge, split, classification, exemplar, rejection, lifecycle, and supersession
decisions; deterministic intelligence reports never mutate those decisions.
`opportunities scaffold` renders only
a bound authoring checklist; it cannot create source or install a recipe.
Schema-3 transformation plans attach typed gap packets to exact engine
refusals and manual extension points without turning them into authority.

See [RecipeOpportunities.md](Documentation/RecipeOpportunities.md) for schemas,
integrity rules, and storage. Repository-owned declarative recipe approval,
acceptance, admission, signed publication, deprecation, and revocation are in
[TrustedRecipeRegistry.md](Documentation/TrustedRecipeRegistry.md). The complete
proposal acceptance inventory is
[RecipeOpportunityImplementation.md](Documentation/RecipeOpportunityImplementation.md).

## Deterministic transformations

Transformation intent is typed, versioned YAML or JSON. It is deliberately
non-Turing-complete: a recipe accepts a narrow schema, validates every field,
and blocks unsupported or ambiguous shapes.

Discover the installed registry:

```bash
swiftassist transform recipes --format markdown
swiftassist transform explain-recipe add-stored-property@1
```

Example intent:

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

representations:
  - PersistedTask
ownership: in-place
```

Plan, explain, approve, and apply:

```bash
swiftassist transform plan .swiftassist/intents/task-environment.yml

swiftassist transform explain stored-property-policy \
  --plan .swiftassist/runs/task-environment-constraint/plan.json

swiftassist transform apply \
  .swiftassist/runs/task-environment-constraint/plan.json \
  --approve stored-property-policy
```

Planning is read-only with respect to source. Its default bundle is:

```text
.swiftassist/runs/INTENT_ID/
  intent.json
  plan.json
  blobs/SHA256
  logs/
  proof.json
```

The plan contains operation metadata and blob hashes, never inline generated
source. Generated bytes are content-addressed in `blobs/`; full build and test
output stays in `logs/`; bounded agent reports act as indexes into those
artefacts.

Before publication, `transform apply`:

1. validates the intent, plan, recipe registry, project, topology, sources, and
   blobs against their hashes;
2. recreates the plan and rejects stale or tampered operations;
3. requires every typed decision and stable review approval;
4. copies tracked, dirty, and untracked workspace state into a shadow;
5. establishes configured baseline build, test, and SwiftAssist checks;
6. performs only declared create, replace, and delete operations in shadow;
7. parses changed Swift and enforces the recipe-specific change contract;
8. rejects any undeclared shadow diff;
9. replans the transformed shadow and requires zero remaining operations;
10. reruns configured verification;
11. revalidates the real workspace and publishes with a durable rollback
    journal.

A failed check publishes nothing. Recover an interrupted publication with:

```bash
swiftassist transform recover
```

### Assessments, ownership, and contracts

Plans are classified as `automatic`, `review`, `decisions-required`,
`protected`, or `blocked`. Protected, blocked, and decisions-required plans
contain no source operations. Review plans require all stable approval IDs.

Ownership is explicit:

- `managed`: SwiftAssist regenerates and verifies exact bytes;
- `one-shot`: SwiftAssist scaffolds once, then developers own the result;
- `in-place`: bounded edits to existing handwritten source;
- `build-generated`: reserved for derived build output workflows.

Change contracts are `equivalent`, `additive`, `managed-generation`,
`migration`, or `refactor`. A contract name alone is not proof: migration and
refactor recipes require recipe-specific evidence and remain non-automatic.

### Source-writing recipe portfolio

These registered recipes have admitted `plan`/`apply` scenarios. Most require
review; only admitted recomposition shapes default to automatic:

| Recipe | Class | Purpose |
| --- | --- | --- |
| `recompose-source-family@1` | T0 | Recompose configured source families while preserving declaration/API surfaces |
| `add-enum-case@1` | T1 | Add one exact enum case and expose unproven switch consequences |
| `add-stored-property@1` | T1 | Propagate one defaulted property across exact declared representations |
| `propagate-dependency@1` | T1 | Propagate one dependency through explicitly declared composition and forwarding sites |
| `add-navigation-destination@1` | T1 | Update explicitly anchored route, parser, router, and platform presentation sites |
| `evolve-codable-model@1` | T1 | Add one bounded compatible Codable property with historical fixtures |
| `actor-backed-repository@1` | T2 | Generate a cohesive actor-backed repository under explicit ownership and budgets |
| `derive-test-double@1` | T2 | Generate a managed actor-isolated double for a bounded async protocol |
| `state-machine@1` | T2 | Generate a validated deterministic state/event transition table |
| `derive-representation-adapter@1` | T2 | Generate a complete adapter for explicit direct or renamed fields |
| `scaffold-swiftui-feature@1` | T2 | Scaffold an unusually bounded, cohesive SwiftUI feature slice |
| `add-app-intent@1` | T2 | Generate a bounded App Intent that delegates to an existing domain command |

The exact schemas and limitations are generated from the executable in
[TransformationReference.generated.md](Documentation/TransformationReference.generated.md).

### Read-only semantic evidence milestones

The following T3 recipes are registered so agents can submit typed decision
packets and discover missing evidence. They never emit source operations:

- `migrate-callback-to-async@1`;
- `establish-task-ownership@1`;
- `harden-actor-reentrancy@1`;
- `propagate-concurrency-contract@1`;
- `correct-swiftui-state-ownership@1`;
- `evolve-persistence-schema@1`;
- `optimize-measured-hot-path@1`.

These are useful safe-abstention workflows, not partially implemented automatic
refactors. They remain `decisions-required` until stronger compiler identity,
cancellation, lifecycle, migration, or runtime measurement evidence exists.

### Transformation policy and managed drift

Optional `.swiftassist/transform.yml` policy narrows execution:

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

Repository policy may make recipe budgets stricter. It cannot bypass path
confinement, protected paths, ownership, hashes, stale-plan rejection,
approvals, shadow verification, declared-diff equality, idempotence, or atomic
recovery.

Verify managed output without changing it:

```bash
swiftassist transform verify --managed
swiftassist transform verify --managed --intents .swiftassist/intents
```

## Executable engineering scenarios

The repository contains a catalog of twenty-one engineering scenarios under
`Acceptance/Scenarios/`. The catalog is part documentation and part acceptance
portfolio: it records the product request, typed intent, evidence gates,
expected assessment, exact plan/proof artefacts, what is proven, and what
remains unproven.

```bash
swiftassist scenarios list --format agent
swiftassist scenarios show SA-SCENARIO-07 --format human
swiftassist scenarios reference \
  --output Documentation/ScenarioReference.generated.md
Scripts/verify-scenarios.sh
```

The current catalog distinguishes:

- thirteen implemented source-writing recipe scenarios with admitted plan/apply variants;
- seven T3 evidence milestones that are intentionally plan-only;
- one platform scenario covering plan conflict, staleness, recovery, dirty
  worktree preservation, and read-only multi-repository suite planning.

Success, blocked, protected, decisions-required, idempotent, drift, stale,
verification-failure, and recovery outcomes are first-class fixtures. A recipe
appearing in generic intent syntax is not considered source-writing until its
scenario gates admit that behaviour. See the generated
[scenario reference](Documentation/ScenarioReference.generated.md) and the
[scenario proposal](swiftassist-executable-scenario-library-proposal-v0.1.md).

## Coordinating agents and repositories

Saved plans expose overlapping paths and affected symbols before application:

```bash
swiftassist transform conflicts \
  .swiftassist/runs/agent-a/plan.json \
  .swiftassist/runs/agent-b/plan.json \
  --format agent
```

Read-only suite planning supports versioned intent sets across independent
repositories:

```yaml
schema: 1
format: swiftassist-transformation-suite
id: shared-domain-change
repositories:
  - id: core
    path: ../CorePackage
    intents:
      - .swiftassist/intents/domain.yml
  - id: app
    path: ../Application
    intents:
      - .swiftassist/intents/adapter.yml
```

```bash
swiftassist transform suite-plan suite.yml --format agent
```

Each repository receives an independent content-addressed plan and is applied
independently. SwiftAssist detects conflicts and blocked states before apply;
it does not currently claim atomic cross-repository publication.

## Measuring agent value

`benchmark compare` validates matched baseline and SwiftAssist-assisted agent
runs:

```bash
swiftassist benchmark compare baseline.json assisted.json --format agent
```

The comparator rejects mismatched source snapshots, model settings, or methods,
then evaluates explicit visible-byte, token, compile-repair, and defect
regression gates. This keeps claims about reduced context or repair burden tied
to reproducible inputs. See
[AgentBenchmarks.md](Documentation/AgentBenchmarks.md).

## Recomposition and `fix`

`swiftassist recompose` remains the standalone schema-v1 source-family
campaign. It is the proven T0-equivalent implementation reused by
`recompose-source-family@1`:

```bash
swiftassist recompose plan Sources Tests --output plan.json
swiftassist recompose explain FAMILY_ID --plan plan.json
swiftassist recompose apply plan.json \
  --approve APPROVAL_ID \
  --proof-output proof.json
swiftassist recompose recover
```

`swiftassist fix` remains deliberately separate from transformation recipes.
Its behaviour-equivalent automatic allowlist is currently empty, so it reports
availability but does not rewrite source. Review-required structured rule
suggestions are guidance, not mutation authority.

## Build plugin and LSP

Attach the read-only SwiftPM build plugin:

```swift
.target(
    name: "MyTarget",
    plugins: [
        .plugin(name: "SwiftAssistPlugin", package: "SwiftAssist")
    ]
)
```

The plugin receives authoritative target role/name metadata, runs syntax-only
non-blocking analysis, and emits declared report and completion-stamp outputs.
It never rewrites consumer source or invokes `transform apply`. Run a separate
`swiftassist ci` command for authoritative gating.

`swiftassist-lsp` publishes diagnostics under the SwiftAssist source identifier.
It accepts SwiftAssist and legacy StrictSwift editor settings during migration,
but remains an analysis surface only.

See [Integration.md](Documentation/Integration.md) for CI, SwiftPM, Xcode, and
agent integration details.

## Development and verification

Run the repository test suite through the project wrapper so scratch state is
kept outside the working tree:

```bash
Scripts/run-tests.sh
```

Build release before running the performance gates:

```bash
swift build -c release \
  --scratch-path /tmp/swiftassist-release
Scripts/run-performance-gates.sh \
  /tmp/swiftassist-release/release/swiftassist
```

Regenerate executable references:

```bash
swiftassist rules --format markdown \
  --output Documentation/RuleReference.generated.md
swiftassist rules --domain ownership-memory --format markdown \
  --output Documentation/OwnershipMemoryRuleReference.generated.md
swiftassist transform recipes --format markdown \
  --output Documentation/TransformationReference.generated.md
swiftassist scenarios reference \
  --output Documentation/ScenarioReference.generated.md
swiftassist review operators --format markdown \
  > Documentation/MutationOperatorReference.generated.md
```

Generated references are checked against the executable in tests. Do not
manually copy rule, recipe, scenario, or mutation-operator counts into generated
files.

Further architecture and acceptance documentation:

- [Recommended agent instructions](Documentation/AgentInstructions.md)
- [TransformationEngine.md](Documentation/TransformationEngine.md)
- [TransformationAcceptance.md](Documentation/TransformationAcceptance.md)
- [RecipeOpportunities.md](Documentation/RecipeOpportunities.md)
- [RecipeOpportunityManagement.md](Documentation/RecipeOpportunityManagement.md)
- [QualityGovernance.md](Documentation/QualityGovernance.md)
- [OwnershipMemory.md](Documentation/OwnershipMemory.md)
- [CompilerOwnershipEvidence.md](Documentation/CompilerOwnershipEvidence.md)
- [RuntimeMemoryEvidence.md](Documentation/RuntimeMemoryEvidence.md)
- [MemoryPolicy.md](Documentation/MemoryPolicy.md)
- [Recomposition.md](Documentation/Recomposition.md)
- [Apple deterministic surface census](Documentation/AppleDeterministicSurfaceCensus.md)
- [AGENTS.md](AGENTS.md)

SwiftAssist is available under the [MIT License](LICENSE).
