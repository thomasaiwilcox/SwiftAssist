# SwiftAssist Ownership and Memory Engineering

Repository-grounded proposal for evidence-guided ownership, lifetime,
allocation, and compiled-memory optimisation

- Status: accepted and implemented product and architecture proposal
- Proposal version: 0.1
- Date: 3 August 2026
- Implementation date: 4 August 2026
- Product: SwiftAssist 3 and later
- Repository: `thomasaiwilcox/SwiftAssist`
- Current repository baseline: `2cf0ed5767689d3e593fd28646ca99242be327a6`
- Current baseline description: `fix(core): harden SwiftAssist correctness guarantees`
- Input-draft baseline: `5909400c98a8b3aacbfa7cbe90eedfa654c9db7b`
- Input-draft baseline description: `Merge pull request #3 from thomasaiwilcox/agent/recipe-opportunity-governance`
- Product version at current baseline: `3.0.0`
- Swift package contract at current baseline: Swift tools 6.0, macOS 15+
- Recommended capability name: Ownership and Memory Engineering
- Recommended public language: ownership-aware Swift; evidence-guided memory engineering
- Initial proving environment: SwiftAssist itself
- Later proving environment: an explicitly authorised, pinned Northstar pilot

---

## Implementation status

The SwiftAssist proving implementation is complete in the repository working
tree. It includes the immutable ownership-memory snapshot, compiler-ownership
and runtime-memory evidence contracts, memory policy and review, CLI inspection,
the hardened rule portfolio, governed applying recipes, typed read-only
admission milestones, SA-MEM-01 through SA-MEM-20, the upgraded applying
SA-SCENARIO-10, dogfood performance coverage, tests, and generated references.

Advanced ownership, `Span`, `InlineArray`, custom COW, buffer-reuse,
autorelease, and unsafe-memory transformations remain deliberately read-only
milestones until their recipe-specific semantic and measurement proofs are
admitted. That is the implemented safety boundary described by this proposal,
not unfinished generic mutation authority.

The current operational contract is documented in:

- [OwnershipMemory.md](Documentation/OwnershipMemory.md);
- [CompilerOwnershipEvidence.md](Documentation/CompilerOwnershipEvidence.md);
- [RuntimeMemoryEvidence.md](Documentation/RuntimeMemoryEvidence.md); and
- [MemoryPolicy.md](Documentation/MemoryPolicy.md).

---

## 1. Executive decision

SwiftAssist should add a first-class Ownership and Memory Engineering
capability.

The capability should not claim that Swift becomes Rust, that ARC disappears,
or that SwiftAssist supplies a second borrow checker. It should make the most
useful ownership-engineering properties available as one governed SwiftAssist
workflow:

- ownership relationships are inspectable rather than implicit;
- unique resources can be modelled with noncopyable values where supported;
- APIs can declare borrowing and consuming conventions;
- lifetime-bounded views can replace unsafe pointer-plus-count boundaries where
  the exact toolchain supports them;
- unsafe memory can be confined to declared and reviewed boundaries;
- compiler-surviving copies, ARC operations, boxes, contexts, and allocation
  sites can be inspected for an exact build;
- runtime memory can be measured in repeatable, identity-bound scenarios;
- ownership and memory regressions can be challenged before publication; and
- recurring, proven improvements can enter the existing governed recipe
  admission path.

SwiftAssist already owns the institutional substrate needed to do this:
evidence-tiered rules, immutable workspace snapshots, bounded repository
intelligence, read-only change review, executable scenarios, content-addressed
plans, disposable verification workspaces, atomic publication, and signed
recipe governance. Ownership and memory engineering should extend those seams.
It must not create a second analyzer, a second review engine, or another source
write path.

The recommended model is:

```text
exact WorkspaceSnapshot
    │
    ├── syntax and structural identity
    ├── semantic/index identity when supplied
    ├── declared lifecycle and memory policy
    │
    ▼
immutable OwnershipMemorySnapshot
    │
    ├── ownership and retention paths
    ├── task/resource/cache lifecycle contracts
    ├── alias and copy-flow leads
    └── unsafe-boundary inventory
    │
    ├──────────────┐
    ▼              ▼
compiler-ownership evidence       runtime-memory evidence
    │                              │
    ├── ownership conventions      ├── allocation samples
    ├── copy/destroy sites         ├── peak-footprint samples
    ├── ARC sites                  ├── retained-root observations
    ├── boxes and contexts         ├── pressure/termination outcomes
    └── lowered allocations        └── scenario-specific lifetimes
    │                              │
    └──────────────┬───────────────┘
                   ▼
          read-only memory review
                   │
                   ▼
       governed transform plan/apply
```

The central thesis is:

> The engineer or agent should make each ownership and lifecycle decision
> once. SwiftAssist should expose its mechanical consequences, verify the exact
> compiled result, measure important runtime scenarios, and prevent the
> repository from silently drifting back toward avoidable ARC traffic, hidden
> copies, unbounded retention, or unsafe lifetime assumptions.

### 1.1 Executive decisions

1. **Replace the authority model of the legacy ownership graph.** Preserve its
   syntax collection and visualisation value temporarily, but do not promote
   its leak, use-after-free, retain-cycle, or exclusive-access APIs into the new
   capability.
2. **Build from `WorkspaceSnapshot`.** The new ownership snapshot is an
   immutable, identity-bound projection of the current shared workspace, not a
   parallel source-discovery or parsing system.
3. **Add sibling evidence capabilities.** `compiler-ownership` and
   `runtime-memory` have different producers, completeness, and comparability
   contracts from the existing `compiler` diagnostic capability.
4. **Keep source hypotheses, compiled facts, and runtime observations
   separate.** A syntax pattern must never be reported as a measured
   allocation, a surviving ARC operation, or a proven runtime leak.
5. **Make optimisation findings advisory by default.** Exact compiler
   diagnostics, exact project configuration, explicit memory policy, and fully
   comparable declared regression budgets are the only early gating paths.
6. **Do not add blanket ownership fixes.** `[weak self]`, strong capture,
   `borrowing`, `consuming`, `~Copyable`, class/value conversion, custom CoW,
   `Span`, `InlineArray`, caching, and unsafe buffers remain design choices.
7. **Evolve both existing evidence milestones.** SA-SCENARIO-10 owns task
   lifecycle decisions; SA-SCENARIO-19 owns measured hot-path decisions. The
   new capability should strengthen them before admitting applying recipes.
8. **Keep mutation behind `swiftassist transform apply`.** Analysis,
   inspection, evidence validation, review, LSP, and the SwiftPM plugin remain
   read-only with respect to consumer source.
9. **Require recipe-specific verification.** Compilation does not prove lower
   memory use, and a lower compiler-operation count does not prove a better
   product outcome.
10. **Dogfood first.** SwiftAssist's current `OwnershipGraph` and
    `OwnershipAnalyzer` provide realistic graph construction, actor crossing,
    indexing, and lifecycle cases.
11. **Preserve the package's Swift 6.0 source contract where practical.**
    Ownership features implemented in Swift 6.2 must be capability-gated by the
    consumer toolchain and never be emitted into unsupported targets.
12. **Do not market “Rust mode.”** The credible claim is that SwiftAssist makes
    Swift ownership, lifetime, unsafe boundaries, and compiled memory behaviour
    inspectable and governable.

---

## 2. Current repository truth

This proposal is grounded in current head
`2cf0ed5767689d3e593fd28646ca99242be327a6`, not only in the older baseline on
which the input draft was prepared.

### 2.1 Current product and module identity

The package is named `SwiftAssist`. Its primary executable and module are:

- `swiftassist`;
- `SwiftAssistCore`;
- `swiftassist-lsp`;
- `SwiftAssistPlugin`.

The source directories retain compatibility-era names:

```text
Sources/StrictSwiftCore/          # target/module SwiftAssistCore
Sources/StrictSwiftCLI/           # executable target swiftassist
Sources/StrictSwiftLSP/           # executable target SwiftAssistLSP
```

`StrictSwiftCore` is a separate compatibility target that publicly re-exports
`SwiftAssistCore`. The old executable, LSP, and plugin product names remain
available during migration. New proposal text, schemas, commands, and public
types should use SwiftAssist names; existing legacy formats remain readable
only where the current compatibility contract requires it.

### 2.2 Current generated registries

The current executable produces, and the checked-in generated documents match:

- 73 registered analysis rules;
- 20 registered transformation recipes; and
- 21 registered engineering scenarios.

These values were re-derived from:

```bash
swiftassist rules --format markdown
swiftassist transform recipes --format markdown
swiftassist scenarios list --format markdown
```

No implementation or proposal should hand-maintain those totals. Future
ownership-memory rules, recipes, and scenarios must flow through the same
registries and generated references.

### 2.3 Current architectural seams

The current repository has the following relevant boundaries:

- `Workspace` owns shared, path-confined source discovery, exact source hashes,
  one immutable parse, topology identity, a structural source index, and
  evidence-labelled capability status.
- `Infrastructure/SemanticAnalysis` owns optional SourceKit-backed semantic
  analysis, but an ordinary build-free `WorkspaceSnapshot` currently reports
  semantic and compiler-index capabilities as unavailable.
- `Infrastructure/CompilerEvidence.swift` owns strict schema-2 compiler
  diagnostic and resolved-call evidence.
- `Rules` owns the immutable rule registry and its evidence/provenance/fix
  contracts.
- `Review` owns read-only baseline/candidate inventory, independent health
  dimensions, policy checks, and bounded mutation challenge.
- `Verification` and `Cohesion` own reusable disposable-workspace, process,
  content-snapshot, and verification machinery.
- `Transformation` owns typed intents, schema-3 plans, content-addressed blobs,
  recipe-specific verification, idempotence, and atomic publication.
- `Opportunity` and `Trust` own immutable recipe-gap evidence, signed
  assessment, and registry authority.

The new capability should compose these boundaries. In particular, it should
not place a second repository parser under a new top-level memory subsystem.

### 2.4 Current rule state

The current rule registry already contains useful seeds. Important examples
include:

- memory: `weak-self-capture`, `weak-delegate`, `combine-retain-cycle`,
  `escaping-reference`, and `exclusive-access`;
- performance: `arc-churn`, `repeated-allocation`, `copy-on-write`,
  `large-value-type`, `protocol-existential`, `container-in-loop`,
  `regex-compilation-in-loop`, and `string-concatenation-loop`;
- lifecycle-adjacent safety/concurrency: `resource-leak`, `unowned-async`,
  `unowned-capture`, `fire-and-forget-task`, `unstructured-task`, and
  `task-detached`.

Several input-draft recommendations are already partially implemented at the
current head:

| Area | Current truth | Consequence for this proposal |
| --- | --- | --- |
| `weak-self-capture` | Reports a stored-by-self closure that strongly captures explicit `self`; its generated fix policy is `none` | Harden identity and lifecycle evidence; do not propose removal of a fix that no longer exists |
| `arc-churn` | Describes syntax-derived signals, requires an annotated hot path for aggregate signals by default, and excludes loop iterator expressions | Preserve it as a cheap lead and add a separate compiler-backed rule family |
| `exclusive-access` | The registered rule is deterministic only with compiler provenance | Retire the unrelated line-distance heuristic in `OwnershipGraph`; do not weaken the registered rule |
| `copy-on-write` | Reports value types mutating multiple CoW-backed collections, but remains property/method-count based | Replace the decision mechanism with alias-and-mutate flow; retain the current rule ID through migration |
| measured optimisation | SA-SCENARIO-19 already exists as a plan-only T3 evidence milestone | Extend it with runtime-memory evidence rather than inventing a parallel scenario |

Existing rules remain useful. They should be reclassified or strengthened
according to the evidence ladder below, not discarded wholesale.

