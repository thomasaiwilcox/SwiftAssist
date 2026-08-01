# StrictSwift → SwiftAssist

## Repository-grounded proposal for an agent-native deterministic engineering engine

- **Status:** high-level product and architecture proposal
- **Version:** 0.2
- **Date:** 1 August 2026
- **Repository:** `thomasaiwilcox/SwiftAssist`
- **Repository baseline:** public `main` as inspected on 1 August 2026, following the StrictSwift v2 reliability overhaul
- **Current public product name:** StrictSwift
- **Planned public product name:** SwiftAssist
- **Recommended working component name:** Transformation Engine

---

## 1. Executive summary

StrictSwift should evolve into an agent-native Swift engineering system that has two deliberately separate responsibilities:

1. **Prove and explain what is true about a Swift codebase.**
2. **Carry out explicitly authorised deterministic engineering work.**

The first responsibility already exists. The current repository contains an evidence-tiered analyser built around SwiftSyntax, project-graph analysis, optional SourceKit semantics, hash-bound compiler evidence, hash-bound Apple project evidence, deterministic reporting, build-tool plugins, an LSP, extensive tests, and guarded acceptance against a large pinned Swift application snapshot.

The second responsibility also has a surprisingly mature seed. `strictswift recompose` already plans content-addressed multi-file changes, classifies them as automatic, review, protected or blocked, verifies them in an isolated shadow workspace, compares build and API evidence, proves idempotence, rejects stale plans, publishes atomically, and retains a recovery journal.

The proposal is therefore **not** to bolt a separate “Forge” product onto StrictSwift. It is to generalise the proven recomposition machinery into a reusable **Transformation Engine** inside the same product.

The resulting product model would be:

```text
StrictSwift today                           SwiftAssist after rebrand
──────────────────────────────────          ──────────────────────────────────
check / ci / evidence                       check / ci / evidence
        │                                           │
        ▼                                           ▼
Evidence-tiered analysis                    Evidence-tiered analysis
        │                                           │
        ├── compact agent reports                   ├── compact agent reports
        ├── capability abstention                   ├── repository intelligence
        └── recompose campaign                      ├── impact analysis
                                                    └── deterministic transforms
```

The agent-facing development loop becomes:

```text
Agent understands the product request
        ↓
SwiftAssist returns a compact, evidence-labelled impact map
        ↓
Agent supplies the small set of genuinely semantic decisions
        ↓
SwiftAssist compiles those decisions into a content-addressed plan
        ↓
SwiftAssist verifies the plan in a shadow workspace
        ↓
SwiftAssist publishes atomically and returns a bounded report
        ↓
Agent writes only the bespoke behaviour that could not be derived
```

The central thesis remains:

> **An AI coding agent should make each semantic decision once. It should not spend model tokens manually expressing, locating, repairing and re-reading every mechanical consequence of that decision.**

This is a natural expansion of the repository’s current epistemic philosophy. Missing evidence must still cause abstention. Advisory evidence must still not be promoted into an automatic rewrite. A recipe must not become automatic merely because its output compiles. The Transformation Engine should inherit the same standards that made StrictSwift v2 trustworthy.

### Recommended executive decisions

1. **Integrate the capability entirely into the existing product and repository.** Do not create a separate Forge binary, package or commercial identity.
2. **Use `transform` as the public command family:** `strictswift transform` now and `swiftassist transform` after the rebrand.
3. **Keep `fix` semantically narrow.** It remains the behaviour-equivalent, single-finding edit path. It must not become a back door for architectural generation or semantic propagation.
4. **Generalise the existing recomposition campaign runtime.** Do not create a second shadow-workspace, transaction, proof or recovery system.
5. **Keep the analyser read-only.** Analysis may propose typed decision packets, but only an explicit transformation command may plan or mutate source.
6. **Deliver repository intelligence before broad code generation.** Compact impact and context reports can save input usage immediately and create the evidence foundation for safe recipes.
7. **Use versioned, declarative, non-Turing-complete intents and recipes.** The model supplies decisions; SwiftAssist owns mechanics.
8. **Do not print generated source to the agent by default.** Full plans and outputs live in content-addressed artefacts; stdout returns bounded summaries.
9. **Do not mutate source from the SwiftPM/Xcode build plugin.** Build integrations may analyse or verify drift, never silently transform a consumer project.
10. **Build the new internals with neutral names now.** Perform the public StrictSwift → SwiftAssist rebrand as a separate compatibility-managed release once the new product shape is real.

---

## 2. What exists in the repository today

This proposal is intentionally based on the current public implementation rather than an imagined greenfield architecture.

### 2.1 Package and product surface

`Package.swift` currently defines:

- the `strictswift` executable;
- the `strictswift-lsp` executable;
- the `StrictSwiftCore` library;
- the `StrictSwiftPlugin` build-tool plugin;
- one main `StrictSwiftTests` target.

`StrictSwiftCore` already depends on:

- `SwiftSyntax`;
- `SwiftParser`;
- `SwiftSyntaxBuilder`;
- `Yams`;
- `SystemPackage`.

That means the initial Transformation Engine does not require a new parser, YAML implementation, command framework or syntax-builder dependency. It can be added within the existing core target first. A new package target should be considered only after stable dependency boundaries emerge; creating one immediately would force broad public API extraction and could reproduce the over-decomposition problem the repository now actively addresses.

### 2.2 Current command architecture

`Sources/StrictSwiftCLI/StrictSwiftCLI.swift` registers these command families:

```text
check
ci
baseline
explain
rules
evidence
fix
feedback
recompose
```

The clean extension is:

```text
inspect
transform
recipes          # optionally nested beneath transform
```

The executable should remain one coherent tool. The agent should not have to install or coordinate a separate generator.

### 2.3 Evidence-tiered analysis

The current `RuleDescriptor` and `RuleRegistry` establish several important contracts:

- every rule has an immutable identifier and descriptor;
- evidence is deterministic or advisory;
- provenance is syntax, semantic, compiler, index or project graph;
- required capabilities are explicit;
- missing capabilities cause an abstention;
- only deterministic findings are gateable;
- rule IDs and descriptor registries are validated and fingerprinted;
- generated documentation comes from the executable registry.

The Transformation Engine should copy this **registry discipline**, not merge recipes into the rule registry. Rules and recipes answer different questions:

```text
Rule:   What condition did the evidence prove or suggest?
Recipe: What authorised transformation can be planned from explicit intent?
```

A parallel `TransformationRegistry` is therefore preferable to making recipes another `Rule` family.

### 2.4 Parsed source and project context

`SourceFile` already holds:

- an immutable Swift syntax tree;
- collected symbols;
- imports;
- exact source text;
- source-location conversion;
- source role and target classification;
- a fast content fingerprint;
- a SHA-256 content identity;
- suppression metadata.

`Analyzer` already performs:

- central file discovery and source-role selection;
- concurrent parsing;
- include/exclude filtering;
- semantic preflight;
- compiler-evidence loading;
- project-evidence loading;
- capability validation and abstention;
- incremental caching;
- deterministic result ordering.

`AnalysisContext` already owns or can lazily create:

- the complete parsed source set;
- a global reference graph;
- semantic resolution services;
- compiler evidence;
- project evidence;
- a shared parse-once recomposition plan.

This is a strong starting point for repository intelligence. However, the current types are organised around an analysis run. They should not simply be made mutable and handed to transformations. A new immutable `WorkspaceSnapshot` should be extracted from the same discovery and parsing infrastructure.

### 2.5 Current reference graph limitations

`GlobalReferenceGraph` and `ReferenceCollector` provide useful cross-file symbol and reference information, but their own design correctly describes name resolution as conservative. They were built primarily to avoid false dead-code claims, not to prove that every call site, conformance, construction site or representation has been found.

That distinction must survive in the new feature:

- syntax-derived references may provide impact **leads**;
- SourceKit/index identity may provide stronger declaration resolution;
- compiler evidence may prove particular failures or resolved calls;
- project evidence may prove target membership and project facts;
- no source should be rewritten as though a conservative name match were a complete semantic index.

An impact report must therefore carry evidence and completeness metadata just as a finding does.

### 2.6 Agent reporting

`AgentReporter` already emits compact, deterministically ordered JSON with:

- stable finding IDs;
- evidence and provenance;
- gateability;
- matched constructs;
- supporting context;
- source roles and targets;
- capability and skipped-rule metadata;
- typed duplication and recomposition decision packets.

This is a major advantage. The Transformation Engine should reuse the same reporting philosophy and common envelope conventions.

One current detail should be changed for future transformation plans: `recompose plan --format agent` currently renders the same full JSON plan as `--format json`. The full plan includes generated file content. That is appropriate for a self-contained artefact but counterproductive for an AI agent because it can feed all mechanically generated source back into the context.

The generic engine should separate:

```text
Full plan artefact on disk     Compact agent summary on stdout
──────────────────────────     ─────────────────────────────────
complete operations            operation counts and IDs
content hashes                  affected symbols and files
output blobs                    required decisions
source snapshots               manual extension points
verification contract          verification status
```

### 2.7 `fix` is intentionally not the transformation engine

The current v2 `fix` command is deliberately read-only. `AutomaticFixPolicy.allowlistedRuleIDs` is empty, and the final write boundary rechecks that a fix is both behaviour-equivalent and explicitly allowlisted.

That is a valuable contract and should remain intact.

`StructuredFix` and `FixApplier` are suitable for narrowly scoped diagnostic edits represented by source ranges. They are not the right abstraction for:

- adding or removing files;
- generating managed sources;
- changing several representations of a model;
- updating a protocol and its conformers;
- modifying project metadata;
- producing a verified migration;
- running a whole-workspace campaign.