### 2.5 Current ownership prototype

`Sources/StrictSwiftCore/Infrastructure/OwnershipGraph.swift` and
`OwnershipAnalyzer.swift` are an early lexical prototype.

They currently:

- create node identities from filenames and lexical scope components;
- infer reference/value behaviour partly from type spelling;
- use expression text and type text as reference targets;
- collect assignments, parameters, returns, captures, and escaping references;
- expose leak, use-after-free, retain-cycle, escaping-reference, and
  exclusive-access queries;
- store mutable graph state behind an actor;
- collect per-file arrays before insertion, but still cross the actor once per
  node and once per edge; and
- retain deprecated synchronous APIs implemented with `Task` plus a semaphore.

The prototype is not suitable as deterministic ownership authority:

- a weak edge is not proof of use-after-free;
- an incoming reference plus no outgoing references is not proof of a leak;
- expression text is not declaration or runtime-object identity;
- line distance is not exclusive-access overlap;
- a lexical cycle is not proof that a runtime root keeps the cycle alive;
- actor-backed storage does not justify the stale `NSLock` safety comment;
- graph statistics currently inherit the same unsupported leak/cycle semantics;
- repeated materialisation and filtering of every edge is avoidable; and
- the deprecated semaphore bridge can deadlock under an unsuitable executor
  context.

The current `OwnershipAnalyzer` already removed escaping references from its
issue stream because escaping is not a defect by itself. That correction should
become the model for the rest of the subsystem: preserve facts, remove
unsupported defect authority.

### 2.6 Current compiler evidence

Compiler evidence is schema 2 with the compatibility format identifier
`strictswift-compiler-evidence`. It is strict, path-confined, SHA-256-bound, and
rejects unknown keys. Its current facts are:

- `compiler-diagnostic`; and
- `resolved-call` for explicitly supported rule families.

It records exact diagnostic streams and source identities and can make a
registered compiler-provenance rule gateable only under declared complete
coverage. It does not model SIL ownership operations, copies, destroys, ARC
operations, boxes, closure contexts, or lowered allocation sites.

Those facts need a sibling manifest. Extending the existing diagnostic schema
would make unlike completeness contracts appear interchangeable and would tie
the stable diagnostic boundary to compiler-IR churn.

### 2.7 Current transformation and scenario boundary

The transformation registry already defines:

- `T0-equivalent`;
- `T1-explicit-policy`;
- `T2-constrained-synthesis`; and
- `T3-semantic-judgement`.

It also distinguishes `automatic`, `review`, `protected`, `blocked`, and
`decisions-required` plan assessment; source ownership mode; change contract;
architecture budgets; and recipe-specific verification.

Two registered read-only T3 recipes directly bound this proposal:

- `establish-task-ownership@1` / SA-SCENARIO-10 requires lifecycle owner,
  cancellation, result/error handling, inheritance, and detached intent;
- `optimize-measured-hot-path@1` / SA-SCENARIO-19 requires a workload,
  baseline, behavioural fixture, minimum improvement, and regression policy.

Both use `SemanticEvidenceMilestoneRecipe`: they can collect typed decisions,
but they emit no source operations and block after the packet is complete. This
is the correct initial authority posture.

### 2.8 Current performance gates

`Scripts/run-performance-gates.sh` already measures SwiftAssist's release
binary against large synthetic syntax and one-file incremental fixtures,
including elapsed time and maximum RSS. These are tool-overhead gates. They are
not runtime-memory evidence for transformed application code and must not be
presented as such.

### 2.9 Northstar boundary

This repository contains Northstar acceptance configurations and adjudication
material, not the Northstar product source. This proposal can define a pilot
contract but cannot claim exact Northstar symbols, ownership relationships, or
runtime budgets from the current workspace. A pilot requires a separately
authorised pinned checkout and its own recorded evidence.

---

## 3. Why the capability exists

Swift's default memory model is productive and safe for ordinary application
development:

- value types usually present value semantics;
- standard collections use copy-on-write;
- classes use automatic reference counting;
- the compiler removes many unnecessary copies, retains, and releases; and
- automatic destruction handles normal lifetimes.

The difficult costs and lifetime relationships are distributed across layers:

```text
source ownership intent
    ↓
generic specialisation and inlining
    ↓
ownership lowering and ARC optimisation
    ↓
object, box, and closure-context allocation
    ↓
framework bridging and autorelease behaviour
    ↓
runtime roots, retention, memory pressure, and termination
```

A syntax rule can identify a candidate but cannot establish what survived
optimisation. Compiler output can expose lowered operations but cannot prove
peak footprint or release after a user workflow. A profiler can show an
allocation or retained object but does not automatically bind it to source
identity, repository policy, tests, or a safe transformation boundary.

SwiftAssist can add value by joining those layers without conflating their
authority.

### 3.1 End-user value

Users do not experience ownership annotations or manifests. They experience:

- large data sets remaining responsive;
- long-running sessions not accumulating abandoned tasks, subscriptions, or
  view models;
- lower transient memory during import, sync, indexing, review, and filtering;
- fewer memory-pressure terminations and cold relaunches;
- extensions and widgets staying within tighter budgets;
- stable interaction while background work executes; and
- more performance headroom for future features.

### 3.2 Engineering value

The engineering product is a ratchet:

```text
problem observed
    ↓
source/compiler/runtime evidence bound
    ↓
ownership or memory decision documented
    ↓
change verified in a disposable workspace
    ↓
policy, scenario, rule, or recipe admitted
    ↓
future changes inherit the decision
```

Without that ratchet, people and agents repeatedly rediscover contradictory
local advice: add weak capture, remove it when work vanishes, materialise a
temporary array, optimise it later, store a task without a lifecycle, repair
one cycle, and reproduce it elsewhere.

---

## 4. What “more like Rust” means

The phrase is a design direction, not a product claim.

### 4.1 Desired properties

1. **Explicit transfer.** APIs can say when they consume values and forwarding
   chains can avoid defensive copies where ownership genuinely moves.
2. **Explicit borrowing.** APIs that inspect values need not take ownership;
   source intent can be compared with compiler behaviour.
3. **Unique resources.** Transactions, leases, handles, tokens, and one-shot
   operations can use noncopyable models where duplication is invalid.
4. **Bounded views.** Storage-backed views cannot outlive their owner and can
   replace pointer-plus-count conventions where the language supports it.
5. **Visible unsafe boundaries.** Raw pointers, unchecked access, manual
   allocation, and unsafe declarations remain scoped and reviewable.
6. **Fewer hidden costs.** CoW detach paths, copies, boxes, closure contexts,
   ARC sites, and runtime allocations become inspectable.
7. **Lifecycle completeness.** Stored tasks, subscriptions, observers,
   resources, caches, and callbacks have explicit ownership and terminal
   contracts.
8. **Measured optimisation.** A recommendation becomes a performance claim
   only after comparable compiler or runtime evidence supports it.

### 4.2 Explicit non-goals

SwiftAssist will not:

- replace ARC with deterministic stack ownership;
- turn every class into a value type;
- make every value noncopyable;
- eliminate heap allocation;
- infer product lifecycle from type names;
- prove a universal leak from a source graph;
- claim one SIL instruction maps one-to-one to a runtime event;
- prefer weak over strong references as a style rule;
- lower safe code into raw pointers merely because it may be faster;
- rewrite public ownership contracts without compatibility review;
- promise user-visible improvement from compilation alone; or
- provide language semantics Swift itself does not implement.

The correct public statement is:

> SwiftAssist makes Swift ownership more explicit, compiled ownership behaviour
> more observable, runtime memory behaviour more reproducible, and
> memory-changing transformations more governable.

---

## 5. Product principles and authority

### 5.1 Evidence before authority

Every ownership-memory finding must disclose:

- the observed fact;
- the layer that observed it;
- identity and coverage completeness;
- compiler and runtime corroboration, if any;
- whether it can gate;
- which explicit policy makes it gateable; and
- the evidence still missing.

### 5.2 Semantic decisions stay semantic

SwiftAssist may establish this bounded path:

```text
TaskImportViewModel
  └─ stores importTask
       └─ owns task closure context
            └─ strongly captures TaskImportViewModel
```

It may not invent the correct design:

- weak capture;
- intentional strong capture plus clearing;
- cancellation at a lifecycle point;
- task ownership by a coordinator;
- structured concurrency;
- a detached worker; or
- deliberate owner lifetime extension.

That decision belongs to explicit repository policy, supplied intent, or human
and agent design review.

### 5.3 Matched evidence for claims

- “Reduced compiler copy sites” requires matched compiler-ownership evidence.
- “Reduced peak memory” requires matched runtime-memory evidence.
- “Improved user experience” requires a user-relevant scenario and the metric
  that represents it.
- “Architecturally clearer” may be accepted without a performance claim, but
  the proof must state that performance is unestablished.

### 5.4 Safe Swift is the default

Prefer, in order:

1. removing avoidable work or improving the algorithm;
2. making ownership and lifetime explicit with safe language features;
3. reducing allocation through data flow and API design;
4. using safe standard-library lifetime-bounded abstractions;
5. isolating unsafe memory after measurement proves a need; and
6. keeping the simpler safe implementation when benefit is neutral.

### 5.5 No universal class/value or capture rule

SwiftAssist should report facts such as observed identity sharing, surviving
copies, CoW alias-and-mutate paths, exact cycle edges, or unique ownership within
a bounded scope. It should not report “classes are bad,” “structs are faster,”
or “weak self is safer.”

Weak capture can break a cycle or silently abandon required work. Strong
capture can be intentional or can complete a self-owned cycle. The decision is
the owner-owned lifecycle relationship, not the token sequence.

### 5.6 Compatibility is part of correctness

Ownership modifiers and noncopyable or nonescapable types can affect:

- function and method bodies;
- protocol and generic requirements;
- overload resolution;
- source compatibility;
- ABI calling convention;
- package consumers; and
- toolchain/deployment availability.

Public and package API consequences must be first-class review output.

---

## 6. Architecture

The capability should continue to use SwiftAssist's four planes.

### 6.1 Analysis plane

Responsibilities:

- cheap syntax ownership and allocation leads;
- semantic/index-backed identity where available;
- compiler ownership facts normalised into rule findings only after validation;
- strict-memory-safety and unsafe-boundary project checks;
- runtime regression findings only under explicit comparable budgets; and
- ordinary baselines, CI, SARIF, Xcode, and agent reporting.

Example finding:

```json
{
  "ruleId": "stored-task-retention-chain",
  "evidence": "advisory",
  "provenance": "semantic",
  "identityCompleteness": "exact-declarations",
  "lifecycleRootCompleteness": "partial",
  "compilerOwnershipEvidence": "unavailable",
  "runtimeMemoryEvidence": "unavailable",
  "gateable": false
}
```

### 6.2 Intelligence plane

Responsibilities:

- ownership-memory snapshots projected from `WorkspaceSnapshot`;
- retention paths;
- task, subscription, observer, resource, and cache lifecycle maps;
- alias, copy-flow, and CoW leads;
- unsafe-memory boundaries;
- compiler ownership summaries;
- runtime scenario summaries; and
- compact, byte-bounded agent packets with content-addressed overflow.

Proposed commands:

```bash
swiftassist inspect ownership TaskImportCoordinator --format agent
swiftassist inspect retention TaskImportCoordinator --format agent
swiftassist inspect copies TaskGraph --format agent
swiftassist inspect unsafe-boundaries --format agent

swiftassist inspect memory TaskAvailabilityEvaluator \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --runtime-memory-evidence .swiftassist/runtime-memory.json \
  --format agent
```

These are additions to the existing `inspect` family. They must use its current
workspace loading, symbol ambiguity errors, report budgets, and artifact writer.

### 6.3 Review plane

Responsibilities:

- ownership-edge changes;
- added or removed retention paths;
- task/resource/cache lifecycle changes;
- ownership API changes;
- unsafe-surface growth;
- matched compiler copy/ARC/box/allocation deltas;
- matched runtime-memory budgets; and
- stale, missing, partial, or incomparable evidence.

Proposed command:

```bash
swiftassist review memory \
  --base main \
  --policy .swiftassist/memory.yml \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --runtime-memory-evidence .swiftassist/runtime-memory.json \
  --output .swiftassist/reviews/import-memory \
  --format agent
```

`review memory` should reuse the current exact baseline/candidate snapshot,
path-confinement, dirty/untracked inventory, content identity, bounded report,
and active-checkout immutability contracts from `review change`.

### 6.4 Execution plane

Responsibilities:

- typed ownership-memory intents;
- content-addressed plans and canonical intent;
- explicit decisions and approvals;
- public/API compatibility checks;
- recipe-specific compiler and runtime comparison;
- disposable verification; and
- atomic publication and recovery.

No memory rule, inspection command, evidence producer, LSP action, plugin, or
review command gains source-write authority.

### 6.5 Workspace integration

Introduce an evidence overlay rather than teaching `WorkspaceLoader` to run
compilers or profilers:

```swift
public struct WorkspaceEvidenceOverlay: Sendable {
    public let semanticIdentity: SemanticIdentityStore?
    public let compilerIndex: CompilerIndexStore?
    public let compilerDiagnostics: CompilerEvidenceStore?
    public let compilerOwnership: CompilerOwnershipEvidenceStore?
    public let runtimeMemory: RuntimeMemoryEvidenceStore?
}
```

The exact final API may differ, but the invariants are normative:

- ordinary loading remains build-free and fast;
- evidence is validated before capability status becomes available;
- each provider binds to the exact source snapshot or affected sources;
- degraded or partial coverage remains visible;
- a provider does not grant mutation authority; and
- `WorkspaceSnapshot` remains immutable after construction.

---

## 7. Evidence model

Extend the current evidence ladder to five layers.

| Layer | Can establish | Cannot establish |
| --- | --- | --- |
| Syntax | Exact source constructs, ranges, and lexical structure in SHA-bound bytes | Semantic identity, actual escape, runtime retention, or compiled cost |
| Semantic/index | Declaration identity, type/call relationships, and references within declared coverage | Optimiser result, runtime frequency, peak memory, or product lifecycle |
| Compiler ownership | Lowered ownership conventions and normalised operation/allocation sites for an exact build | Universal runtime counts, retained roots, peak footprint, or user impact |
| Runtime memory | Measured behaviour for an exact build, fixture, environment, and scenario | Behaviour outside the scenario or a universal source-level proof |
| Governed proof | An authorised change satisfied its declared checks | Product correctness outside those checks |

### 7.1 Capabilities and provenance

Add capabilities:

```swift
case compilerOwnership = "compiler-ownership"
case runtimeMemory = "runtime-memory"
```

Add corresponding provenance only where a normal rule finding is emitted:

```swift
case compilerOwnership = "compiler-ownership"
case runtimeMemory = "runtime-memory"
```

The existing `.compiler` capability and provenance continue to mean the
schema-2 diagnostic/resolved-call contract. They must not silently broaden to
mean arbitrary compiler output.

Raw compiler/runtime observations may initially live only in inspection and
review documents. A fact becomes a `Violation` only after a registered rule
descriptor declares the new provenance and required capability.

### 7.2 Finding vocabulary

Use these terms precisely:

- **candidate:** source structure suggests a decision worth review;
- **possible retention path:** exact available edges form a path but runtime
  root or release coverage is incomplete;
- **compiled ownership fact:** the operation exists in an exact normalised
  compiler artifact;
- **observed retained object:** an object remained retained in one exact
  scenario;
- **matched regression:** comparable evidence exceeds an explicit policy;
- **leak observed in scenario:** permitted only when the runtime producer
  supplies that exact observation and limitations.

Do not emit “proven leak,” “use-after-free,” or equivalent universal language
from syntax or semantic graph topology alone.

### 7.3 Independent completeness dimensions

Do not collapse confidence into one score. Report independently:

- declaration identity;
- reference coverage;
- call-site coverage;
- control-flow coverage;
- lifecycle-root coverage;
- compiler function/site mapping coverage;
- optimisation-mode match;
- runtime scenario and fixture match;
- sample sufficiency and variance;
- toolchain/target comparability; and
- source freshness.

### 7.4 Gating matrix

| Observation | Default | Can gate when |
| --- | --- | --- |
| Syntax or semantic ownership candidate | Advisory | Never by itself |
| Exact unsafe construct/configuration fact | Deterministic fact | Explicit project policy declares the check |
| Compiler diagnostic | Existing compiler rule contract | Complete current compiler evidence covers it |
| Compiler ownership delta | Descriptive/advisory | Exact matched comparison and explicit scoped budget |
| Runtime memory delta | Descriptive/advisory | Exact matched scenario, sufficient samples, and explicit scoped budget |
| Missing required evidence | No inferred regression | Explicit repository policy requires that evidence for the changed scope |

---

## 8. Immutable ownership-memory snapshot

### 8.1 Model

Introduce an immutable projection that inherits the exact workspace identities:

```swift
public struct OwnershipMemorySnapshot: Sendable, Codable {
    public let sourceSnapshotSHA256: String
    public let topologySHA256: String
    public let nodes: [OwnershipNode]
    public let edges: [OwnershipEdge]
    public let lifecycleRoots: [LifecycleRoot]
    public let capabilities: [WorkspaceCapabilityStatus]
    public let limitations: [EvidenceLimitation]
}
```

The builder consumes an existing `WorkspaceSnapshot` and optional validated
evidence overlay. It does not rediscover files or parse source independently.

### 8.2 Identity

Identity must be typed rather than stored as an arbitrary string:

```text
syntax-structural identity
    source hash + containing declaration + syntax path + exact range

semantic declaration identity
    module + USR + source identity

compiler function/site identity
    invocation + compiler function + normalised site

runtime observation identity
    scenario + sample/run + producer allocation/type mapping
```

Use semantic USRs only when the semantic/index capability actually supplies
them. In build-free syntax mode, a content-bound structural identity is exact
for its syntax node but must not be described as declaration identity across
renames or compiler conditions.

Closures, local bindings, and allocation sites should be content-addressed by
their containing identity, syntax path, range, and source hash. Runtime objects
remain distinct identities linked to declarations or allocation sites through
explicit producer evidence.

### 8.3 Node kinds

Candidate node kinds:

- declaration and nominal type;
- stored property and local binding;
- closure context and allocation site;
- task and task group;
- actor;
- subscription/cancellable and observation token;
- cache and collection buffer;
- unsafe allocation, pointer, raw buffer, or unsafe declaration;
- `Span` or another lifetime-dependent view;
- unique resource and terminal operation;
- lifecycle root;
- compiler function/site; and
- runtime retained-object classification.

### 8.4 Edge kinds

Candidate edge kinds:

```text
strong-reference             weak-reference
unowned-reference            unowned-unsafe-reference
stores                       contained-by
captures-strongly            captures-weakly
captures-unowned             borrows
mutably-borrows              consumes
returns-owned                returns-borrowed
aliases                      mutates-after-alias
vends-lifetime-view          backed-by-storage
task-owned-by                task-cancelled-by
task-cleared-by              subscription-stored-by
subscription-cancelled-by    observer-registered-by
observer-removed-by          resource-created-by
resource-terminated-by       cache-retains
cache-evicts-by              unsafe-scope-contained-by
```

Every edge records source/destination identity, source location, provenance,
evidence tier, lifecycle scope, completeness, and supporting artifact
identities.

### 8.5 Lifecycle roots

Memory policy may declare roots such as application, scene, window, view,
coordinator, request, import session, actor, task group, singleton, cache, or
test fixture. SwiftAssist must not infer business lifecycle from suffixes such
as `ViewModel`, `Coordinator`, or `Manager`.

### 8.6 Retention-path output

`inspect retention` should return paths with honest authority:

```text
TaskImportViewModel
  └─ stores: importTask
       └─ owns: task closure context
            └─ captures-strongly: TaskImportViewModel

edge identity: exact within semantic coverage
cycle: exact within covered graph
runtime root: unknown
cancellation/clearing coverage: partial
assessment: possible self-owned task cycle
gateable: false
```

A runtime observation is appended as a separate layer. It does not turn the
static graph into a universal leak proof.

### 8.7 Data structures and performance

Use:

- adjacency indexes by source and target;
- indexes by edge kind;
- typed identity maps;
- batched deterministic construction;
- immutable storage after build;
- bounded lazy path queries;
- cycle/path algorithms retaining exact provenance; and
- stable ordering independent of task completion order.

Avoid:

- materialising all edges for each node query;
- one actor hop per node or edge;
- synchronous semaphore bridges to actor state;
- expression text as a primary key; and
- eager unbounded path enumeration.

### 8.8 Legacy migration

The legacy `OwnershipGraph` should pass through three stages:

1. **Quarantine:** label leak/use-after-free/exclusive-access results advisory
   compatibility output and stop exposing their counts as safety truth.
2. **Adapter:** allow visualisation/tests to consume an
   `OwnershipMemorySnapshot` adapter while callers migrate.
3. **Retirement:** remove the unsupported defect APIs and deprecated
   Task/semaphore insertion bridge in the next compatible major boundary.

The registered compiler-backed `exclusive-access` rule remains unaffected.

---

## 9. Ownership and lifecycle intelligence

### 9.1 Stored tasks

For each stored `Task` or task-like handle, report:

- exact available declaration identity;
- storage owner and declared lifecycle root;
- every covered creation site;
- closure captures;
- inherited actor, priority, and task-local context where evidence supports it;
- cancellation and clearing sites;
- result and error consumers;
- replacement/overlap policy;
- deinitialisation behaviour; and
- whether detached execution is explicit.

Cancellation is not assumed to be mandatory. A missing declaration produces a
decision gap, not an invented lifecycle.

### 9.2 Closures

For escaping or stored closures, report:

- exact escape contract when semantic/compiler evidence is available;
- storage destination;
- explicit and implicit captures;
- broad captures that retain a larger graph;
- compiler context/box allocation facts;
- repeated creation in a declared hot path; and
- candidate narrower captures without claiming semantic equivalence.

### 9.3 Combine and observation

For subscriptions and observations, report:

- publisher/source identity;
- callback capture path;
- cancellable/token storage owner;
- cancellation/removal lifecycle;
- owner-to-callback cycle paths;
- repeated registration or replacement paths; and
- framework ownership limitations.

The current `combine-retain-cycle` syntax rule remains a cheap lead until this
relationship is available.

### 9.4 Unique resources

Candidate resources include transactions, file handles, leases, lock tokens,
database cursors, sessions, temporary mappings, and one-shot builders.

For a declared resource, report:

- whether duplication is permitted by policy;
- terminal operations;
- destruction fallback;
- transfer and storage sites;
- paths lacking a terminal outcome; and
- compatibility consequences of adopting `~Copyable`.

SwiftAssist must not classify a type as uniquely owned from its name alone.

### 9.5 Caches and retained capacity

For each declared cache, report:

- owner and lifecycle;
- key/value identity;
- retention semantics where known;
- count/cost bounds;
- eviction and memory-pressure behaviour;
- clear/reset lifecycle;
- exceptional retained-capacity policy; and
- runtime retained bytes when comparable evidence exists.

A cache without visible source bounds is not deterministically unbounded if an
external policy may exist. It is an advisory declaration gap unless repository
policy says otherwise.