Those operations belong to the content-addressed campaign model already demonstrated by recomposition.

### 2.8 Recomposition is the existing proof of concept

The current recomposition system already supplies most of the hard infrastructure a trustworthy Transformation Engine would otherwise need to invent:

- a read-only deterministic planner;
- exact source snapshots and SHA-256 bindings;
- authoritative or explicitly classified target topology;
- typed assessments: `automatic`, `review`, `protected`, `blocked`;
- content-addressed `create`, `replace` and `delete` operations;
- explicit approval provenance;
- path confinement;
- generated, macro, platform, legal-header and source-location boundaries;
- a shadow workspace containing the real dirty and untracked working state;
- baseline and post-change verification;
- parse and output-hash checks;
- declaration-surface comparison;
- compiler-diagnostic comparison;
- public-API comparison;
- optional semantic reference fingerprints;
- declared-diff enforcement;
- deterministic replanning and idempotence proof;
- stale-source revalidation immediately before publication;
- atomic publication;
- a durable rollback journal and recovery command;
- a proof bundle containing commands, checks, hashes, durations and tool versions.

These behaviours are tested, including shuffled-input determinism, stale-plan rejection, plan tampering, undeclared workspace changes, escaping paths and idempotent application.

The architectural recommendation is consequently:

> **Extract the generic campaign substrate from recomposition, then keep recomposition as its first specialised client.**

Do not replace the working recomposition engine in one large rewrite. Move the generic pieces behind compatibility-preserving adapters and keep the current plan/proof schemas readable.

### 2.9 Build plugin and LSP boundaries

The build-tool plugin currently runs `strictswift check`, declares exact inputs and report/stamp outputs, and intentionally performs non-blocking analysis. That boundary should remain read-only.

The LSP currently focuses on diagnostics and editor interaction. It may later expose:

- impact queries;
- recipe discovery;
- plan previews;
- explicit code actions that invoke a saved plan.

It should not automatically apply multi-file campaigns during document analysis or save operations.

### 2.10 Repository housekeeping exposed by this expansion

Two existing inconsistencies should be corrected before agent workflows depend on repository instructions:

- the repository is already named SwiftAssist, while the package, binaries, documentation and configuration namespace remain StrictSwift;
- the root `AGENTS.md` still describes an initial project with only a PRD and names superseded pre-v2 profiles, while `.github/copilot-instructions.md` reflects the current v2 evidence contract.

The rule registry is already the source of truth for generated documentation. Recipe documentation and agent instructions should follow the same pattern instead of maintaining multiple hand-written catalogues.

---

## 3. Product definition

SwiftAssist should become a local-first, model-agnostic Swift engineering assistant with four coordinated planes.

### 3.1 Analysis plane

Existing responsibilities:

- syntax and metric analysis;
- project-graph policy;
- semantic and index-backed analysis when available;
- compiler-backed findings;
- Apple project contracts;
- human, JSON, agent, SARIF and Xcode reports;
- baselines and advisory feedback.

### 3.2 Intelligence plane

New read-only responsibilities:

- symbol summaries;
- declaration and member inventories;
- reference and construction-site maps;
- protocol-conformance and requirement maps;
- representation-family maps;
- target, module and source-role context;
- test and fixture associations;
- expected change blast radius;
- relevant exemplars and recipes;
- explicit uncertainty and missing capabilities;
- compact context packets under a bounded output budget.

### 3.3 Execution plane

New explicit-write responsibilities:

- compile typed intent into a deterministic plan;
- request unresolved semantic decisions;
- generate or transform source through versioned recipes;
- propagate policy through registered representations;
- verify changes in a shadow workspace;
- publish atomically;
- recover interrupted campaigns;
- detect managed-source drift;
- regenerate versioned outputs.

### 3.4 Evidence plane

Existing and future evidence adapters:

- source syntax;
- project graph;
- SourceKit semantic identity;
- index data;
- compiler diagnostics and resolved calls;
- Apple project evidence;
- build and test evidence;
- migration evidence;
- runtime, accessibility and performance evidence when reproducibly available.

The planes should share immutable data contracts but retain different authority. An advisory finding cannot itself authorise a transform. A transform may use advisory information to form a review packet, but automatic eligibility must be based on hard predicates and complete required evidence.

---

## 4. Goals and non-goals

| Goals | Non-goals |
| --- | --- |
| Reduce agent input, output and repair usage | Invent compressed syntax for ordinary Swift statements |
| Let an agent express one semantic decision once | Embed an LLM inside SwiftAssist |
| Reuse the proven recomposition safety model | Turn every finding into an automatic fix |
| Produce idiomatic, cohesive Swift | Generate maximum amounts of code |
| Improve first-pass build and test success | Claim compilation proves product correctness |
| Make change blast radius explicit | Infer product policy from naming conventions alone |
| Make transformations deterministic and auditable | Build a Turing-complete second programming language |
| Keep source mutations transactional and recoverable | Mutate projects from a build plugin without explicit action |
| Support humans and any coding agent | Optimise exclusively for one model vendor |
| Preserve StrictSwift’s abstention discipline | Fall back to lexical guesses when semantic identity is required |
| Enable suite-wide consistency later | Attempt multi-repository orchestration in the first release |
| Measure real token and quality outcomes | Declare savings from generated line counts alone |

---

## 5. Design principles inherited from StrictSwift v2

### 5.1 Evidence before authority

Every transformation declares its required planning and verification capabilities. If those capabilities are incomplete, it abstains, blocks or produces a review-only packet.

### 5.2 Semantic decisions are explicit inputs

The tool must not silently choose:

- migration defaults;
- lossy mapping behaviour;
- user-facing labels;
- missing-data policy;
- conflict resolution;
- ownership boundaries;
- concurrency trade-offs;
- whether a public API change is acceptable.

Instead it emits a bounded decision request.

### 5.3 Automatic status comes from hard predicates

Scores, similarity and confidence values may rank opportunities. They must never independently authorise an automatic source mutation.

### 5.4 Plan first, apply separately

Every multi-file or generated change is represented by a saved, inspectable, content-addressed plan. Planning is read-only. Application always revalidates the plan against the current workspace.

### 5.5 No silent semantic guesses

If a target symbol is ambiguous, a representation family is incomplete, target membership is not authoritative, or a required compiler/index capability is unavailable, SwiftAssist must say so.

### 5.6 Deterministic, idempotent and reproducible

Given the same:

- tool and recipe versions;
- intent;
- project policy;
- source snapshot;
- evidence manifests;

SwiftAssist must produce the same plan. Replanning the transformed workspace must produce no remaining operation for the same intent.

### 5.7 Content is written to disk, not the agent context

Generated source, full diffs, compiler logs and test logs are artefacts. Agent output is a compact index into those artefacts.

### 5.8 Abstraction before generation

Before emitting a large scaffold, the planner should ask:

```text
Can existing code already satisfy this intent?
        ↓ no
Can a small generic abstraction remove the repetition?
        ↓ no
Can data/configuration represent the behaviour at runtime?
        ↓ no
Can a macro or build-time generator own the derived surface?
        ↓ no
Is managed generated source appropriate?
        ↓ no
Is a one-shot scaffold or in-place transform justified?
```

The engine is a mechanical-work minimiser, not a boilerplate maximiser.

### 5.9 Cohesion and mechanical-sympathy budgets

Every recipe may declare and enforce budgets for:

- files created;
- types introduced;
- protocols introduced;
- generated lines and bytes;
- public API growth;
- dependency fan-out;
- output-file length;
- build-time regression;
- target and module boundaries.

A recipe should be able to reject its own conventional scaffold when it would worsen the codebase.

### 5.10 Generated tests do not validate themselves

Generated infrastructure tests may prove structural contracts, round trips, cancellation, isolation or schema behaviour. Product acceptance tests must remain independently specified.

### 5.11 Build integrations remain read-only

SwiftPM and Xcode plugins may:

- analyse;
- verify managed-source drift;
- emit diagnostics and reports.

They must not rewrite checked-in source during a build.

### 5.12 Explainability and provenance

Every decision and changed file must be traceable to:

- an intent ID;
- a recipe and version;
- an evidence set;
- a plan operation;
- an approval, where required;
- a proof check.

---

## 6. Recommended naming and command surface

### 6.1 Retire Forge as a separate public concept

“Forge” was useful for exploring the idea, but it implies a distinct generator product and over-emphasises new-code creation. The actual opportunity is broader:

- inspect;
- plan;
- propagate;
- repair;
- verify;
- transform;
- regenerate.

The public component should therefore be called the **Transformation Engine**.

### 6.2 Public CLI before the rebrand

```bash
strictswift inspect symbol Task
strictswift inspect impact --intent .strictswift/intents/task-environment.yml
strictswift transform recipes
strictswift transform plan .strictswift/intents/task-environment.yml \
  --output .strictswift/runs/task-environment/plan.json
strictswift transform explain DECISION_ID \
  --plan .strictswift/runs/task-environment/plan.json
strictswift transform apply .strictswift/runs/task-environment/plan.json \
  --approve REVIEW_ID \
  --proof-output .strictswift/runs/task-environment/proof.json
strictswift transform verify --managed
strictswift transform recover
```

Existing commands remain:

```bash
strictswift check
strictswift ci
strictswift evidence
strictswift recompose
strictswift fix
```

`strictswift recompose` should remain a supported compatibility command. Internally, it can gradually become a specialised recipe/client of the generic campaign runtime.

### 6.3 Public CLI after the rebrand

```bash
swiftassist check
swiftassist inspect
swiftassist transform
swiftassist evidence
swiftassist recompose
```