### 9.6 Transient lifetime extension

Identify exact leads caused by escaping closures, stored tasks, `defer`,
collection aggregation, long lexical scope, autorelease behaviour, cache
insertion, async suspension, or diagnostics closures. Recommend narrowing only
when the source relationship is exact and the required product lifetime stays
explicit.

---

## 10. Compiler ownership evidence

### 10.1 Rationale and boundary

Source syntax is not the optimised program. The compiler may eliminate or
introduce ownership operations through inlining, specialisation, abstraction,
bridging, closure lowering, and ARC optimisation.

Add a sibling schema:

```text
schema: 1
format: swiftassist-compiler-ownership-evidence
```

The new schema must not replace or silently upgrade the current schema-2
`strictswift-compiler-evidence` diagnostic manifest. The two may share strict
path/hash utilities but have independent fact and completeness contracts.

### 10.2 Producer model

Ordinary analysis remains build-free. A producer captures exact compiler
artifacts and emits a bounded normalised manifest. SwiftAssist may ship a
reference adapter, but `evidence generate-compiler-ownership` should initially
normalise already captured artifacts rather than silently compile the project,
matching the current `generate-compiler` trust boundary.

Required invocation identity:

- invocation ID;
- compiler version and toolchain identity;
- target triple and deployment target;
- optimisation mode;
- whole-module/incremental mode;
- module name;
- exact argument-vector hash;
- source hashes;
- imported-module/build identity where available;
- raw compiler artifact hash;
- producer and normalisation version; and
- complete/partial outcome.

### 10.3 Normalised fact kinds

Candidate facts:

```text
function-ownership-convention
copy-operation
destroy-operation
retain-operation
release-operation
borrow-scope
consume-transfer
heap-object-allocation-site
stack-allocation-site
box-allocation-site
closure-context-allocation-site
existential-box-site
uniqueness-check-site
buffer-materialisation-site
unsafe-memory-operation
```

Each fact binds invocation, module/function identity, declaration USR where
available, normalised site identity, reliable source location, inlining or
specialisation context when available, completeness, and mapping limitations.

### 10.4 Sites before totals

Prefer stable normalised site identities and categories over simplistic
instruction totals. Counts can change because of compiler version, target,
inlining, specialisation, debug information, deployment target, or build mode.

Totals may gate only when policy requires them and the comparison uses:

- the same toolchain and normalisation version;
- the same target/deployment and build mode;
- equivalent compiler arguments;
- the same source/function scope; and
- a stable logical mapping.

Otherwise counts remain descriptive.

### 10.5 Raw IR is not the public contract

The producer may consume SIL or another compiler artifact. SwiftAssist ingests
only strict normalised facts. The compact manifest contains neither raw source
nor raw IR; it retains their SHA-256 identities for audit. Complete raw
artifacts live in content-addressed storage outside the agent packet.

### 10.6 Comparison outcomes

Comparison outcomes are:

- `satisfied`;
- `violated`;
- `unassessable`; or
- `not-required`.

An incompatible pair produces a specific `unassessable` reason, for example:

```text
compiler-ownership-toolchain-mismatch
compiler-ownership-optimisation-mode-mismatch
compiler-ownership-function-mapping-incomplete
```

It never silently compares unlike builds.

### 10.7 Schema security

Reuse current evidence hardening:

- strict decoding and unknown-key rejection;
- bounded strings and collections;
- normalized project-relative paths;
- path confinement and symlink rejection;
- exact SHA-256 validation;
- no diagnostic-message rule routing;
- unique invocation/site identities;
- partial coverage remains partial; and
- affected stale sources reject the applicable scope according to the schema.

---

## 11. Runtime memory evidence

### 11.1 Rationale

Compiler evidence cannot establish execution frequency, allocator behaviour,
autorelease accumulation, retained roots after a workflow, peak footprint,
memory-pressure outcomes, or process termination. Runtime evidence is therefore
a separate capability.

### 11.2 Producer boundary

SwiftAssist should initially validate and compare external observations rather
than become a profiler. Producers may include:

- repeatable package or application benchmarks;
- signposted integration scenarios;
- XCTest/XCPerformance or application test plans;
- Instruments exports;
- memory-graph/leak investigations; or
- application-supplied metric exporters.

The producer owns collection. SwiftAssist owns schema validation, identity,
comparability, policy application, reporting, and proof binding.

### 11.3 Manifest

Introduce:

```text
schema: 1
format: swiftassist-runtime-memory-evidence
```

Required identity:

- scenario ID and version;
- source snapshot and build artifact SHA-256;
- transformation plan/proof identity when applicable;
- OS, architecture, and device class;
- exact build configuration;
- launch, cache, and thermal/power state when relevant;
- fixture identity;
- warm-up and measured-iteration policy;
- profiler/producer version;
- start/completion outcome;
- raw artifact hashes; and
- privacy-redaction declaration.

Candidate metrics:

- peak physical/resident footprint with exact producer definition;
- allocation count and allocated bytes;
- retained/persistent bytes at scenario end;
- high-water marks within named signpost intervals;
- classified closure/context/box counts where supported;
- observed retained-root or leak records;
- memory warning or pressure events;
- background completion and process termination; and
- latency/CPU metrics needed to expose memory trade-offs.

### 11.4 Samples, variance, and budgets

The manifest retains raw samples. Policy declares:

- minimum sample and warm-up counts;
- statistic used;
- absolute and relative tolerance;
- outlier policy;
- maximum accepted variance;
- required environment match; and
- whether the outcome can gate.

SwiftAssist must not invent a universal tolerance or infer one from a single
run. Debug, simulator, Rosetta-translated, or differently configured builds are
not acceptable evidence for a release/native/device claim unless that exact
environment is the declared product target.

### 11.5 Privacy and bounded output

Durable compact evidence must reject or redact:

- raw memory addresses unless irreversibly hashed for local correlation;
- object payloads and user data;
- unrestricted environment dumps;
- unbounded stack traces or symbol lists; and
- repository-external paths not needed for identity.

Complete permitted exports remain content-addressed artifacts. Agent output
uses the existing bounded report contract.

---

## 12. Modern Swift ownership features

SwiftAssist should treat modern ownership facilities as explicit engineering
tools rather than style preferences.

### 12.1 Toolchain contract

At the current repository baseline:

- the package declares Swift tools 6.0;
- the local development toolchain is Swift 6.3.3;
- `borrowing`/`consuming` and basic noncopyable types predate Swift 6.0;
- noncopyable generics are implemented for Swift 6.0; and
- nonescapable types, `Span`, `InlineArray`, standard-library span properties,
  and strict memory safety are implemented in Swift 6.2.

Source generation must use the selected consumer target's compiler and
deployment contract, not the tool running SwiftAssist. Analysis may recognise
new syntax without authorising its emission.

### 12.2 Borrowing and consuming

SwiftAssist should understand declarations such as:

```swift
func inspect(_ value: borrowing LargeValue)
func enqueue(_ value: consuming Job)
```

Questions for a candidate:

- Is the parameter only read?
- Is it stored or forwarded?
- Is this the final covered caller use?
- Does the compiled function still copy or retain?
- Is the API public, resilient, protocol-based, or ABI-sensitive?
- Do generic/existential boundaries limit optimisation?
- Does the modifier clarify ownership even when performance is neutral?
- Are explicit copies introduced at call sites or in the callee?

No automatic modifier insertion should be admitted initially. ABI effects for
stable libraries and exact noncopyable conventions must be reviewed.

### 12.3 Noncopyable types

Potential unique resources include transactions, leases, tokens, sessions,
handles, and one-shot builders. A repository declaration is required before a
type is treated as semantically unique:

```yaml
uniqueResources:
  - type: Persistence.WriteTransaction
    terminalOperations: [commit, rollback]
    destructionFallback: rollback
    transferable: true
```

Adopting `~Copyable` is T2 or T3 because it can affect storage, generic
constraints, collection use, protocols, ownership conventions, return/error
paths, tests, and public API.

### 12.4 Nonescapable types and lifetime dependencies

Discover candidates such as pointer-plus-count APIs, custom unmanaged slices,
temporary unsafe buffer views, or decoded record views. Report backing storage,
escape sites, consumers, compatibility, standard-library alternatives, and the
unsafe-surface delta.

### 12.5 Span

`Span` is appropriate for bounded contiguous parsing, decoding, scanning,
fixed-window algorithms, and safe wrappers around C interoperation. It is not a
replacement for an independently owned collection, a long-lived stored value,
or a clear ordinary collection abstraction without measured need.

A migration must verify nonescape, backing-storage lifetime, bounds semantics,
call-site compilation, unsafe-surface non-growth, and matched evidence whenever
performance is claimed.

### 12.6 InlineArray

`InlineArray` is appropriate when a small fixed count is a domain invariant and
inline storage improves a measured layout/allocation problem. It should not
replace every small `Array`. Count invariance, initialisation, generic/API
ergonomics, layout consequences, and toolchain support require review.

### 12.7 Strict memory safety

Integrate strict memory safety through project/compiler evidence:

- enabled target/configuration;
- exact feature mode and warning/error policy;
- unsafe declarations and expressions;
- accepted scoped boundaries;
- new unsafe uses;
- source/target coverage; and
- expired exceptions.

This can become an early deterministic project-policy family because the
compiler classifies the unsafe constructs. It must not be inferred from syntax
spelling alone when compiler coverage is required.

---

## 13. Repository memory policy

Introduce an optional strict document:

```text
.swiftassist/memory.yml
```

This remains separate from:

- schema-2 analysis configuration;
- `.swiftassist/review.yml` change-governance policy; and
- transformation policy/intent.

The memory policy owns lifecycle declarations, protected memory scopes,
unsafe-boundary exceptions, and explicit comparison budgets. It grants no
source mutation authority.

Example:

```yaml
schema: 1
format: swiftassist-memory-policy

strictMemorySafety:
  requiredTargets: [NorthstarCore, NorthstarPersistence]
  permittedUnsafeBoundaries:
    - id: sqlite-row-buffer
      symbol: Persistence.SQLiteRowBuffer
      rationale: Bounds-checked adapter around the SQLite C row API.
      approvedBy: architecture-review-221
      reviewAfter: 2027-02-01

hotPaths:
  - id: task-availability
    symbols: [Domain.TaskAvailabilityEvaluator.evaluate]
    requireCompilerOwnershipEvidenceOnChange: true
    compilerBudgets:
      maximumHeapAllocationSiteDelta: 0
      maximumBoxAllocationSiteDelta: 0
    runtimeScenarios: [northstar-availability-20000]

lifecycles:
  - owner: Features.Import.TaskImportViewModel
    member: importTask
    kind: stored-task
    cancellation: [cancelImport, deinit]
    clearing: [importFinished, importFailed]
    resultConsumer: importFinished

uniqueResources:
  - type: Persistence.WriteTransaction
    terminalOperations: [commit, rollback]
    destructionFallback: rollback

caches:
  - symbol: Search.SearchIndexCache
    maximumCostBytes: 67108864
    eviction: cost-and-memory-pressure

runtimeBudgets:
  - scenario: northstar-availability-20000
    minimumSamples: 7
    statistic: median
    maximumMedianPeakFootprintBytes: 220000000
    maximumRelativeMedianRegression: 0.05
```

### 13.1 Policy rules

- Strict decoding and unknown-key rejection are required.
- The exact policy SHA-256 is bound into review and proof documents.
- No lifecycle, unique-resource, cache bound, or threshold is inferred.
- Exceptions are scoped, justified, approved, dated, hash-bound, and unable to
  suppress unrelated findings.
- Expired exceptions are deterministic policy failures.
- Missing evidence gates only when the policy requires that evidence for the
  exact changed scope.

### 13.2 No aggregate memory score

Report retention paths, compiler copies, ARC sites, allocations, runtime peak,
retained bytes, unsafe surface, policy coverage, and evidence freshness as
independent dimensions. Do not produce a synthetic memory-quality score.

---

## 14. Rule portfolio

Candidate contracts below are a roadmap, not an instruction to register every
rule immediately. Every admitted rule requires registry metadata, positive and
negative fixtures, deterministic ordering, generated documentation, and an
explicit evidence/fix contract.

### 14.1 Existing rules to evolve

| Current rule/family | Current authority | Recommended evolution |
| --- | --- | --- |
| `weak-self-capture` | Advisory syntax; no fix | Attach exact owner/storage/capture paths where semantic evidence exists; preserve intentional-strong-capture abstention |
| `weak-delegate` | Advisory syntax; review-only suggestion | Require resolved property/protocol identity and an explicit external-ownership convention before stronger output |
| `combine-retain-cycle` | Advisory syntax; review-only suggestion | Produce owner → cancellable storage → callback → owner paths and cancellation/clearing coverage |
| `escaping-reference` | Advisory syntax | Use actual escape/storage/return identity where available; treat escape as a fact, not a defect |
| `unowned-async` / `unowned-capture` | Advisory syntax | Add suspension and lifecycle-dominance coverage; compiler diagnostics remain authoritative for invalid language use |
| `resource-leak` | Advisory syntax | Split declared resource lifecycle facts from source-pattern leads |
| `exclusive-access` | Deterministic compiler | Keep current registered authority; retire the unrelated lexical graph heuristic |
| `arc-churn` | Advisory syntax with hot-path controls | Keep as `arc-churn` compatibility lead; introduce separate compiler-backed deltas rather than relabelling source signals as ARC facts |
| `repeated-allocation` | Advisory syntax | Link candidates to compiler sites and runtime execution frequency |
| `copy-on-write` | Advisory syntax | Replace aggregate property counting with bounded alias-and-mutate paths; performance impact still needs compiler/runtime evidence |
| `large-value-type` | Advisory syntax | Add exact type/layout evidence and compiled copy facts; never recommend class conversion from a byte estimate |
| existential/container/string/regex rules | Advisory syntax | Preserve exact constructs; require declared hot path and evidence before performance claims |

Existing rule IDs should remain stable where the meaning can be migrated
honestly. A materially different compiler/runtime regression rule receives a
new ID rather than changing the authority of historical baseline entries.

### 14.2 Lifecycle candidates

| Candidate rule | Minimum evidence | Default authority |
| --- | --- | --- |
| `stored-task-retention-chain` | Semantic/index identity where available | Advisory |
| `task-lifecycle-undeclared` | Semantic identity plus explicit policy | Advisory |
| `task-result-unconsumed` | Semantic/compiler and complete covered paths | Advisory; deterministic only under an exact declared contract |
| `task-replacement-without-policy` | Semantic control flow plus policy | Advisory |
| `subscription-owner-cycle` | Semantic ownership path | Advisory |
| `observer-lifecycle-mismatch` | Semantic identity plus lifecycle policy | Advisory |
| `stored-closure-owner-cycle` | Semantic ownership path | Advisory |
| `unowned-lifetime-unproven` | Semantic/control-flow coverage | Advisory |
| `resource-terminal-path-missing` | Declared resource plus CFG coverage | Advisory; policy may gate exact contract drift |
| `cleanup-after-suspension-risk` | Semantic suspension/lifecycle coverage | Advisory |
| `long-lived-root-retains-transient` | Declared root plus semantic path; runtime for impact | Advisory |
| `repeated-registration-retention` | Semantic/control-flow coverage | Advisory |

### 14.3 Ownership-contract candidates

| Candidate rule | Minimum evidence | Default authority |
| --- | --- | --- |
| `borrowing-parameter-opportunity` | Semantic plus compiler ownership | Advisory |
| `consuming-parameter-opportunity` | Semantic last-use plus compiler ownership | Advisory |
| `ownership-contract-mismatch` | Semantic/compiler | Advisory; compiler diagnostics remain deterministic |
| `explicit-copy-hot-path` | Semantic plus compiler ownership | Advisory or explicit policy regression |
| `noncopyable-resource-candidate` | Semantic plus declared resource contract | Advisory |
| `copyable-unique-resource` | Exact policy plus semantic identity | Gateable only by policy |
| `nonescapable-view-candidate` | Semantic storage/escape relationship | Advisory |
| `lifetime-dependent-view-gap` | Semantic/compiler | Advisory |
| `unique-box-without-shared-identity` | Complete bounded semantic/index coverage | Advisory, disabled by default |
| `ownership-api-expansion` | Exact before/after API inventory | Deterministic fact; policy decides gate |

### 14.4 Compiler ARC and allocation candidates

| Candidate rule | Minimum evidence | Default authority |
| --- | --- | --- |
| `compiled-arc-regression` | Matched compiler ownership plus policy | Gateable only by explicit scoped budget |
| `heap-allocation-site-regression` | Matched compiler ownership plus policy | Gateable only by explicit scoped budget |
| `box-allocation-site-regression` | Matched compiler ownership plus policy | Gateable only by explicit scoped budget |
| `closure-context-allocation` | Semantic plus compiler ownership | Advisory |
| `large-capture-context` | Semantic plus compiler/runtime | Advisory |
| `loop-invariant-allocation` | Semantic plus compiler ownership | Advisory |
| `collection-capacity-opportunity` | Exact/bounded count relation | Advisory |
| `working-buffer-reuse-opportunity` | Compiler plus runtime scenario | Advisory |
| `retained-peak-capacity` | Semantic plus runtime | Advisory |
| `eager-intermediate-collections` | Semantic plus compiler/runtime | Advisory |
| `objective-c-bridging-hot-path` | Semantic/compiler/runtime | Advisory |
| `autorelease-accumulation-candidate` | Runtime evidence plus source context | Advisory |
| `existential-boxing-hot-path` | Semantic plus compiler ownership | Advisory |
| `transient-lifetime-extension` | Semantic/compiler lifetime | Advisory |

### 14.5 CoW and value-flow candidates

| Candidate rule | Minimum evidence | Default authority |
| --- | --- | --- |
| `cow-alias-then-mutate` | Semantic bounded flow | Advisory |
| `multi-buffer-cow-detach` | Semantic plus compiler/runtime | Advisory |
| `repeated-whole-value-replacement` | Semantic plus compiler/runtime | Advisory |
| `value-copy-across-boundary` | Semantic plus compiler ownership | Advisory |
| `inout-mutation-opportunity` | Semantic and complete call sites | Advisory |
| `custom-cow-storage-candidate` | Semantic, compiler, and runtime evidence | Advisory, disabled by default |
| `collection-materialisation-chain` | Compiler/runtime | Advisory |
| `compiled-value-copy-regression` | Matched compiler ownership plus policy | Gateable only by explicit scoped budget |

### 14.6 Safe low-level memory candidates

| Candidate rule | Minimum evidence | Default authority |
| --- | --- | --- |
| `strict-memory-safety-disabled` | Exact project/compiler evidence | Deterministic configuration fact |
| `unsafe-boundary-undocumented` | Compiler/project evidence plus policy | Deterministic fact; policy decides gate |
| `unsafe-api-surface-growth` | Exact diff plus compiler evidence | Deterministic fact |
| `unsafe-pointer-escape` | Semantic/compiler | Advisory unless compiler diagnostic |
| `manual-allocation-balance` | Semantic CFG plus declared resource | Advisory; exact policy may gate |
| `pointer-count-pair-candidate` | Semantic | Advisory |
| `span-migration-candidate` | Semantic plus compiler/runtime for benefit | Advisory |
| `inline-array-candidate` | Semantic invariant plus runtime/layout evidence | Advisory |
| `unchecked-span-access` | Exact construct plus policy | Deterministic construct; risk remains review |
| `unsafe-scope-spread` | Semantic/project graph | Advisory or explicit policy gate |
| `managed-buffer-candidate` | Compiler/runtime | Advisory, disabled by default |

### 14.7 Evidence and policy candidates

| Candidate rule | Minimum evidence | Default authority |
| --- | --- | --- |
| `memory-scenario-regression` | Comparable runtime memory plus policy | Gateable under explicit budget |
| `memory-evidence-stale` | Exact hashes/manifest validation | Deterministic |
| `memory-evidence-missing` | Explicit protected-scope policy | Deterministic policy fact |
| `unsafe-exception-expired` | Exact policy | Deterministic |
| `ownership-policy-drift` | Semantic identity plus declared contract | Deterministic within declared contract |
| `memory-review-scope-incomplete` | Diff plus evidence coverage | Deterministic |

---

## 15. Command and report surface

### 15.1 Evidence commands

Extend the existing `evidence` family:

```bash
swiftassist evidence generate-compiler-ownership \
  .swiftassist/compiler-ownership-spec.json \
  --project-root . \
  --output .swiftassist/compiler-ownership.json

swiftassist evidence validate \
  .swiftassist/compiler-ownership.json \
  --kind compiler-ownership \
  --project-root .

swiftassist evidence validate \
  .swiftassist/runtime-memory.json \
  --kind runtime-memory \
  --project-root .

swiftassist evidence merge \
  .swiftassist/App-ownership.json \
  .swiftassist/Widget-ownership.json \
  --kind compiler-ownership \
  --project-root . \
  --output .swiftassist/compiler-ownership.json
```

Merge must reject duplicate invocation/site identities, source conflict,
producer-normalisation incompatibility, and any attempt to turn partial
coverage into complete coverage.

### 15.2 Inspection commands

```bash
swiftassist inspect ownership TaskImportViewModel --format agent
swiftassist inspect retention TaskImportViewModel --format agent
swiftassist inspect copies TaskGraph --format agent
swiftassist inspect allocation TaskAvailabilityEvaluator --format agent
swiftassist inspect unsafe-boundaries --format agent

swiftassist inspect memory TaskAvailabilityEvaluator \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --runtime-memory-evidence .swiftassist/runtime-memory.json \
  --budget-bytes 16000 \
  --format agent
```

Symbol ambiguity uses the current `WorkspaceError.ambiguousSymbol` contract.
Commands must not choose one same-name declaration silently.

### 15.3 Review commands

```bash
swiftassist review memory \
  --base main \
  --policy .swiftassist/memory.yml \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --runtime-memory-evidence .swiftassist/runtime-memory.json \
  --output .swiftassist/reviews/task-availability-memory \
  --format agent

swiftassist review memory-compare \
  baseline-memory-review.json \
  candidate-memory-review.json \
  --format agent
```

Comparison requires matching schema, source scope, memory-policy identity,
metric definition, scenario, producer normalisation, and environment dimensions
declared by policy.

### 15.4 Registry discovery

The current `rules` command has no category filter, and the current recipe and
scenario descriptors have no ownership-memory domain field. Add typed metadata
before promising domain-filtered commands:

```bash
swiftassist rules --category memory --format markdown
swiftassist transform recipes --domain ownership-memory --format markdown
swiftassist scenarios list --domain ownership-memory --format markdown
```

Generated global references remain authoritative.

### 15.5 Compact agent packet