A temporary `strictswift` executable wrapper should forward to `swiftassist` and emit a deprecation notice only in human output. Machine-readable output must remain clean.

### 6.4 Why CLI-first remains correct for Codex

Codex and other coding agents already have shell access. A CLI:

- avoids a large model-facing tool schema;
- works with any agent;
- is easy to benchmark;
- integrates with existing `AGENTS.md` guidance;
- reuses current JSON reporting;
- keeps the deterministic engine local.

An MCP adapter can be added later with a very small generic surface such as `inspect`, `plan`, `apply`, `verify` and `explain`. There should never be one model-facing tool per recipe.

---

## 7. Determinism and authorisation model

The existing recomposition assessments should be generalised rather than replaced.

| Assessment | Meaning | Apply behaviour |
| --- | --- | --- |
| `automatic` | Every semantic choice is explicit and every hard predicate is satisfied | Eligible without a recipe-specific approval, but still subject to all mechanical and verification gates |
| `review` | A complete mechanical plan exists, but one bounded engineering judgement needs approval | Requires explicit approval with provenance |
| `protected` | The source or boundary is intentionally excluded from this class of transform | No operations |
| `blocked` | Evidence, topology, safety or plan validity is insufficient | No operations |

A plan may also have an overall state of `decisions-required` when the tool can identify the blast radius but cannot yet create a complete mechanical plan.

### 7.1 Transformation classes

| Class | Description | Example | Default authority |
| --- | --- | --- | --- |
| **T0: Equivalent** | Intended behaviour and public surface remain unchanged | Physical recomposition, exact formatting-normalisation subcase | Automatic only after equivalence gates |
| **T1: Explicit-policy deterministic** | Behaviour changes exactly as declared in typed intent | Add a property with explicit defaults and projection policy | Review first; automatic subcases may later be admitted |
| **T2: Constrained synthesis** | Structure is derivable but bespoke logic remains | Repository scaffold, App Intent family, state-machine shell | Generate managed structure plus manual extension points |
| **T3: Semantic judgement** | Correctness depends on product, UX or operational meaning | Conflict resolution, migration inference, failure policy | Agent or human owns the decision; tool may only propagate it |

### 7.2 Analysis evidence is not transformation authority

A deterministic finding can prove that a configured condition exists. It does not automatically prove that one particular rewrite is behaviourally correct.

Likewise, an advisory finding may identify a useful refactoring opportunity but can never become an automatic operation without an independent transformation contract.

---

## 8. Proposed architecture

```text
┌─────────────────────────────────────────────────────────────────────┐
│ CLI / LSP preview / future MCP adapter                              │
└──────────────────────────────┬──────────────────────────────────────┘
                               │
                               ▼
┌─────────────────────────────────────────────────────────────────────┐
│ Workspace Builder                                                   │
│ - shared discovery and parse pipeline                              │
│ - SourceFile snapshots and SHA-256                                 │
│ - target/module/source-role topology                               │
│ - syntax, graph, semantic, compiler and project evidence           │
└──────────────────────────────┬──────────────────────────────────────┘
                               │
                               ▼
┌─────────────────────────────────────────────────────────────────────┐
│ Workspace Intelligence                                             │
│ - source document index                                            │
│ - symbols, members, references, construction sites                 │
│ - representation families and test associations                    │
│ - impact packets with evidence and completeness                    │
└──────────────────────────────┬──────────────────────────────────────┘
                               │
                               ▼
┌─────────────────────────────────────────────────────────────────────┐
│ Transformation Registry and Planner                                │
│ - versioned recipe descriptors                                     │
│ - intent validation                                                │
│ - decision requests                                                │
│ - architecture/minimality budgets                                  │
│ - content-addressed operations                                     │
│ - explicit change contract                                         │
└──────────────────────────────┬──────────────────────────────────────┘
                               │
                               ▼
┌─────────────────────────────────────────────────────────────────────┐
│ Campaign Runtime, extracted from recomposition                      │
│ - plan binding and fresh replanning                                │
│ - isolated shadow workspace                                        │
│ - baseline/post verification                                       │
│ - declared-diff and idempotence                                    │
│ - atomic publication and recovery                                  │
└──────────────────────────────┬──────────────────────────────────────┘
                               │
                               ▼
┌─────────────────────────────────────────────────────────────────────┐
│ Compact reports, proof bundle, metrics and content artefacts        │
└─────────────────────────────────────────────────────────────────────┘
```

### 8.1 Workspace Builder

A new immutable `WorkspaceSnapshot` should be produced by refactoring the common parts of `Analyzer` and `RecompositionEngine.plan`:

- path discovery and confinement;
- source-role classification;
- target/module topology;
- concurrent `SourceFile` parsing;
- configuration filtering;
- semantic setup;
- compiler-evidence loading;
- project-evidence loading;
- capability status;
- source and configuration fingerprints.

The analyser consumes the snapshot read-only. The Transformation Engine consumes the same snapshot read-only while planning. Neither owns mutable source state.

This avoids:

- duplicate parsing;
- different file-selection rules between analysis and transformation;
- inconsistent target membership;
- new path-confinement bugs;
- separate source hash models.

### 8.2 Source Document Index

`SourceDocumentInventory` is currently specialised for moving top-level declarations. It should be generalised into a broader source-accurate index while preserving the recomposition adapter.

Potential indexed facts include:

- top-level declarations and exact ranges;
- nominal members;
- stored and computed properties;
- initialisers and parameters;
- enum cases and associated values;
- protocol requirements;
- conformances and conditional conformances;
- exhaustive switch sites;
- construction sites;
- mapping functions and known projections;
- imports and conditional-import context;
- legal headers;
- generated, macro, platform and source-location boundaries;
- private/fileprivate collision risks;
- exact syntax fingerprints.

The index must label each fact with its provenance. A syntactic construction-site candidate is not equivalent to a compiler-resolved constructor call.

### 8.3 Transformation registry

A `TransformationRegistry` should mirror the strengths of `RuleRegistry`:

- validated unique kebab-case recipe IDs;
- explicit recipe versions;
- immutable descriptors;
- deterministic ordering;
- a registry fingerprint;
- generated JSON and Markdown documentation;
- compatibility and migration metadata.

A descriptor may contain:

```swift
struct TransformationDescriptor {
    let id: String
    let version: Int
    let title: String
    let summary: String
    let class: TransformationClass
    let requiredPlanningCapabilities: Set<AnalysisCapability>
    let supportedOwnershipModes: Set<SourceOwnershipMode>
    let defaultAssessment: TransformationAssessment
    let supportedSourceRoles: Set<SourceRole>
    let verificationContract: VerificationContractDescriptor
    let architectureBudgets: ArchitectureBudgets
}
```

This is illustrative, not a requirement to expose the exact type publicly.

### 8.4 Typed intent

Intent should be declarative YAML or JSON, validated against the selected recipe. It must not contain arbitrary code, loops, functions or shell commands.

```yaml
schema: 1
format: strictswift-transformation-intent
id: task-environment-constraint
recipe: add-stored-property@1

target:
  module: NorthstarDomain
  symbol: Task

property:
  name: environmentConstraint
  type: EnvironmentConstraint?
  default: nil

migration:
  existingValue: nil

representationFamily: task
projections:
  persistence: include
  cloudKit: include
  cove: include
  appEntity: exclude
  search: exclude

behaviour:
  absenceMeans: unrestricted

ownership: in-place
```

The agent’s job is to produce this compact decision record. The recipe’s job is to produce the mechanical change.

### 8.5 Decision requests

An incomplete intent should not produce guessed code. It should produce a compact response:

```json
{
  "schemaVersion": 1,
  "format": "agent-transformation-decisions",
  "status": "decisions-required",
  "recipe": "add-stored-property@1",
  "questions": [
    {
      "id": "existing-value",
      "prompt": "What value should existing persisted records receive?",
      "allowed": ["nil", "unrestricted", "custom"]
    },
    {
      "id": "app-entity-exposure",
      "prompt": "Should the AppEntity projection expose the property?",
      "allowed": ["include", "exclude"]
    }
  ],
  "impactSummary": {
    "declarations": 5,
    "constructionSites": 31,
    "behaviouralConsumers": 2
  }
}
```

### 8.6 Transformation plan

The generic plan should bind:

- plan schema and format;
- tool version;
- recipe ID and version;
- recipe-registry fingerprint;
- intent hash;
- project root hash;
- configuration/policy hash;
- topology hash;
- evidence-manifest hashes;
- complete source snapshot;
- decisions and approval requirements;
- change contract;
- architecture budgets;
- content-addressed operations;
- expected manual extension points;
- warnings, protections and blockers.

### 8.7 Content-addressed plan bundle

`RecompositionOperation` currently embeds `newContent` in the plan. For broad generation, the generic engine should use a bundle:

```text
.strictswift/runs/TASK_ID/
  intent.yml
  plan.json
  blobs/
    20f6…       # exact generated output bytes
    74aa…
  proof.json
  logs/
  summaries/
```

`plan.json` refers to output blobs by SHA-256. This retains reproducibility without forcing generated source into agent output.

An optional portable export may embed blobs when a single self-contained file is required.

### 8.8 Change contracts

Recomposition can require an identical declaration and public-API surface because it is behaviour-preserving. Feature generation cannot use that same invariant.

The generic verifier therefore needs an explicit change contract:

| Contract | Intended delta | Typical gates |
| --- | --- | --- |
| `equivalent` | No behaviour or public-surface change | declaration/API/diagnostic equality, build, tests, idempotence |
| `additive` | Exactly declared symbols or conformances may be added | allowed API delta, no undeclared removals, build, tests |
| `migration` | Explicit schema and compatibility transition | old/new fixture migration, round-trip checks, declared schema delta |
| `managed-generation` | Generated outputs are exact functions of intent and recipe | regeneration equality, drift check, build, contracts |
| `refactor` | Behaviour preserved; physical/internal structure may change | API equality, relevant tests, semantic/reference checks |