```json
{
  "schema": 1,
  "format": "swiftassist-memory-inspection",
  "symbol": "Domain.TaskAvailabilityEvaluator.evaluate",
  "workspace": {
    "sourceSnapshotSHA256": "...",
    "topologySHA256": "..."
  },
  "identity": {
    "kind": "semantic-declaration",
    "module": "Domain",
    "usr": "s:..."
  },
  "ownership": {
    "lifecycleRoots": [],
    "retentionPaths": [],
    "taskLifecycles": []
  },
  "compilerOwnership": {
    "comparable": true,
    "copySites": 2,
    "heapAllocationSites": 1,
    "boxAllocationSites": 0,
    "limitations": []
  },
  "runtimeMemory": {
    "scenarios": [
      {
        "id": "northstar-availability-20000",
        "samples": 7,
        "statistic": "median",
        "peakFootprintBytes": 184000000
      }
    ]
  },
  "findings": [],
  "candidateRecipes": [],
  "limitations": []
}
```

Full paths, operation records, stacks, samples, and raw artifacts remain in the
referenced complete artifact rather than stdout.

---

## 16. Transformation portfolio

### 16.1 Initial authority

> No ownership or memory recipe is automatic merely because it compiles or
> lowers a compiler-operation count.

Allocation timing, destruction timing, identity, task lifetime, cache
behaviour, weak capture, and public calling convention can be observable. The
automatic allowlist for new ownership-memory recipes should therefore remain
empty initially. Existing unrelated T0 recipe authority is unchanged.

### 16.2 T1 explicit-policy candidates

`enable-strict-memory-safety@1`

- Changes only explicitly selected target/build configuration.
- Requires exact project/compiler evidence and an unsafe-boundary inventory.
- Verifies no undeclared unsafe boundary and no unrelated project edits.

`reserve-collection-capacity@1`

- Uses an exact mechanical count or an explicitly supplied bound.
- Is T1, not T0, because reservation timing and peak capacity can change.
- Requires runtime evidence only when a performance claim is made.

`bound-cache-storage@1`

- Applies an explicit count, cost, eviction, and memory-pressure policy to a
  declared cache.

`clear-transient-storage-at-lifecycle@1`

- Clears an exact property at a declared lifecycle point.
- Requires an explicit retain-capacity versus release-capacity decision.

`introduce-autorelease-boundary@1`

- Adds a scoped autorelease pool only around a declared Objective-C-heavy batch
  with runtime accumulation evidence.

### 16.3 T2 constrained-synthesis candidates

`establish-task-ownership@2`

- Evolves the current read-only recipe only after SA-SCENARIO-10 admission.
- Requires exact task identity, owner, creation sites, cancellation/clearing,
  replacement, result/error, inheritance, detached intent, and capture choice.
- Verifies required work is not silently lost.

`capture-required-values@1`

- Replaces broad `self` capture with explicitly selected dependencies or
  immutable snapshots.
- Verifies live-versus-snapshot semantics and closure-context evidence.

`adopt-ownership-parameter-contract@1`

- Propagates borrowing/consuming through a complete exact function/call-site
  set.
- Requires toolchain support, compatibility review, and matched compiler
  ownership evidence.

`adopt-noncopyable-resource@1`

- Converts an explicitly declared unique resource and propagates its ownership
  contract.
- Verifies all copies/transfers, terminal paths, generic/protocol use, tests,
  and public surface.

`replace-pointer-count-with-span@1`

- Introduces a lifetime-bounded safe view at an exact boundary.
- Verifies storage lifetime, nonescape, bounds, and unsafe-surface delta.

`replace-fixed-buffer-with-inline-array@1`

- Requires the fixed count to be a domain invariant.
- Verifies initialisation, mutation, representation, and toolchain support.

`introduce-copy-on-write-storage@1`

- Requires measured copy cost, mutation frequency, aliasing, isolation, and
  complete API/test coverage.

`reuse-working-buffer@1`

- Requires owner/isolation, reset semantics, maximum retained capacity, and
  exceptional shrink policy.

`eliminate-intermediate-collections@1`

- Verifies evaluation order, side effects, laziness, error behaviour, and
  output order.

`isolate-unsafe-memory-boundary@1`

- Moves unsafe operations behind an explicit safe API without selecting a new
  algorithm.
- Verifies preconditions, unsafe-surface containment, and strict memory safety.

### 16.4 T3 semantic-judgement cases

Remain read-only decision packets unless a later narrow recipe is admitted:

- weak versus strong capture without a declared lifecycle;
- class/value representation changes;
- actor/task hierarchy redesign;
- cache eviction algorithm selection;
- arenas, pools, or raw-memory redesign;
- public data-layout changes;
- deciding whether work keeps an owner alive;
- defining a unique-resource terminal policy;
- accepting changed destruction timing; and
- selecting unchecked unsafe access.

### 16.5 Relationship to SA-SCENARIO-19

Any transformation making a performance claim must also satisfy the measured
hot-path decision contract. Ownership correctness and performance benefit are
orthogonal:

```text
SA-SCENARIO-10: is the task lifecycle intentional and complete?
SA-SCENARIO-19: is the claimed hot-path improvement measured and comparable?
```

A task-ownership recipe may require the first only. A buffer/COW/Span recipe
claiming memory improvement requires the second as well.

---

## 17. Recipe verification and proof

Candidate verifier registry entries:

```text
ownership-call-sites-complete
task-owner-cancellation-result-complete
retention-path-change-declared
required-work-not-lost
resource-terminal-paths-complete
no-new-unsafe-boundary
unsafe-surface-reduced
strict-memory-safety-satisfied
compiler-ownership-comparable
compiler-copy-budget-satisfied
compiler-allocation-budget-satisfied
runtime-memory-scenario-satisfied
cache-bound-declared
retained-capacity-budget-satisfied
span-lifetime-contained
noncopyable-transfer-complete
```

### 17.1 Performance claim contract

```yaml
performanceClaim:
  kind: lower-peak-memory
  baselineEvidence: .swiftassist/evidence/import-10000-baseline.json
  candidateEvidence: .swiftassist/evidence/import-10000-candidate.json
  scenario: import-10000
  requiredOutcome:
    minimumRelativeMedianReduction: 0.10
```

The recreated plan must revalidate both evidence identities. A change accepted
for architecture without matched evidence states:

```text
performance benefit: not established
```

### 17.2 Behavioural challenge

Ownership-memory scenarios should verify, where applicable:

- work completes while its required owner is alive;
- work stops only when the declared lifecycle says it should;
- cancellation is idempotent;
- replacement does not overlap unexpectedly;
- result/error consumption is preserved;
- a terminal resource operation occurs exactly once;
- weak capture does not skip mandatory state transitions;
- eviction preserves correctness;
- reused buffers do not leak state across iterations; and
- safe pointer/span APIs enforce their bounds/lifetime preconditions.

Current generic parse/build/test/idempotence checks remain necessary but are
not sufficient.

---

## 18. Memory review integration

### 18.1 Review inventory

For the exact changed source, record:

- ownership declarations changed;
- strong/weak/unowned edges added or removed;
- closures and tasks added or removed;
- cancellation/result/replacement policies changed;
- resource terminal operations changed;
- cache bounds changed;
- ownership modifiers and copy/consume operations changed;
- noncopyable/nonescapable contracts changed;
- unsafe declarations/expressions changed;
- pointer/span/inline-array surface changed;
- compiler ownership deltas; and
- supplied, required, missing, or incomparable runtime scenarios.

### 18.2 Protected scopes

An explicit memory policy may require fresh compiler or runtime evidence when a
symbol changes. Missing evidence then fails review because policy requires it,
not because SwiftAssist guessed a slowdown.

### 18.3 Matched comparisons only

These pairs are unassessable:

```text
baseline -O              candidate -Onone
baseline arm64           candidate x86_64
baseline Swift 6.2       candidate Swift 6.3
baseline 20,000 records  candidate 5,000 records
baseline cold cache      candidate warm cache
```

### 18.4 Independent trade-offs

Memory, latency, CPU, code size, retained capacity, unsafe surface, and
contention remain independent. A lower allocation count may accompany higher
latency; lower peak may accompany longer retention; buffer reuse may add actor
contention. No aggregate score may hide the trade-off.

---

## 19. Acceptance scenario portfolio

Ownership-memory scenarios should join the existing global catalog rather than
create an incompatible parallel reference format. The current catalog accepts
two-digit `SA-SCENARIO-NN` references and ends at 21. Reserve 22–40 for the
initial portfolio, subject to normal registry admission.

First evolve the existing milestones:

### SA-SCENARIO-10 — Establish explicit task ownership

Add variants proving:

- exact task storage/creation identity;
- owner, cancellation, clearing, replacement, and result/error contracts;
- intentional strong and justified weak capture;
- required-work-not-lost verification; and
- abstention under incomplete semantic/index coverage.

The backing `establish-task-ownership@1` remains read-only until the applying
`@2` recipe and verifier are admitted.

### SA-SCENARIO-19 — Optimize a measured hot path

Add variants proving:

- compiler-ownership comparison identity;
- runtime-memory scenario identity;
- sample/variance/tolerance policy;
- neutral and contradictory results;
- mismatched toolchain/environment refusal; and
- performance claims omitted when evidence is absent.

New scenarios:

### SA-SCENARIO-22 — Stored closure retention path

Proves exact owner/storage/capture edges, no false cycle for externally stored
closures, intentional strong capture, and ambiguous-identity abstention.

### SA-SCENARIO-23 — Combine cancellable lifecycle

Proves owner → cancellable → callback → owner paths, clearing/cancellation, and
refusal when storage ownership is external or unresolved.

### SA-SCENARIO-24 — Observer lifecycle

Proves token and selector variants, repeated registration, explicit removal,
and framework-ownership limitations.

### SA-SCENARIO-25 — Unique transaction resource

Proves declared terminal operations, commit/rollback/error paths, destruction
fallback, and refusal when duplication is valid.

### SA-SCENARIO-26 — Borrowing/consuming forwarding chain

Proves covered last use, exact call-site propagation, explicit copies,
compiler ownership before/after, and public API protection.

### SA-SCENARIO-27 — CoW alias then mutate

Proves alias and mutation identity, no finding for covered unique mutation,
bounded reporting, and optional compiler/runtime detachment evidence.

### SA-SCENARIO-28 — Exact collection capacity

Proves exact count provenance, explicit bound policy, over-reservation refusal,
and allocation comparison.

### SA-SCENARIO-29 — Reusable working buffer

Proves isolated ownership, reset semantics, retained-capacity bound, and
concurrency refusal.

### SA-SCENARIO-30 — Pointer/count to Span

Proves storage lifetime, nonescape, bounds, unsafe-surface delta, and exact
toolchain-capability refusal.

### SA-SCENARIO-31 — Fixed buffer to InlineArray

Proves compile-time count invariance, initialisation/mutation semantics, and
refusal for runtime-variable size.

### SA-SCENARIO-32 — Strict memory safety target

Proves exact target setting, compiler evidence, accepted unsafe boundaries,
and stale/partial target-evidence refusal.

### SA-SCENARIO-33 — Compiler ARC/allocation regression

Proves matched toolchain comparison, normalised site identity, budget outcome,
and mismatched build refusal.

### SA-SCENARIO-34 — Runtime peak-memory regression

Proves fixture/build/environment identity, raw samples, declared statistic and
tolerance, insufficient-sample refusal, and neutral outcomes.

### SA-SCENARIO-35 — Intentional strong capture

Proves safe abstention when work intentionally keeps an owner alive or when no
self-owned retention cycle exists.

### SA-SCENARIO-36 — Unsafe boundary isolation

Proves unsafe scope reduction, safe preconditions, strict-memory-safety
evidence, and no new public unsafe surface.

### SA-SCENARIO-37 — Cache bound and memory pressure

Proves explicit count/cost bound, eviction lifecycle, correctness after
eviction, and refusal without product cache policy.

### SA-SCENARIO-38 — Autorelease batch boundary

Proves runtime Objective-C accumulation, scoped pooling, explicitly preserved
objects, and no generic recommendation for pure Swift loops.