A change contract is not proof of product correctness. It describes the intended mechanical envelope so the verifier can reject unintended changes.

### 8.9 Campaign runtime

The following recomposition components should be extracted or generalised:

- shadow workspace creation;
- verification command execution;
- network-denial policy;
- path confinement;
- source snapshotting;
- content-addressed operations;
- plan binding;
- fresh deterministic replanning;
- declared-diff verification;
- command records and check results;
- proof bundles;
- transaction journals;
- atomic publication;
- recovery.

Recomposition-specific checks remain in its recipe/adapter:

- declaration-body byte equality;
- import-set policy;
- owner-family classification;
- traversal reduction;
- exact file-layout comment handling.

### 8.10 Verification pipeline

A generic application pipeline should be:

```text
Validate intent and recipe version
→ validate saved plan contract
→ re-create a fresh canonical plan
→ validate current source/evidence hashes
→ create exact shadow workspace
→ establish configured green baseline
→ apply only declared operations in shadow
→ parse every changed Swift file
→ validate generated hashes and ownership headers
→ apply recipe-specific semantic/change-contract checks
→ run build and selected tests
→ run StrictSwift against the transformed shadow
→ compare permitted compiler and public-API deltas
→ reject undeclared workspace changes
→ replan to prove idempotence
→ revalidate the real workspace
→ publish atomically under a recovery journal
→ emit proof and compact result
```

A failed gate publishes nothing.

---

## 9. Concrete codebase integration plan

### 9.1 Keep one core module initially

The first implementation should remain inside `StrictSwiftCore` using directory boundaries. This avoids prematurely creating public modules and circular dependencies around `SourceFile`, configuration, evidence and recomposition.

A later target split may be justified after the shared workspace and campaign APIs stabilise.

### 9.2 Proposed new source layout

```text
Sources/StrictSwiftCore/
  Workspace/
    WorkspaceBuilder.swift
    WorkspaceSnapshot.swift
    WorkspaceCapabilityStatus.swift
    SourceDocumentIndex.swift
    ImpactAnalyzer.swift
    ImpactModels.swift
    WorkspaceQuery.swift

  Transformation/
    TransformationEngine.swift
    TransformationDescriptor.swift
    TransformationRegistry.swift
    TransformationIntent.swift
    TransformationDecision.swift
    TransformationAssessment.swift
    TransformationPlan.swift
    TransformationOperation.swift
    TransformationContentStore.swift
    ChangeContract.swift
    ArchitectureBudgets.swift
    TransformationVerifier.swift
    TransformationTransaction.swift
    TransformationProofBundle.swift
    TransformationReporter.swift

  Transformation/Recipes/
    RecompositionRecipeAdapter.swift
    DeriveTestDoubleRecipe.swift
    AddEnumCaseRecipe.swift
    AddStoredPropertyRecipe.swift
```

This is a logical layout, not a recommendation to create one file for every tiny type. Cohesive types should be combined where that improves navigation and compilation.

### 9.3 Existing-file change map

| Existing area | Recommended change |
| --- | --- |
| `Package.swift` | Add no mandatory dependency initially; SwiftSyntaxBuilder and Yams are already available |
| `StrictSwiftCLI.swift` | Register `InspectCommand` and `TransformCommand` |
| `Analyzer.swift` | Extract reusable discovery/parsing/workspace construction rather than duplicating it |
| `SourceFile.swift` | Retain as immutable parsed-file primitive; add only source-accurate helpers proven broadly useful |
| `AnalysisContext` | Remain analysis-scoped; consume a shared snapshot rather than becoming the transformation state holder |
| `GlobalReferenceGraph.swift` | Add evidence-labelled query surfaces and completeness metadata; do not overstate name-based resolution |
| `SourceDocumentInventory.swift` | Generalise shared source indexing while preserving recomposition behaviour through an adapter |
| `RecompositionModels.swift` | Keep schema-v1 compatibility; adopt generic operation/proof primitives gradually |
| `RecompositionVerification.swift` | Extract campaign-level verification services; retain equivalence-specific checks in recomposition |
| `RecompositionTransaction.swift` | Generalise into the one atomic publication/recovery implementation |
| `RuleDescriptor.swift` | Use as design precedent for a separate recipe descriptor/registry |
| `AgentReporter.swift` | Extract reusable agent envelope/ordering helpers and add bounded transform summaries |
| `Fix.swift` / `FixApplier.swift` | Preserve current policy and purpose; do not route transformations through them |
| `Configuration.swift` | Avoid destabilising schema 2 initially; use separate versioned intent/policy files |
| `StrictSwiftPlugin.swift` | Add drift verification only after stable; never apply source changes during builds |
| `LSPServer.swift` | Later expose inspect/plan previews; replace hard-coded catalogues with registry-derived metadata |
| `AGENTS.md` | Replace stale pre-v2 instructions and generate recipe usage guidance from canonical registries |

### 9.4 Common campaign extraction without a flag day

The refactor should proceed in compatibility-preserving stages:

1. Introduce generic internal operation, command-record, check-result, shadow-workspace and transaction types.
2. Adapt recomposition to use them while preserving its public plan/proof JSON.
3. Run all existing recomposition tests unchanged.
4. Add cross-campaign tests around the extracted substrate.
5. Only then add the first new recipe.

The extraction itself should be a T0 equivalent transformation: no changed CLI behaviour, no altered plan bytes unless deliberately versioned, and no weakened verification.

---

## 10. Repository intelligence and context compression

The first new user-visible capability should be read-only.

### 10.1 Why this comes before broad generation

Coding agents often consume more tokens reconstructing the repository than writing the final code. They search for:

- the canonical declaration;
- all representations;
- construction sites;
- conformers;
- target membership;
- related tests;
- the local architecture pattern;
- the likely blast radius.

StrictSwift already parses and indexes much of the necessary syntax. Turning that into a compact, evidence-labelled query layer gives immediate value with much less mutation risk.

### 10.2 Proposed commands

```bash
strictswift inspect symbol Task --format agent
strictswift inspect references Task.environmentConstraint --format agent
strictswift inspect construction-sites Task --format agent
strictswift inspect conformers TaskRepository --format agent
strictswift inspect representations Task --format agent
strictswift inspect tests-for TaskRepository --format agent
strictswift inspect impact --intent intent.yml --format agent
strictswift inspect context TaskAvailabilityEvaluator \
  --budget-bytes 12000 \
  --format agent
```

### 10.3 Evidence-labelled impact packets

An impact packet should include:

```text
Canonical declaration
  path, range, SHA-256, target, module, source role

Resolved related symbols
  grouped by syntactic, semantic, index or compiler provenance

Potential consequences
  construction sites
  exhaustive switches
  conformers
  projections
  fixtures and tests

Completeness
  capabilities present
  skipped dimensions
  unresolved ambiguities

Decision requirements
  semantic questions the tool cannot answer
```

Example:

```json
{
  "schemaVersion": 1,
  "format": "agent-impact",
  "subject": "Task.environmentConstraint",
  "capabilities": ["syntax", "project-graph"],
  "completeness": {
    "references": "conservative",
    "targetMembership": "authoritative",
    "constructionSites": "not-proven-complete"
  },
  "canonicalDeclaration": {
    "file": "Sources/Domain/Task.swift",
    "line": 21,
    "target": "NorthstarDomain"
  },
  "groups": {
    "representations": 5,
    "constructionSites": 31,
    "behaviouralConsumers": 2,
    "directTests": 14
  },
  "skipped": [
    {
      "dimension": "resolved-call-index",
      "reason": "Index capability unavailable"
    }
  ]
}
```

### 10.4 Bounded output

The query layer should support deterministic limits:

- byte budget;
- maximum members per group;
- summary-only mode;
- exact continuation cursor or artefact path;
- no full-file source unless explicitly requested;
- minimal declaration signatures rather than bodies by default.

This is essential to the product’s token-saving claim.

---

## 11. Recipe and generation model

### 11.1 Recipes are versioned engineering contracts

A recipe is not merely a text template. It specifies:

- accepted intent schema;
- required evidence;
- supported source shapes;
- hard blockers;
- output ownership;
- minimality and architecture budgets;
- decisions that must be explicit;
- deterministic operation planning;
- verification requirements;
- manual extension points;
- upgrade and compatibility behaviour.

Example IDs:

```text
recompose-source-family@1
derive-test-double@1
add-enum-case@1
add-stored-property@1
actor-backed-repository@1
app-intent-family@1
state-machine@1
```

### 11.2 Ownership modes

| Mode | Source of truth | Suitable use |
| --- | --- | --- |
| `managed` | Intent plus recipe version | Test doubles, mappings, state-machine tables, repetitive Apple integration surfaces |
| `one-shot` | Generated source after initial creation | Bespoke features where only the starting structure is conventional |
| `in-place` | Existing handwritten source plus applied intent | Property/enum/signature propagation and semantic codemods |
| `build-generated` | External schema or manifest | Fully derived sources that should not be committed |

Managed output should contain a stable header and provenance:

```swift
// Generated by SwiftAssist.
// Recipe: derive-test-double@1
// Intent: task-repository-test-double.yml
// Output SHA-256: …
// Do not edit directly.
```

Manual product logic lives in separate handwritten extensions or handler types.

### 11.3 Recipe documentation

The existing `strictswift rules` command demonstrates the correct pattern. Add:

```bash
strictswift transform recipes --format json
strictswift transform recipes --format markdown
strictswift transform explain-recipe add-stored-property@1
```

Generate and byte-compare a checked-in `Documentation/TransformationReference.generated.md` in CI.

Agent instructions should ask only for the relevant recipe schema rather than loading the entire catalogue.

### 11.4 No arbitrary templating language

Recipes are implemented and tested Swift code composed from safe internal primitives. Project-authored intent may select options, but it may not execute arbitrary scripts or inject uncontrolled template logic.

Custom verification commands remain argv-based and confined just as recomposition commands are today.

---

## 12. Complete capability map

The following table captures the broader opportunity while distinguishing what the repository can support now from what requires new evidence or policy.

| Capability | Existing substrate | Main gap | Recommended horizon |
| --- | --- | --- | --- |
| Physical source recomposition | Complete `recompose` planner/campaign | General campaign extraction | Existing / first client |
| Compact rule and diagnostic reports | `AgentReporter`, stable IDs, evidence metadata | Root-cause grouping and bounded artefact references | Early |
| Symbol/declaration inspection | `SourceFile`, `SymbolCollector`, project topology | Public workspace query model | Early |
| Conservative impact analysis | `GlobalReferenceGraph`, references, source roles | Completeness/evidence labelling | Early |
| Exact target-aware impact | Project evidence and SwiftPM topology | Unified `WorkspaceSnapshot` | Early–mid |
| Managed test doubles and spies | Protocol syntax, SwiftSyntaxBuilder | Recipe, concurrency-safe generated patterns, independent contracts | Early–mid |
| Builders, fixtures and previews | Syntax and managed generation | Project profile and ownership policy | Early–mid |
| State-machine generation | SwiftSyntaxBuilder/YAML | Declarative state schema and side-effect extension points | Mid |
| Add enum case | Exact enum syntax and switch discovery | Explicit policy for each behavioural switch; semantic completeness | Mid |
| Add stored property | Exact declaration syntax | Initialiser, Codable, persistence and projection policy | Mid |
| Construction-site repair | Syntax candidates, compiler evidence channel | Stable compiler-diagnostic adapters and exact call identity | Mid |
| Protocol requirement propagation | Symbol graph and conformances | Authoritative conformer/requirement identity | Mid–late |
| Rename or move symbol | Syntax ranges and optional semantic/index support | Complete semantic references and stale-index handling | Late |
| Async/throws propagation | Compiler evidence and concurrency rules | Bounded compiler-guided repair loop | Mid–late |
| Sendable/actor-isolation propagation | Compiler evidence and StrictSwift checks | Explicit ownership/isolation policy; no lexical guessing | Mid–late |
| Repository/service scaffolds | SwiftSyntaxBuilder, configuration, verification | Stable project architecture profile and minimality checks | Mid |
| DTO/persistence/CloudKit/Cove mappings | Project evidence infrastructure | Explicit representation-family registry and mapping policy | Mid |
| Dependency injection registration | Project graph and recipe generation | Repository-specific registration contract | Mid |
| App Intents/AppEntity families | Apple project evidence and compiler channel | Versioned Apple recipe pack and macro/build verification | Mid–late |
| Widgets/Live Activities/system surfaces | Apple evidence model | Target metadata, product policy and runtime tests | Late |
| Build/package/resource registration | Project evidence and topology | Structured project adapters; never textual `.pbxproj` mutation | Mid–late |
| Privacy/entitlement validation | Existing project contracts | Mutation requires explicit target policy and authorised adapter | Late |
| Contract-test matrices | Test source classification and generation | Independent contract definitions | Mid |
| Relevant-test selection | References, target topology, source roles | Conservative completeness model | Early–mid |
| Compiler-guided repair | Compiler evidence and campaign runtime | Stable repair mappings and bounded iteration | Mid–late |
| Semantic codemods | SwiftSyntax and recomposition safety | Recipe-specific semantic proof | Mid–late |
| Opportunity mining | Duplication and fragmentation analysis | Recurrence/edit-history metrics and recipe admission process | Late |
| Multi-repository propagation | Content-addressed plans and shared policies | Suite manifest, compatibility graph and transactional boundaries | Late |
| Parallel-agent conflict detection | Saved intents/plans and symbol snapshots | Plan registry and symbol-level overlap service | Late |

---

## 13. High-value deterministic work categories

### 13.1 Semantic change propagation

This remains the most compelling long-term category.

A single decision such as adding a property can require updates to:

- the canonical domain type;
- explicit initialisers;
- persistence records;
- CloudKit mappings;
- Codable payloads;
- export formats;
- App Entities;
- search projections;
- fixtures;
- previews;
- tests;
- exhaustive assertions.

SwiftAssist should only propagate to relationships it can prove or that the project explicitly registers. Naming similarity alone is not enough.

### 13.2 Enum-case propagation

The mechanical surface includes:

- enum declaration;
- Codable compatibility;
- AppEnum projections;
- labels, icons and sorting tables;
- fixtures;
- exhaustive switches.

Every switch must be classified:

- derived mapping with an explicit value;
- safe default branch already present;
- behavioural decision required;
- protected or generated boundary.

### 13.3 Initialiser and construction-site repair

The compiler already exposes many missing-argument failures. Instead of making the agent consume and repair each diagnostic, a bounded adapter can:

- identify the declaration and exact constructor call;
- apply declared defaults where permitted;
- leave explicit decision points where a value is required;
- rebuild once;
- stop if the diagnostic class changes or iteration limits are reached.

### 13.4 Protocol and conformance propagation

When a protocol changes, SwiftAssist may derive:

- stubs in approved mocks and previews;
- invocation tracking;
- controlled return/error values;
- async stream controls;
- shared contract adapters.

Production implementations requiring behavioural logic remain explicit extension points.

### 13.5 Test doubles, spies, fixtures and previews

These are strong early managed-generation candidates because they are verbose, interface-derived and usually low in semantic entropy.

The recipe must account for:

- actors and sendability;
- async and throwing requirements;
- captured parameters;
- invocation counts;
- stream continuation lifecycle;
- deterministic reset;
- test source role;
- generated-source protection.

### 13.6 Representation mappings

A project-authored representation registry can describe:

```yaml
schema: 1
format: strictswift-representation-registry
families:
  - id: task
    canonical:
      module: NorthstarDomain
      symbol: Task
    projections:
      - symbol: PersistedTask
        policy: lossless
      - symbol: CloudTaskRecord
        policy: versioned
      - symbol: TaskAppEntity
        policy: projection
      - symbol: CoveTask
        policy: versioned-export
```

SwiftAssist can then generate or validate:

- mappings;
- missing-field reports;
- round-trip contracts;
- defaults;
- compatibility hooks;
- migration extension points.

Lossy mappings always require explicit policy.

### 13.7 Dependency registration

Adding a service often repeats:

- dependency key;
- live value;
- test value;
- preview value;
- container registration;
- root composition;
- validation tests.

A project profile can encode the settled Northstar dependency pattern. The recipe should not invent a dependency-injection architecture for an unprofiled repository.

### 13.8 App Intent families

One domain capability may require:

- `AppEntity`;
- `EntityQuery`;
- `AppEnum`;
- parameter summaries;
- intents;
- shortcut phrases;
- deep links;
- dependency access;
- error mapping;
- target metadata.

SwiftAssist can generate the conventional family while leaving product wording and command handlers explicit.

### 13.9 State machines and decision tables

Declarative state models can produce:

- state and event types;
- legal transition validation;
- invalid-transition errors;
- reachability and dead-state checks;
- transition-table tests;
- diagrams;
- Codable compatibility;
- side-effect extension points.

Where practical, the runtime should interpret a compact table rather than expand it into unnecessarily large generated switches.

### 13.10 Contract-test matrices

One independently authored contract can be run against multiple implementations. SwiftAssist may derive adapters and test registration, but the behavioural contract must not be inferred from the implementation it tests.

### 13.11 Concurrency and lifecycle patterns

StrictSwift’s compiler-evidence and concurrency-rule work creates a distinctive opportunity for carefully admitted recipes covering:

- actor-owned mutable state;
- structured task ownership;
- cancellation propagation;
- `AsyncStream` termination;
- continuation cleanup;
- timeout and retry shells;
- sendability-safe test state;
- actor-safe dependency access.

These recipes must use compiler-backed verification and explicit ownership policy. They are not suitable for automatic lexical rewriting.

### 13.12 Build and project mechanics

Potential deterministic tasks include:

- SwiftPM target/product/resource registration;
- test-target wiring;
- plugin configuration;
- generated Info.plist fragments;
- privacy-manifest entries;
- entitlement policy manifests;
- string-catalog keys;
- CI matrices;
- test plans;
- documentation registration.

The current recomposition topology code correctly refuses to edit legacy explicit-membership `.pbxproj` files as text. That policy should apply product-wide. Xcode project mutation requires a structured, authoritative adapter or it remains plan-only.

### 13.13 Semantic codemods and refactoring

Later recipe families may include:

- Observation migration;
- callback-to-async migration;
- API renames;
- type moves;
- access-control tightening;
- owned-task migration;
- removal of redundant wrappers;
- protocol elimination or introduction under an explicit architecture decision;
- recomposition of over-decomposed files;
- consolidation of repeated patterns into an existing generic abstraction.

Each codemod needs its own change contract. “Refactor” is not one universal recipe.

### 13.14 Multi-repository and suite-wide propagation

Once Northstar shared packages stabilise, a higher-level suite manifest could coordinate:

- shared API migrations;
- compatible recipe versions;
- app-specific adapters;
- core-package upgrade checks;
- local policy overrides;
- drift reports across products.

This should remain a later layer built on independent per-repository plans and proofs. A failed repository must not leave a half-applied suite migration.