### SA-SCENARIO-39 — Public ownership API change

Proves API inventory, ABI/source compatibility review, package consumer
fixture, and no automatic publication.

### SA-SCENARIO-40 — SwiftAssist ownership dogfood

Proves deterministic snapshot equivalence, indexed/batched construction,
removal of the semaphore bridge, large-fixture compiler/runtime measurements,
and truthful neutral reporting.

Every new scenario needs positive, negative, and safe-refusal variants where
the decision can be ambiguous. Scenario documentation and counts must be
generated from `EngineeringScenarioCatalog`.

---

## 20. Phased implementation roadmap

### Phase 0 — Truthful legacy boundary

Deliver:

- quarantine legacy graph leak/use-after-free/exclusive-access authority;
- stop exposing unsupported leak counts as safety outcomes;
- update terminology and migration notes;
- add ownership-memory domain metadata to rule/recipe/scenario descriptors; and
- add current-head source-map tests to prevent compatibility names leaking into
  new public formats.

Acceptance:

- no lexical ownership result is gateable except an exact source construct or
  explicit policy fact;
- registered compiler `exclusive-access` behaviour is unchanged;
- generated references remain current; and
- old public compatibility APIs are deprecated with honest documentation.

### Phase 1 — Workspace evidence overlay and immutable snapshot

Deliver:

- `WorkspaceEvidenceOverlay` or equivalent provider seam;
- `OwnershipMemorySnapshot` projected from `WorkspaceSnapshot`;
- typed structural/semantic/compiler/runtime identity variants;
- adjacency indexes and batch construction;
- lifecycle-root policy decoding; and
- compact agent reporting.

Acceptance:

- deterministic ordering;
- source/topology hash binding;
- ambiguous symbol abstention;
- partial capability reporting;
- bounded path search; and
- a large-repository fixture under an explicit tool-overhead budget.

### Phase 2 — Retention and lifecycle intelligence

Deliver:

- stored closure/task paths;
- strong/weak/unowned captures;
- Combine cancellable paths;
- observer/resource/cache declarations; and
- `inspect ownership` / `inspect retention`.

Acceptance:

- intentional strong-capture negative fixtures;
- no universal leak language;
- no lifecycle inferred from type names; and
- SA-SCENARIO-10 and 22–25 scenario coverage.

### Phase 3 — Compiler ownership evidence

Deliver:

- strict schema/store/validation/merge;
- reference producer adapter;
- normalised copy/destroy/ARC/box/context/allocation sites;
- mapping limitations; and
- matched comparison.

Acceptance:

- raw artifact and source binding;
- unknown-key rejection;
- partial coverage preservation;
- toolchain/build mismatch refusal;
- deterministic normalisation fixture; and
- bounded output.

### Phase 4 — High-value rule hardening

Prioritise:

1. stored task/closure retention;
2. Combine lifecycle;
3. ARC source/compiler split;
4. CoW alias-and-mutate;
5. collection capacity;
6. unowned async lifetime; and
7. strict-memory-safety/unsafe policy.

Acceptance:

- negative and refusal fixtures;
- advisory defaults;
- current rule-ID migration where appropriate; and
- compiler-backed variants only under validated capability.

### Phase 5 — Runtime memory evidence

Deliver:

- strict runtime schema/store/validation;
- scenario/sample/tolerance model;
- matched comparison;
- peak/retained/pressure outcomes; and
- privacy-bounded artifacts.

Acceptance:

- build/fixture/environment matching;
- insufficient-sample refusal;
- no payload/environment leakage;
- content-addressed raw artifacts; and
- reproducible local fixture.

### Phase 6 — Memory policy and review

Deliver:

- `.swiftassist/memory.yml`;
- protected scopes;
- lifecycle/resource/cache declarations;
- strict-memory-safety exceptions;
- `review memory`; and
- independent memory/latency/unsafe dimensions.

Acceptance:

- no inferred budgets;
- expired exception failure;
- exact policy/source/evidence identity;
- matched comparisons only; and
- no aggregate score.

### Phase 7 — First governed transformations

Candidates after their scenarios pass:

- `enable-strict-memory-safety@1`;
- `reserve-collection-capacity@1`;
- `clear-transient-storage-at-lifecycle@1`;
- `bound-cache-storage@1`; and
- `establish-task-ownership@2`.

All default to `review` or `decisions-required`.

Acceptance:

- strict intent schemas;
- recipe-specific verifiers;
- recreated plans;
- shadow build/tests;
- idempotence;
- evidence limitations in proof; and
- no new automatic memory recipe.

### Phase 8 — Modern ownership transformations

Candidates:

- ownership-parameter propagation;
- noncopyable resource;
- Span migration;
- InlineArray migration;
- buffer reuse;
- custom CoW storage; and
- unsafe-boundary isolation.

Acceptance:

- exact consumer toolchain capability;
- complete call-site/API inventory;
- public compatibility challenge;
- strict-memory-safety result;
- matched compiler ownership evidence; and
- runtime evidence for every performance claim.

### Phase 9 — Dogfood and authorised pilot

SwiftAssist:

- replace legacy graph construction/query paths;
- remove deprecated semaphore bridges;
- measure current large fixtures; and
- extend release performance gates without conflating them with product
  scenario evidence.

Northstar:

- use a pinned disposable checkout;
- start read-only;
- select one heavy workflow;
- require separate source-change authorisation; and
- retain baseline, candidate, adjudication, and user-relevant results.

---

## 21. SwiftAssist dogfood

### 21.1 Indexed graph queries

Replace repeated full-edge filtering with immutable indexes:

```swift
referencesBySource: [OwnershipNodeID: [OwnershipEdgeID]]
referencesByTarget: [OwnershipNodeID: [OwnershipEdgeID]]
referencesByKind: [OwnershipEdgeKind: [OwnershipEdgeID]]
```

Proof must include identical ordered query results, construction/query time,
peak RSS, and the memory cost of indexes. Neutral or worse tiny-fixture results
remain visible.

### 21.2 Batch construction

The current analyzer collects arrays but inserts each item through a separate
actor crossing. Replace that with one deterministic build or batch API:

```swift
let snapshot = OwnershipMemorySnapshot(
    workspace: workspace,
    nodes: nodes,
    edges: edges
)
```

If an actor-backed compatibility graph remains temporarily, it receives a
single batch insertion.

Measure elapsed analysis time, actor/task overhead where observable, peak RSS,
and retained capacity.

### 21.3 Deprecated synchronous bridge

Locate all callers of deprecated `OwnershipGraph.addNode` and `addReference`.
Migrate them to explicit async or immutable synchronous construction. Prove no
deadlock, lost update, or ordering drift, then remove the stale `NSLock` safety
comment at the compatible boundary.

### 21.4 CoW rule

Replace repository-wide `source.contains("isKnownUniquelyReferenced")` and
property-count heuristics with per-declaration bounded flow. Prove:

- one type's custom CoW does not suppress another type;
- unique mutation does not warn;
- alias then multi-buffer mutation produces one bounded report; and
- compiler/runtime evidence can attach without becoming mandatory for syntax
  mode.

### 21.5 ARC rule split

Preserve `arc-churn` as a compatibility syntax lead and add distinct compiled
rules. Source operations such as property access or collection methods must not
be described as actual retain/release operations without compiler evidence.

### 21.6 Existing performance gates

Extend `Scripts/run-performance-gates.sh` only after baseline variance is
recorded. Any new ownership snapshot gate uses a release binary, exact fixture,
elapsed-time and RSS definitions, and independent thresholds. It remains a
SwiftAssist tool-overhead gate, not evidence for arbitrary consumer apps.

---

## 22. Northstar pilot contract

The recommended first pilot is task availability evaluation over a large,
pinned database because it is repeated, user-relevant, fixture-bounded, and
likely to expose collection, copy, and allocation behaviour without requiring
unsafe memory.

The exact symbol and fixture must be discovered in the authorised Northstar
checkout; names in this proposal are illustrative until then.

### 22.1 Evidence

Collect:

- exact repository/build identity;
- compiler ownership facts for the evaluator and declared callees;
- peak and allocation samples under a pinned 20,000-task fixture;
- latency distribution;
- intermediate materialisation where observable;
- CoW alias paths; and
- post-scenario retention observations for the evaluation/session objects.

### 22.2 Decision rule

Do not preselect the remedy as classes, structs, custom CoW, raw buffers,
`Span`, preallocation, or caching. Select the smallest behaviour-preserving
change supported by the evidence.

### 22.3 Acceptable claim

> Under the pinned large-database availability scenario, the candidate stays
> within the declared peak-memory and latency budgets on the recorded device,
> OS, toolchain, build, and fixture.

This does not establish that every Northstar workflow is optimised.

---

## 23. Success measures

### 23.1 Trust

- evidence/limitation disclosure rate;
- false positives by rule and layer;
- syntax findings promoted incorrectly to deterministic: target zero;
- stale/incomparable evidence rejection;
- safe-refusal scenario pass rate;
- proof completeness; and
- unsafe-boundary policy coverage.

### 23.2 Engineering

- lifecycle regressions found before merge;
- tasks/subscriptions/resources with declared contracts;
- protected-scope compiler regressions caught;
- protected-scenario runtime regressions caught;
- large-fixture analysis time and peak RSS;
- SwiftAssist's own memory/latency trend; and
- recurrent opportunities admitted as rule, policy, scenario, skill, or recipe.

### 23.3 Product

- peak memory during heavy workflows;
- process survival under pressure;
- cold relaunches caused by termination;
- interaction latency/frame stability;
- background completion;
- repeated-navigation/session memory stability; and
- energy/thermal proxies only where a reliable scenario exists.

No universal percentage improvement is promised. Success means preventing
severe lifecycle failures, validating material improvements, preserving them,
and abstaining from noisy micro-optimisation elsewhere.

---

## 24. Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| Static graph looks more authoritative than its roots/coverage | Independent completeness, typed identity, explicit roots, advisory wording, refusal fixtures |
| Compiler representation changes | Versioned producer normalisation, exact toolchain identity, raw hashes, matched comparison only |
| Inlining/specialisation changes counts | Prefer site identities, protect exact scopes, record build flags, corroborate important claims at runtime |
| Runtime noise causes false gates | Raw samples, declared statistic/tolerance, minimum count, variance policy, exact environment, `unassessable` outcome |
| Weak references are overused | Lifecycle decision packets, required-result verifier, intentional strong-capture scenario, no blanket fix |
| Safe code is prematurely lowered | Safe-first ordering, runtime evidence, advanced rules disabled, T3 raw-memory redesign |
| Ownership API breaks consumers | API inventory, call-site/index coverage, ABI/source assessment, consumer fixture, no automatic publication |
| Modern features unavailable | Consumer-toolchain detection, blocked plan with named capability gap, Swift 6.0-compatible analysis path |
| Evidence collection is expensive | Lightweight syntax default, optional overlays, caching, bounded packets, explicit overhead budgets |
| Runtime exports leak data | Strict redaction schema, bounded durable data, content-addressed permitted artifacts |
| One-off optimisation becomes broad recipe | Opportunity ledger, contradictory observations, refusal exemplars, signed assessment, narrow intent/verifier |
| Memory win hides latency/contention loss | Independent review dimensions and multi-metric scenario policy |

---

## 25. Recommended repository structure

Do not add a Swift package target initially. Use the current source target and
architectural directories:

```text
Sources/StrictSwiftCore/
  Workspace/OwnershipMemory/
    OwnershipMemorySnapshot.swift
    OwnershipIdentity.swift
    OwnershipNode.swift
    OwnershipEdge.swift
    OwnershipMemorySnapshotBuilder.swift
    RetentionPathAnalyzer.swift
    TaskLifecycleAnalyzer.swift
    ResourceLifetimeAnalyzer.swift
    CopyFlowAnalyzer.swift

  Infrastructure/
    CompilerOwnershipEvidence.swift
    CompilerOwnershipEvidenceProducer.swift
    RuntimeMemoryEvidence.swift
    MemoryEvidenceMerger.swift

  Review/OwnershipMemory/
    MemoryPolicy.swift
    MemoryReviewModels.swift
    MemoryReviewEngine.swift
    MemoryReviewDocuments.swift

  Rules/OwnershipMemory/
    StoredTaskRetentionChainRule.swift
    OwnershipParameterOpportunityRule.swift
    CompiledARCRegressionRule.swift
    CollectionCapacityOpportunityRule.swift
    COWAliasMutationRule.swift
    StrictMemorySafetyRule.swift
    UnsafeBoundaryRule.swift

  Transformation/Recipes/
    EnableStrictMemorySafetyRecipe.swift
    ReserveCollectionCapacityRecipe.swift
    EstablishTaskOwnershipRecipe.swift

Sources/StrictSwiftCLI/Commands/
  MemoryEvidenceCommand.swift
  InspectMemoryCommand.swift
  ReviewMemoryCommand.swift

Acceptance/Scenarios/
  22-stored-closure-retention/
  23-combine-cancellable-lifecycle/
  ...

Documentation/
  OwnershipMemory.md
  CompilerOwnershipEvidence.md
  RuntimeMemoryEvidence.md
  MemoryPolicy.md
```

Generated rule, transformation, and scenario references remain the existing
global files. A separate generated ownership-memory view may be added only as a
projection of those registries.

Extract a new target only after dependency direction and public API are stable.

---

## 26. Recommended first implementation slice

Scope:

1. Quarantine unsupported legacy graph defect authority.
2. Add an ownership-memory projection of `WorkspaceSnapshot` with typed
   structural identities and indexed immutable edges.
3. Add one useful command:

   ```bash
   swiftassist inspect retention SYMBOL --format agent
   ```

4. Cover stored closures, stored tasks, Combine cancellable storage, and
   strong/weak/unowned captures.
5. Add repository-declared lifecycle roots with strict decoding.
6. Evolve SA-SCENARIO-10 and add SA-SCENARIO-22/35 fixtures while keeping the
   recipe read-only.
7. Add a fixture-only validator for the draft compiler-ownership manifest; do
   not yet parse live compiler IR in ordinary analysis.
8. Dogfood construction/query behaviour against the current ownership graph.
9. Add no applying recipe.

Exit criteria:

- exact source/syntax identity within build-free coverage;
- semantic identity only when the capability is supplied;
- deterministic ordering;
- no expression-text primary identity;
- exact source/topology hash binding;
- retention paths with edge provenance;
- ambiguous identity abstention;
- intentional strong-capture negative fixture;
- compact bounded agent report;
- large-fixture time/RSS measurement; and
- no source mutation.

This slice proves the differentiator:

> SwiftAssist can explain a real ownership path with exact available identities
> and honest limitations.

---

## 27. Final recommendation

Proceed in this order:

```text
truthful legacy boundary
    → Workspace-bound ownership snapshot
    → semantic retention/lifecycle paths
    → compiler ownership evidence
    → runtime memory scenarios
    → memory policy and review
    → narrowly governed recipes
```

The intended long-term command is:

```bash
swiftassist inspect memory TaskImportPipeline --format agent
```

Its bounded output should connect:

- exact available ownership identities;
- retention and lifecycle paths;
- alias/CoW leads;
- compiler-observed ownership and allocation sites;
- runtime scenario outcomes;
- unsafe boundaries;
- repository policy;
- relevant tests, reviews, and proof artifacts;
- applicable admitted recipes; and
- missing evidence and safe refusals.

This does not turn Swift into Rust. It makes ownership an explicit engineering
contract, memory cost something to inspect rather than guess, unsafe lifetime
assumptions bounded, and proven improvements durable repository knowledge.

---

## Appendix A — Conceptual compiler-ownership manifest

```json
{
  "schema": 1,
  "format": "swiftassist-compiler-ownership-evidence",
  "producer": "swiftassist-swift-ownership-adapter/0.1",
  "normalisationVersion": 1,
  "invocations": [
    {
      "id": "compile-Domain-release-arm64",
      "moduleName": "Domain",
      "compilerVersion": "exact producer value",
      "toolchainIdentity": "sha256:...",
      "targetTriple": "arm64-apple-macosx...",
      "deploymentTarget": "...",
      "optimisationMode": "O",
      "buildMode": "whole-module",
      "argumentsSHA256": "...",
      "artifactSHA256": "...",
      "factsComplete": true,
      "sources": [
        {
          "path": "Sources/Domain/TaskAvailabilityEvaluator.swift",
          "sha256": "..."
        }
      ]
    }
  ],
  "coverage": [
    {
      "invocationId": "compile-Domain-release-arm64",
      "functions": [
        {
          "identity": "compiler-function:...",
          "declarationUSR": "s:...",
          "factKinds": [
            "copy-operation",
            "retain-operation",
            "release-operation",
            "heap-object-allocation-site"
          ]
        }
      ]
    }
  ],
  "facts": [
    {
      "invocationId": "compile-Domain-release-arm64",
      "functionIdentity": "compiler-function:...",
      "declarationUSR": "s:...",
      "factKind": "heap-object-allocation-site",
      "siteIdentity": "sha256:...",
      "file": "Sources/Domain/TaskAvailabilityEvaluator.swift",
      "line": 44,
      "column": 17,
      "mappingCompleteness": "exact-source-location"
    }
  ]
}
```

Normative requirements:

- strict decoding and unknown-key rejection;
- bounded lists/strings;
- project-relative confined paths;
- exact hashes and unique identities;
- no message-text rule selection;
- no raw source or IR in the compact manifest;
- partial coverage remains partial; and
- stale affected source rejects the applicable evidence scope.

---

## Appendix B — Conceptual runtime-memory manifest

```json
{
  "schema": 1,
  "format": "swiftassist-runtime-memory-evidence",
  "producer": "northstar-memory-scenarios/0.1",
  "scenario": {
    "id": "northstar-availability-20000",
    "version": 1,
    "fixtureSHA256": "...",
    "sourceSnapshotSHA256": "...",
    "buildArtifactSHA256": "...",
    "configuration": "Release",
    "operatingSystem": "exact producer value",
    "architecture": "arm64",
    "deviceClass": "recorded-device-class",
    "cacheState": "declared-state",
    "warmupIterations": 2,
    "measuredIterations": 7
  },
  "metrics": [
    {
      "id": "peak-footprint-bytes",
      "definition": "exact producer definition",
      "unit": "bytes",
      "samples": [
        181000000,
        184000000,
        183000000,
        185000000,
        182000000,
        184000000,
        186000000
      ],
      "summary": {
        "statistic": "median",
        "value": 184000000
      }
    }
  ],
  "outcome": {
    "completed": true,
    "memoryPressureEvents": 0,
    "processTerminated": false
  },
  "privacy": {
    "payloadsIncluded": false,
    "rawAddressesIncluded": false,
    "redactionPolicy": "producer-policy-v1"
  },
  "rawArtifacts": [
    {
      "kind": "profiler-export",
      "sha256": "..."
    }
  ]
}
```

---

## Appendix C — Conceptual task-ownership intent

This is a candidate future `@2` intent. The currently registered
`establish-task-ownership@1` remains a generic read-only decision packet.

```yaml
schema: 1
format: swiftassist-transformation-intent
id: establish-import-task-lifecycle
recipe: establish-task-ownership@2

task:
  owner:
    module: Features
    symbol: TaskImportViewModel
  property: importTask
  creationSite: startImport

lifecycle:
  root: import-session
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
  rationale: The import operation intentionally keeps its owner alive until completion.

verification:
  tests:
    - TaskImportViewModelTests/importCompletesAfterViewTransition
    - TaskImportViewModelTests/cancelStopsImport
  requireRetentionPathReview: true

ownership: in-place
```

The recipe verifies the supplied strong-capture decision. It does not invent
it.

---

## Appendix D — Current repository source map

This proposal was grounded in these artifacts at current baseline
`2cf0ed5767689d3e593fd28646ca99242be327a6`:

- `AGENTS.md`
- `README.md`
- `Package.swift`
- `VERSION`
- `Documentation/AgentBenchmarks.md`
- `Documentation/CompilerEvidence.md`
- `Documentation/QualityGovernance.md`
- `Documentation/RecipeOpportunityManagement.md`
- `Documentation/RuleReference.generated.md`
- `Documentation/ScenarioReference.generated.md`
- `Documentation/TransformationEngine.md`
- `Documentation/TransformationReference.generated.md`
- `Acceptance/Scenarios/10-establish-task-ownership/README.md`
- `Acceptance/Scenarios/10-establish-task-ownership/scenario.yml`
- `Acceptance/Scenarios/19-optimize-measured-hot-path/README.md`
- `Acceptance/Scenarios/19-optimize-measured-hot-path/scenario.yml`
- `Sources/StrictSwiftCore/Workspace/WorkspaceModels.swift`
- `Sources/StrictSwiftCore/Workspace/WorkspaceBuilder.swift`
- `Sources/StrictSwiftCore/Workspace/SourceDocumentIndex.swift`
- `Sources/StrictSwiftCore/Infrastructure/CompilerEvidence.swift`
- `Sources/StrictSwiftCore/Infrastructure/OwnershipAnalyzer.swift`
- `Sources/StrictSwiftCore/Infrastructure/OwnershipGraph.swift`
- `Sources/StrictSwiftCore/Rules/RuleDescriptor.swift`
- `Sources/StrictSwiftCore/Rules/WeakSelfCaptureRule.swift`
- `Sources/StrictSwiftCore/Rules/CombineRetainCycleRule.swift`
- `Sources/StrictSwiftCore/Rules/ARCChurnRule.swift`
- `Sources/StrictSwiftCore/Rules/CopyOnWriteRule.swift`
- `Sources/StrictSwiftCore/Rules/RepeatedAllocationRule.swift`
- `Sources/StrictSwiftCore/Transformation/ScenarioCatalog.swift`
- `Sources/StrictSwiftCore/Transformation/TransformationModels.swift`
- `Sources/StrictSwiftCore/Transformation/Recipes/SemanticEvidenceMilestoneRecipe.swift`
- `Sources/StrictSwiftCore/Review/ChangeReviewEngine.swift`
- `Sources/StrictSwiftCore/Verification/VerificationWorkspaceSupport.swift`
- `Scripts/run-performance-gates.sh`
- `Scripts/run-tests.sh`

The generated registry outputs were re-derived from the current executable and
matched their checked-in references.

---

## Appendix E — Swift language references

The feature statements in this proposal use the accepted Swift Evolution
contracts. Exact consumer-toolchain support must still be detected at runtime.

- [SE-0377 — `borrowing` and `consuming` parameter ownership modifiers](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0377-parameter-ownership-modifiers.md)
- [SE-0390 — Noncopyable structs and enums](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0390-noncopyable-structs-and-enums.md)
- [SE-0427 — Noncopyable generics](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0427-noncopyable-generics.md)
- [SE-0446 — Nonescapable types](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0446-non-escapable.md)
- [SE-0447 — Span: safe access to contiguous storage](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0447-span-access-shared-contiguous-storage.md)
- [SE-0453 — InlineArray, a fixed-size array](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0453-vector.md)
- [SE-0456 — Span-providing standard-library properties](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0456-stdlib-span-properties.md)
- [SE-0458 — Opt-in strict memory safety checking](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0458-strict-memory-safety.md)