### 13.15 Opportunity discovery

StrictSwift already analyses duplication and physical fragmentation. Later, SwiftAssist could combine:

- repeated syntax shapes;
- recurring agent edits;
- compile-repair histories;
- duplicated mappings and fixtures;
- review corrections;
- source volume and variation.

It may then propose candidate recipes or generic abstractions. It must never silently convert arbitrary existing code into an organisational standard.

### 13.16 Parallel-agent coordination

Saved intents and symbol-bound plans can later support:

- overlapping-symbol detection;
- source-snapshot conflict prediction;
- intent dependency ordering;
- managed-output regeneration after merges;
- semantic conflict reports that are more useful than line conflicts.

This becomes valuable when several agents work on different Northstar applications concurrently, but it depends on the earlier plan and symbol-identity foundations.

---

## 14. Architecture profiles and minimality policy

A recipe should not hard-code one universal architecture. Project profiles describe settled conventions.

```yaml
schema: 1
format: strictswift-transformation-policy
profile: northstar

architecture:
  observation: Observation
  mutableServices: actor
  uiModels: MainActor
  testing: swift-testing
  dependencyInjection: NorthstarDependencies

minimality:
  preferExistingGenericAbstractions: true
  avoidOneTypePerFile: true
  maximumNewFilesPerIntent: 4
  maximumNewProtocolsPerIntent: 1
  maximumGeneratedLinesPerIntent: 1500

ownership:
  managedRoot: Sources/Generated/SwiftAssist
  generatedHeadersRequired: true

protected:
  paths:
    - Sources/HandTuned/**
  symbols:
    - CloudKitExecutor
```

The profile can state conventions; it cannot bypass path, evidence, stale-source or verification gates.

### 14.1 Avoiding over-decomposition

Before accepting a scaffold, the planner should report:

- files before and after;
- types and protocols introduced;
- whether each abstraction has multiple consumers;
- dependency changes;
- output-file sizes;
- whether an existing type can absorb the capability coherently;
- relevant fragmentation and duplication findings.

Example rejection:

```text
Recipe plan blocked by Northstar minimality policy.

Proposed:
- 7 files
- 4 protocols
- 3 single-use wrappers

Budget:
- maximum 4 files
- maximum 1 new protocol

Suggested alternative:
Extend the existing EntityRepository<Task> and generate one adapter.
```

---

## 15. Agent-facing output and token economics

### 15.1 The complete agent loop is the optimisation target

Usage is consumed by more than generated source:

```text
repository discovery
+ prompt/context ingestion
+ reasoning
+ source emission
+ compiler/test feedback
+ repair turns
+ re-reading changed files
```

SwiftAssist should reduce every mechanical component while preserving the semantic reasoning component.

### 15.2 Compact output contract

Agent reports should default to:

- deterministic key ordering;
- no generated source;
- no full diff;
- no raw compiler/test log;
- counts and stable IDs;
- evidence and completeness;
- decisions required;
- changed symbols and files;
- manual extension points;
- verification status;
- artefact paths and hashes.

The agent can request a specific declaration, operation or failure by ID.

### 15.3 Mechanical expansion metrics

Every proof bundle should record:

- intent bytes;
- plan metadata bytes;
- agent-visible summary bytes;
- generated or transformed source bytes;
- changed files and declarations;
- manual decision count;
- model-owned source bytes, when supplied by the integration;
- build and test attempts;
- deterministic repair iterations;
- verification duration.

A useful metric is:

```text
mechanical expansion ratio
  = mechanically produced source bytes
    ÷ agent-visible intent and summary bytes
```

The product metric remains:

> **Accepted production-quality change per uncached model token.**

### 15.4 Initial savings hypotheses

These are benchmark hypotheses, not promises:

| Work type | Plausible whole-run reduction once mature |
| --- | ---: |
| Ordinary `if`, `guard` or loop shorthand | No meaningful benefit; potentially negative |
| Compact impact/context report | 15–40% on repository-discovery-heavy tasks |
| Managed test double or fixture family | 15–35% |
| Repository/service scaffold | 20–45% |
| Cross-representation property propagation | 50–80% |
| Large schema/API migration | 60–90% of the mechanical portion |
| Novel product logic or algorithm | 0–10% |
| Broad mature-project average | 20–40% may be achievable after substantial recipe coverage |

The benchmark must count additional tool calls, plan output and later re-reading. A generator that produces 10,000 tokens and immediately prints them back to the model has not achieved the intended saving.

---

## 16. Configuration and schema strategy

### 16.1 Do not destabilise schema 2 unnecessarily

`Configuration` currently enforces an exact schema-2 contract and rejects unknown keys. The README presents v2 as an intentional clean break.

The transformation MVP should therefore use separate versioned files:

```text
.strictswift/
  transform.yml              # repository transformation policy
  representations.yml        # optional domain representation registry
  recipes.lock               # exact built-in/external recipe versions
  intents/
    *.yml
  runs/
    */
```

This keeps analysis configuration stable while the transformation schema evolves.

### 16.2 Consolidation at the SwiftAssist major release

The later rebrand can introduce a new configuration schema with clearer sections:

```yaml
schema: 3
product: swiftassist

analysis:
  # current analysis configuration

transformation:
  # recipes, ownership, budgets and verification

integrations:
  # compiler, project, test and measurement evidence
```

Readers should continue discovering legacy `.strictswift.yml` and `.strictswift/` paths during a deprecation window.

---

## 17. Rebrand strategy: StrictSwift to SwiftAssist

The repository name already anticipates the broader product, while the package and public API still use StrictSwift. The rebrand should be compatibility-managed and separate from the initial campaign extraction.

### 17.1 Build neutral internals now

Use names such as:

- `WorkspaceSnapshot`;
- `TransformationEngine`;
- `TransformationRegistry`;
- `CampaignVerifier`;
- `AtomicWorkspaceTransaction`.

Avoid introducing public types named `StrictSwiftForge` that would immediately need renaming.

### 17.2 Recommended staged release

**Stage A — StrictSwift v2.x**

- add `inspect` and `transform` experimentally;
- keep package/module/product names;
- extract generic campaign internals;
- establish recipes and benchmarks.

**Stage B — SwiftAssist v3**

- package name becomes `SwiftAssist`;
- primary executable becomes `swiftassist`;
- add `swiftassist-lsp` and `SwiftAssistPlugin` public products;
- retain a `strictswift` wrapper executable;
- keep the core Swift module name `StrictSwiftCore` temporarily if necessary to avoid forcing all library consumers through a simultaneous source-breaking import migration;
- discover both `.swiftassist*` and `.strictswift*` configuration paths, preferring the new namespace;
- accept legacy proof and evidence format identifiers.

**Stage C — later major release**

- consider renaming the core Swift module to `SwiftAssistCore`;
- remove compatibility wrappers only after measured usage and a published migration path.

### 17.3 Machine-readable compatibility

Human output may display deprecation notices. JSON, SARIF, agent and proof outputs must not be polluted with unstructured warnings. Deprecations belong in typed metadata or stderr where contractually safe.

### 17.4 Agent instruction consolidation

Before the rebrand:

- correct `AGENTS.md` to the current v2 architecture;
- generate recipe references from the executable;
- avoid copied rule/recipe counts;
- teach agents the plan/apply separation;
- state clearly that build plugins do not mutate source.

After the rebrand, generate or verify:

- `AGENTS.md` guidance;
- Copilot instructions;
- command reference snippets;
- editor configuration namespaces.

---

## 18. Initial recipe portfolio

The first portfolio should be small enough to adjudicate deeply.

### 18.1 Existing recipe: source-family recomposition

Treat current recomposition as the reference campaign:

- T0 equivalent;
- proven plan/apply separation;
- automatic/review/protected/blocked assessments;
- extensive verification.

It establishes the quality bar for every later recipe.

### 18.2 Read-only foundation: impact analysis

Before a new mutating recipe, ship:

- symbol summary;
- construction-site candidates;
- exhaustive-switch candidates;
- conformer map;
- relevant tests;
- evidence/completeness report.

This can be benchmarked immediately and helps develop the broader workspace index.

### 18.3 First managed generator: test double

`derive-test-double@1` is a strong first new mutating recipe because:

- its source is an explicit protocol;
- output can live in test-only managed source;
- it offers high expansion from a compact intent;
- it exercises async, throwing, actor and stream shapes;
- regeneration and drift are easy to verify;
- it does not silently change production behaviour.

It should begin review-only and support a deliberately bounded protocol surface.

### 18.4 First propagation recipe: add enum case

`add-enum-case@1` should initially:

- identify the exact enum declaration;
- identify exhaustive switches and registered projections;
- require an explicit value or action for every derived mapping;
- produce decision packets for behavioural switches;
- block conditional compilation, macros or unresolved identity where unsupported;
- remain review-only until narrow subcases have passed acceptance.

### 18.5 Second propagation recipe: add stored property

`add-stored-property@1` should initially require:

- an exact target symbol;
- an explicit default or per-site policy;
- an explicit initialiser strategy;
- an explicit Codable/persistence policy;
- a registered representation family for cross-model propagation;
- an API-change contract;
- build and relevant tests.

The recipe should not infer that similarly named types are projections of one another.

### 18.6 First constrained scaffold: actor-backed service/repository

This recipe can later exercise:

- project profiles;
- architecture budgets;
- managed and handwritten ownership;
- dependency registration;
- test doubles;
- contract tests;
- StrictSwift concurrency verification.

It should be admitted only after Northstar’s repository pattern has stabilised across several real examples.

---

## 19. Compiler-guided repair loop

A bounded repair loop can provide substantial savings, but it must preserve the evidence philosophy.

### 19.1 Supported initial categories

Potentially safe, explicitly mapped diagnostic classes include:

- missing argument at a known construction site;
- incomplete exhaustive switch after an authorised enum change;
- missing generated protocol witness;
- stale renamed enum case within the plan’s target set;
- missing import for a generated declaration;
- generated fixture drift.

### 19.2 Loop contract

```text
Build once
→ parse only stable, allowlisted diagnostic IDs
→ bind each diagnostic to exact source and symbol identity
→ apply only recipe-declared repair operations in shadow
→ rebuild
→ stop when clean, unchanged, unrecognised or over iteration budget
```

The repair engine must never react to arbitrary compiler prose with guessed edits.

### 19.3 Relationship to compiler evidence

The current compiler-evidence manifest already binds invocations, diagnostics and sources by SHA-256 and requires explicit stable diagnostic-ID mappings. That is the correct trust model for repair adapters as well.

---

## 20. Verification and acceptance strategy

### 20.1 Reuse the existing release-gate culture

The repository already records:

- registry integrity;
- generated-document equality;
- automatic-fix admission;
- plugin consumer behaviour;
- performance gates;
- pinned Northstar acceptance;
- false-positive adjudication;
- source and evidence hashes.

Transformation recipes should receive equivalent acceptance documents.

### 20.2 Required test families for every recipe

- valid positive plans;
- unsupported-shape abstentions;
- protected-boundary handling;
- shuffled-input deterministic equality;
- duplicate/ambiguous identity rejection;
- stale source and stale evidence rejection;
- tampered intent/plan/blob rejection;
- symlink and path escape rejection;
- generated and macro boundary handling;
- conditional-compilation handling;
- declared-diff enforcement;
- idempotence;
- interrupted-publication recovery;
- machine-readable schema compatibility;
- human and agent report bounds.

### 20.3 Recipe promotion gates

A recipe or subcase may become `automatic` only after:

1. its semantic choices are completely represented by intent;
2. independent validation exists for its key invariant;
3. deterministic output is proven under input-order variation;
4. idempotence is proven;
5. negative and ambiguity fixtures abstain correctly;
6. no undeclared change can escape the operation set;
7. performance remains within budget;
8. representative real-code plans have been manually adjudicated;
9. no false automatic operation is found in the acceptance set.

### 20.4 Northstar acceptance

Follow the current quarantine discipline:

- use a pinned commit exported to a disposable directory;
- never inspect or mutate the active Northstar working tree solely for SwiftAssist acceptance;
- run at reduced priority with the existing workload guards;
- sign the plan, binary, recipe registry and verifier hashes;
- retain review decisions and false-operation fixtures.

Transformation acceptance should begin read-only. Application tests can use neutral or purpose-built repository fixtures until a specifically authorised disposable Northstar branch/snapshot is available.

### 20.5 Verification classes

**Equivalent campaigns** require unchanged declaration/API/diagnostic surfaces where applicable.

**Additive campaigns** require exact declared additions and no undeclared removal or signature drift.

**Migration campaigns** require old-version fixtures, successful transition, round trips and explicit failure behaviour.

**Managed generation** requires regeneration equality and zero drift.

---

## 21. Benchmarking Codex and other agents

### 21.1 Paired benchmark design

For each representative task:

1. start from identical clean or captured dirty snapshots;
2. use the same agent model, reasoning setting and task specification;
3. perform one run without transformation assistance;
4. perform one run using SwiftAssist inspect/transform;
5. retain command events, reports and final diffs;
6. review the result blind to the method where practical.

### 21.2 Representative benchmark tasks

1. Locate the full impact of adding a property.
2. Add an enum case and update all declared projections.
3. Update a protocol and its test doubles.
4. Generate a test double for an async protocol.
5. Add an actor-backed repository slice.
6. Register a new dependency implementation.
7. Add a model field across persistence/export projections.
8. Expose a domain command through App Intents.
9. Recompose an over-decomposed source family.
10. Apply one shared-core API change to two disposable app repositories.

### 21.3 Metrics

- uncached input tokens;
- cached input tokens;
- output tokens;
- reasoning tokens where reported;
- agent turns;
- shell/tool calls;
- source bytes returned to the agent;
- files opened;
- compile attempts;
- deterministic repair iterations;
- elapsed validation time;
- accepted changed lines/bytes;
- review corrections;
- defects discovered later;
- file/type/protocol growth;
- clean-build regression.

### 21.4 Success thresholds for the first release

Proposed initial gates:

- at least 30% lower agent-visible bytes for impact-heavy inspection tasks;
- at least 50% lower total model usage on supported propagation-heavy fixtures;
- at least 25% lower total usage on the managed test-double benchmark;
- deterministic identical plans for identical inputs;
- zero undeclared mutations;
- zero false automatic operations in the accepted fixture set;
- at least 50% fewer compile-repair turns on supported repair classes;
- no systematic increase in source fragmentation or public abstraction count;
- no regression in review defect rate.

A recipe that agents routinely rewrite should be redesigned, demoted to one-shot scaffolding, or removed.

---

## 22. Delivery roadmap

### Phase 0 — Align documentation and boundaries

- replace stale `AGENTS.md` content;
- correct repository/package naming instructions without performing the public rebrand yet;
- document the strict separation between findings, fixes and transformations;
- add a short architecture decision record for the Transformation Engine;
- ensure rule/command metadata is not hand-copied into agent instructions.

### Phase 1 — Extract the generic campaign substrate

- extract shadow workspace, command runner, operation validation, proof checks, transaction and recovery behind generic internal types;
- adapt recomposition without changing its public behaviour or schemas;
- retain all current recomposition tests;
- add generic campaign tests.

**Outcome:** proven mutation infrastructure exists independently of source-family logic.

### Phase 2 — Build the immutable workspace snapshot

- extract shared discovery and parsing from `Analyzer` and `RecompositionEngine`;
- build evidence-labelled source/document indexes;
- expose target, role and capability status;
- preserve parse-once behaviour.

**Outcome:** analysis and transformation consume one consistent repository view.

### Phase 3 — Ship read-only inspection and impact

- add `strictswift inspect`;
- add compact agent schemas and byte budgets;
- expose conservative completeness honestly;
- benchmark repository-context savings.

**Outcome:** immediate agent value before new source generation.

### Phase 4 — Add the recipe and intent framework

- implement descriptor/registry/fingerprint;
- add generated recipe documentation;
- add intent validation and decision requests;
- add content-addressed plan bundles;
- add `strictswift transform plan/explain/apply/verify/recover`;
- initially register recomposition only.

**Outcome:** stable generic product surface.

### Phase 5 — First managed recipe

- implement bounded `derive-test-double@1`;
- generate into test-only managed source;
- add drift verification;
- run recipe adjudication and token benchmarks.

### Phase 6 — First semantic propagation recipes

- implement review-only `add-enum-case@1`;
- implement review-only `add-stored-property@1` for exact supported shapes;
- add explicit representation registry;
- add narrow compiler-guided repairs.

### Phase 7 — Architecture and Apple recipe packs

- actor-backed service/repository;
- dependency registration;
- state machines;
- mapping families;
- App Intent/AppEntity families;
- project/resource registration through authoritative adapters.

### Phase 8 — SwiftAssist public rebrand

Perform the compatibility-managed rename once:

- the inspection and transformation capabilities justify the broader name;
- the command and schema surfaces are stable;
- compatibility wrappers are tested;
- documentation and editor integrations can move together.

### Phase 9 — Suite and coordination features

- multi-repository plans;
- shared-core migrations;
- opportunity mining;
- parallel-agent overlap detection;
- team recipe registries and signed policy packs.

---

## 23. Recommended pull-request sequence

To keep changes reviewable, an initial implementation could be divided as follows:

1. **Documentation alignment:** current `AGENTS.md`, naming notes and architecture decision.
2. **Campaign primitives:** generic operations, checks, proof records and transaction adapter with no behaviour change.
3. **Shadow/verification extraction:** recomposition migrated onto common services.
4. **Workspace snapshot:** shared discovery, parsing, topology and fingerprints.
5. **Inspect MVP:** symbol and impact agent reports.
6. **Recipe registry:** descriptors, docs and schemas, with recomposition registered.
7. **Transform CLI:** plan/explain/apply/recover using the generic engine.
8. **Managed-content store:** blob plans, generated ownership and drift.
9. **Test-double recipe:** first non-recomposition recipe.
10. **Propagation fixtures:** enum/property recipes remain review-only.
11. **Agent benchmark harness:** paired tasks and proof metrics.

Each PR should preserve a green baseline and avoid mixing public rebranding with campaign refactoring.

---

## 24. Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| The tool becomes a second programming language | Keep intent declarative, typed and non-Turing-complete |
| A flawed recipe multiplies poor architecture | Versioning, review-first admission, minimality budgets and representative adjudication |
| Generation accelerates over-decomposition | Abstraction-before-generation, file/type/protocol budgets, recomposition and fragmentation checks |
| Syntax references are mistaken for complete semantic identity | Evidence-labelled completeness and mandatory abstention when a recipe needs semantic/index proof |
| `fix` safety is weakened | Preserve separate command, policy, models and final write gate |
| Two mutation engines diverge | Extract one campaign runtime from recomposition |
| Full plans consume agent context | Store blobs and full plans on disk; emit bounded summaries |
| Generated tests simply mirror generated implementation | Independent contracts, negative fixtures and product-authored acceptance tests |
| Generated source bloats builds and navigation | Runtime abstraction preference, managed-root policy and build/source-size budgets |
| Configuration becomes unstable during v2 | Separate versioned transformation policy and intent files until the v3 rebrand |
| Public rebrand breaks consumers | Wrapper executable, dual config discovery, legacy schema readers and staged module rename |
| Build plugins unexpectedly rewrite source | Explicitly prohibit mutation; plugins verify only |
| LSP applies dangerous multi-file changes | Preview plans first; explicit apply command and saved proof |
| Compiler repair loops become unbounded | Stable diagnostic allowlist, exact source binding and hard iteration limits |
| Project-file edits corrupt Xcode projects | Structured authoritative adapter only; never textual `.pbxproj` editing |
| Token optimisation harms code quality | Measure review findings, defects, architecture growth and build impact alongside usage |
| Recipe catalogue becomes unmanageable | Small composable primitives, layered packs, generated documentation and retirement policy |

---

## 25. Strategic product potential

The broader SwiftAssist product would occupy a distinct category between:

- linters and static analysers;
- formatters and fix-it tools;
- code generators;
- refactoring engines;
- general AI coding agents.

Its differentiation would be the combination of:

- evidence-tiered Swift analysis;
- compact repository intelligence for agents;
- versioned deterministic recipes;
- hash-bound plans and evidence;
- shadow verification;
- explicit semantic decision boundaries;
- atomic publication and recovery;
- concurrency and Apple-platform awareness;
- measurable agent-token economics.

Northstar is an unusually good proving ground because it contains:

- a large modern Swift codebase;
- recurring domain and infrastructure patterns;
- Apple platform integrations;
- a strong need for consistency across future applications;
- an agent-heavy development process;
- direct experience of over-decomposition and recomposition.

The same recipes that reduce usage in Northstar Tasks could later make Northstar Notes, Project and other products cheaper to build while preserving common standards.

A future commercial structure could include:

- an open core for analysis, inspection and the recipe SDK;
- professional Apple and architecture recipe packs;
- team policy and signed recipe registries;
- cross-repository migration orchestration;
- organisation-level quality and usage dashboards.

That commercial shape should follow proven product value rather than drive the initial architecture.

---

## 26. Final recommendation

Proceed with the idea, but define it as a **repository intelligence and deterministic transformation expansion of StrictSwift**, not as a shorthand language or standalone generator.

The repository already contains the two hardest foundations:

1. an evidence model that knows when to abstain;
2. a verified, transactional multi-file campaign in recomposition.

The next step is not to generate an actor repository immediately. It is to turn those foundations into reusable product architecture:

```text
Shared immutable workspace
        ↓
Compact impact intelligence
        ↓
Versioned recipe registry
        ↓
Typed decisions and content-addressed plans
        ↓
One extracted campaign runtime
        ↓
Narrow recipes promoted through evidence and acceptance
```

The long-term product promise becomes:

> **SwiftAssist helps an AI agent understand a Swift codebase with less context, express a software decision once, and delegate every mechanically provable consequence to a deterministic, verified local tool.**

Or, more simply:

```text
The agent decides.
SwiftAssist plans and executes.
StrictSwift’s evidence model proves what the tool was entitled to do.
```

That is a credible evolution of the code that exists today, and it provides a coherent reason for the later SwiftAssist rebrand.

---

## Appendix A — Illustrative Northstar flow

### A.1 Inspect

```bash
strictswift inspect impact \
  --operation add-stored-property \
  --symbol NorthstarDomain.Task \
  --format agent
```

Possible summary:

```text
Canonical declaration: Sources/Domain/Task.swift
Target: NorthstarDomain
Topology: authoritative

Registered projections: 5
Syntactic construction-site candidates: 31
Compiler-resolved construction sites: unavailable
Behavioural consumers: 2
Direct tests: 14

Decisions required:
- migration value
- AppEntity exposure
- search projection
- four explicit construction-site values
```

### A.2 Supply intent

```yaml
schema: 1
format: strictswift-transformation-intent
id: task-environment
recipe: add-stored-property@1

target:
  module: NorthstarDomain
  symbol: Task

property:
  name: environmentConstraint
  type: EnvironmentConstraint?
  default: nil

migration:
  existingValue: nil

representationFamily: task
projections:
  persistence: include
  cloudKit: include
  cove: include
  appEntity: exclude
  search: exclude

behaviour:
  absenceMeans: unrestricted
```

### A.3 Plan

```bash
strictswift transform plan .strictswift/intents/task-environment.yml \
  --output .strictswift/runs/task-environment/plan.json \
  --format agent
```

Agent-visible output:

```text
Plan: ready-review
Recipe: add-stored-property@1
Files affected: 12
Operations: 12 replace, 0 create, 0 delete
Construction sites repaired by declared default: 27
Explicit construction-site decisions: 4
Manual extension points: 2
Architecture budgets: passed
Full plan: .strictswift/runs/task-environment/plan.json
```

### A.4 Apply

```bash
strictswift transform apply \
  .strictswift/runs/task-environment/plan.json \
  --approve task-environment-behaviour \
  --proof-output .strictswift/runs/task-environment/proof.json
```

### A.5 Result

```text
Applied 12 operations atomically.

Parse: passed
Build: passed
Relevant tests: 22 passed
StrictSwift deterministic gates: passed
Declared API delta: passed
Declared diff: passed
Idempotence: passed

Manual implementation points:
- TaskAvailabilityEvaluator.environmentDecision(for:)
- TaskEditorModel.environmentSelection
```

The agent now spends its tokens on those two behaviours rather than the repetitive propagation surface.

---

## Appendix B — Suggested machine-readable formats

### B.1 Recipe registry report

```json
{
  "schemaVersion": 1,
  "format": "strictswift-transformation-registry",
  "fingerprint": "…",
  "recipes": [
    {
      "id": "derive-test-double",
      "version": 1,
      "class": "managed-generation",
      "defaultAssessment": "review",
      "requiredPlanningCapabilities": ["syntax"],
      "supportedOwnership": ["managed"]
    }
  ]
}
```

### B.2 Compact plan summary

```json
{
  "schemaVersion": 1,
  "format": "agent-transformation-plan",
  "planId": "…",
  "recipe": "derive-test-double@1",
  "status": "ready-review",
  "capabilities": ["syntax", "project-graph"],
  "summary": {
    "filesCreated": 1,
    "filesReplaced": 0,
    "filesDeleted": 0,
    "outputBytes": 8421,
    "agentVisibleBytes": 611
  },
  "approvalsRequired": ["generated-test-interface"],
  "manualExtensionPoints": [],
  "artefacts": {
    "plan": ".strictswift/runs/…/plan.json",
    "contentStore": ".strictswift/runs/…/blobs"
  }
}
```

### B.3 Proof summary

```json
{
  "schemaVersion": 1,
  "format": "agent-transformation-proof",
  "status": "passed",
  "recipe": "derive-test-double@1",
  "checks": {
    "planBindings": "passed",
    "shadowWorkspace": "passed",
    "syntax": "passed",
    "build": "passed",
    "tests": "passed",
    "strictSwift": "passed",
    "declaredDiff": "passed",
    "idempotence": "passed",
    "publication": "passed"
  },
  "appliedOperations": 1,
  "proof": ".strictswift/runs/…/proof.json"
}
```

---

## Appendix C — Repository sources used to ground this proposal

The proposal was based on the current public implementations and documentation in:

- `Package.swift`
- `README.md`
- `AGENTS.md`
- `.github/copilot-instructions.md`
- `.strictswift.yml`
- `Sources/StrictSwiftCLI/StrictSwiftCLI.swift`
- `Sources/StrictSwiftCLI/Commands/FixCommand.swift`
- `Sources/StrictSwiftCLI/Commands/RecomposeCommand.swift`
- `Sources/StrictSwiftCLI/Commands/RulesCommand.swift`
- `Sources/StrictSwiftCore/Analyzer.swift`
- `Sources/StrictSwiftCore/AST/SourceFile.swift`
- `Sources/StrictSwiftCore/AST/ReferenceCollector.swift`
- `Sources/StrictSwiftCore/Infrastructure/GlobalReferenceGraph.swift`
- `Sources/StrictSwiftCore/Infrastructure/CompilerEvidence.swift`
- `Sources/StrictSwiftCore/Infrastructure/ProjectEvidence.swift`
- `Sources/StrictSwiftCore/Rules/Rule.swift`
- `Sources/StrictSwiftCore/Rules/RuleDescriptor.swift`
- `Sources/StrictSwiftCore/Rules/RuleEngine.swift`
- `Sources/StrictSwiftCore/Rules/Fix.swift`
- `Sources/StrictSwiftCore/Rules/Violation.swift`
- `Sources/StrictSwiftCore/Infrastructure/FixApplier.swift`
- `Sources/StrictSwiftCore/Reporting/AgentReporter.swift`
- `Sources/StrictSwiftCore/Cohesion/RecompositionConfiguration.swift`
- `Sources/StrictSwiftCore/Cohesion/RecompositionModels.swift`
- `Sources/StrictSwiftCore/Cohesion/RecompositionPlanner.swift`
- `Sources/StrictSwiftCore/Cohesion/RecompositionTransaction.swift`
- `Sources/StrictSwiftCore/Cohesion/RecompositionVerification.swift`
- `Sources/StrictSwiftCore/Cohesion/SourceDocumentInventory.swift`
- `Documentation/Recomposition.md`
- `Documentation/AppleDeterministicSurfaceCensus.md`
- `Plugins/StrictSwiftPlugin/StrictSwiftPlugin.swift`
- `Sources/StrictSwiftLSP/LSPServer.swift`
- `Tests/StrictSwiftTests/CohesionTests/RecompositionTests.swift`
- `Acceptance/Release-Gates.md`
- `Acceptance/Apple-Expansion-Gates.md`
- `Acceptance/Northstar-Adjudication.md`
