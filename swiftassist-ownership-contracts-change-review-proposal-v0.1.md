# SwiftAssist Ownership Contracts and Ownership Change Review

Repository-grounded implementation proposal for declaring, inspecting, and
reviewing repository ownership architecture

- **Status:** implemented and dogfooded in the working tree on 9 August 2026
- **Proposal version:** 0.1
- **Date:** 9 August 2026
- **Product:** SwiftAssist 3 and later
- **Repository:** `thomasaiwilcox/SwiftAssist`
- **Repository baseline:** `aff9e3379b55ede7c7f5dd3c29153f86569b43f2`
- **Baseline description:** `Merge pull request #5 from thomasaiwilcox/codex/swiftassist-dogfooding`
- **Product version at baseline:** `3.0.0`
- **Swift package contract at baseline:** Swift tools 6.0, macOS 15+
- **Capability:** Ownership and Memory Engineering
- **Recommended feature name:** Ownership Contracts and Ownership Change Review
- **Initial proving environment:** SwiftAssist
- **Later proving environment:** an explicitly authorised, pinned Northstar repository
- **New feature authority:** read-only inspection and policy-backed review
- **Source mutation:** only through the existing `transform plan` / `transform apply` boundary

> **Implementation authority.** This document proposes an extension to the
> implemented [Ownership and Memory Engineering](Documentation/OwnershipMemory.md)
> capability. Current executable behavior is defined by the code and generated
> references at the baseline above. Statements under **Current repository
> truth** describe behavior at the proposal baseline. The required schema,
> architecture, delivery, and acceptance sections are the implementation
> contract used by the completed work.
> A contract finding grants no transformation authority.

> **Implementation note.** Phases 0 through 4 are implemented. Phase 5 was
> evaluated and deliberately admitted no new automatic recipe: ownership
> modifiers, capture choices, noncopyable conversions, and lifecycle redesigns
> remain semantic decisions behind the existing transformation boundary.

---

## 1. Executive decision

SwiftAssist should add first-class repository ownership contracts and ownership
change review by extending the existing Ownership and Memory Engineering
subsystem.

An ownership contract records repository intent that Swift's compiler cannot
infer, including:

- which component is intended to own a value, service, task, or resource;
- whether ownership is unique, shared, transferred, borrowed, lifecycle-owned,
  repository-rooted, or external;
- whether a subject may escape into stored state, an escaping closure, a task,
  actor-isolated state, global storage, Objective-C, or an unsafe boundary;
- which owner or terminal operation bounds a lifecycle;
- which public ownership conventions are required in a protected repository
  region; and
- which compiler-ownership or runtime-memory evidence a sensitive change must
  carry.

The compiler remains responsible for language legality, exclusivity,
noncopyability, and lifetime checking. SwiftAssist should determine whether the
repository still follows the ownership architecture it explicitly declared.

The feature must not create:

- another repository parser;
- another ownership graph or snapshot type;
- another top-level review family;
- another compiler-ownership or runtime-memory evidence format;
- another generic source-write command; or
- a confidence or memory-quality score.

The implementation should extend these existing surfaces:

```text
MemoryPolicy schema 1
        │
        └── schema 2 documents + backward-compatible normalization
                         │
WorkspaceSnapshot ───────┤
        │                │
        ▼                ▼
OwnershipMemorySnapshot + normalized contracts + signatures + evaluations
        │
        ├── inspect ownership / retention / memory
        ├── inspect context
        └── review memory
                 │
                 ▼
      existing transform plan / apply
                 │
                 ▼
      existing TransformationProofBundle
```

The initial contract-specific release is read-only. Existing admitted
ownership-memory recipes remain available under their current authority, but a
new ownership-contract finding must not make any recipe automatic or callable.

The first implementation should deliver, in order:

1. schema-2 ownership contracts and ownership zones with strict schema-1
   compatibility;
2. read-only ownership signatures and bounded ownership context; and
3. ownership-aware baseline/candidate memory review.

Do not begin by adding automatic ownership transformations.

---

## 2. Current repository truth

This proposal is grounded in the implementation at the pinned baseline, not
only in the input draft.

### 2.1 Product and module identity

The Swift package is named `SwiftAssist`. Its primary public products are
`swiftassist`, `SwiftAssistCore`, `swiftassist-lsp`, and `SwiftAssistPlugin`.
Compatibility products retain the StrictSwift names. Source directories also
retain compatibility-era names:

```text
Sources/StrictSwiftCore/    # module SwiftAssistCore
Sources/StrictSwiftCLI/     # executable swiftassist
Sources/StrictSwiftLSP/     # executable swiftassist-lsp
```

New public formats, types, and command documentation should use SwiftAssist
names. Compatibility paths and products remain governed by the existing v3
migration contract.

### 2.2 Implemented foundations

| Foundation | Current implementation | Consequence for this proposal |
| --- | --- | --- |
| Immutable repository snapshot | `WorkspaceSnapshot`, `WorkspaceLoader`, `SourceDocumentIndex` | Reuse discovery, parsing, source hashes, topology, and source roles |
| Ownership projection | `OwnershipMemorySnapshot`, `OwnershipMemorySnapshotBuilder`, `OwnershipMemorySyntaxCollector` | Add contracts, signatures, and evaluations to this projection; do not add `OwnershipContractSnapshot` |
| Typed identities | `OwnershipIdentity`, `OwnershipIdentityKind`, source hashes, optional declaration USRs | Resolve contracts with the strongest available identity and preserve ambiguity |
| Ownership graph | `OwnershipNode`, `OwnershipEdge`, `OwnershipEdgeKind`, indexed traversal | Reuse current edge kinds before adding narrowly required new kinds |
| Evidence completeness | `OwnershipEvidenceCompleteness`, `WorkspaceCapabilityStatus`, `EvidenceLimitation` | Preserve independent identity, lifecycle, compiler, and runtime limitations |
| Source inspection | `inspect ownership`, `retention`, and `memory` | Extend existing packets and commands |
| Compiled inspection | `inspect copies`, `allocation`, and `unsafe-boundaries` | Reuse compiler-ownership evidence; do not reinterpret syntax as compiled facts |
| Repository policy | `MemoryPolicy`, `LoadedMemoryPolicy`, `MemoryPolicyLoader` | Add schema 2 and normalization while preserving schema-1 behavior |
| Memory review | `MemoryReviewEngine`, `MemoryReviewReport`, `MemoryReviewFinding` | Add contract and signature dimensions to `review memory` |
| Agent context | `ContextAnalyzer`, `ContextPacket`, `inspect context` | Add a compact ownership section when a policy intersects the subject |
| Bounded output | `BoundedReportWriter` and SHA-256-addressed report artifacts | Keep agent and JSON output bounded and persist complete overflow |
| Governed mutation | `TransformationEngine`, typed intents, schema-3 plans, recipe verification, atomic publication | No contract may bypass or broaden this boundary |
| Durable transformation proof | `TransformationProofBundle` | Link ownership review evidence to this proof; do not invent a second publication proof |

The operational ownership-memory contract is documented in:

- [OwnershipMemory.md](Documentation/OwnershipMemory.md);
- [MemoryPolicy.md](Documentation/MemoryPolicy.md);
- [CompilerOwnershipEvidence.md](Documentation/CompilerOwnershipEvidence.md);
- [RuntimeMemoryEvidence.md](Documentation/RuntimeMemoryEvidence.md); and
- [QualityGovernance.md](Documentation/QualityGovernance.md).

Registry contents and counts must continue to be generated from the executable:

```bash
swiftassist rules --domain ownership-memory --format markdown
swiftassist transform recipes --domain ownership-memory --format markdown
swiftassist scenarios list --domain ownership-memory --format markdown
```

### 2.3 Current policy contract

`MemoryPolicy.currentSchemaVersion` is currently `1`. The strict loader:

- discovers `.swiftassist/memory.yml`, `.swiftassist/memory.yaml`, then the
  compatibility `.strictswift` paths;
- confines an explicit policy path to the repository root;
- bounds policy input to the shared control-document limit;
- rejects unknown YAML keys before Codable decoding;
- validates IDs, duplicates, bounds, dates, and required fields; and
- records the SHA-256 of the exact policy bytes in inspection and review.

Schema 1 has these sections:

- `strictMemorySafety`;
- `hotPaths`;
- `lifecycles`;
- `uniqueResources`;
- `caches`; and
- `runtimeBudgets`.

Lifecycle declarations currently become `LifecycleRoot` values. The remaining
sections are evaluated directly by `MemoryReviewPolicyEvaluator`; they are not
normalised into a common ownership-contract representation.

### 2.4 Current ownership snapshot

`OwnershipMemorySnapshot` currently contains:

- exact source and topology SHA-256 identities;
- deterministically ordered nodes and edges;
- lifecycle roots;
- capability statuses and limitations; and
- private indexes rebuilt after Codable decoding.

The syntax collector already represents explicit `borrowing`, `consuming`,
`inout`, `~Copyable`, `~Escapable`, `Span`, strong/weak/unowned captures,
stored tasks, cancellations, clearing, subscriptions, caches, and unsafe
pointer/buffer storage.

Several existing `OwnershipEdgeKind` cases are defined but not yet produced by
the syntax collector, including `returnsOwned`, `returnsBorrowed`, `aliases`,
`taskOwnedBy`, `resourceCreatedBy`, `resourceTerminatedBy`, `cacheRetains`, and
`unsafeScopeContainedBy`. The implementation should define and test their
direction and provenance before adding overlapping names.

Build-free identity is structural and source-hash-bound. A
`WorkspaceEvidenceOverlay` can add declaration USRs and capability status, but
it does not currently carry a general semantic call graph or resolved alias
relations. The ordinary workspace reports semantic and compiler-index
capabilities as unavailable.

### 2.5 Current inspection and context limitations

`inspect ownership` and `inspect retention` currently pass only lifecycle roots
and a policy path/hash reference into the snapshot. They do not expose the
applicable lifecycle, resource, cache, or hot-path declarations as evaluated
contracts.

`inspect memory` joins source relationships with optional
`CompilerOwnershipEvidenceStore` and `RuntimeMemoryEvidenceStore` values. It
keeps those evidence layers separate and explicitly states that an unpaired
inspection establishes no performance benefit.

`inspect context` currently returns source impact, an excerpt, applicable
recipe candidates, review policy, feature specification, and accepted change
reviews. It does not include `.swiftassist/memory.yml` or ownership constraints.

`ImpactAnalyzer` currently reports source-index references, construction sites,
conformers, switches, tests, and representation candidates. Those relationships
are syntax-derived and intentionally conservative or not proven complete. They
must not be relabelled as resolved ownership impact.

### 2.6 Current memory review limitations

`MemoryReviewEngine` currently:

- resolves a local Git baseline or explicit before-directory without fetching;
- loads one candidate memory policy;
- loads independent baseline/candidate compiler-ownership and runtime-memory
  evidence pairs when supplied;
- builds baseline and candidate ownership snapshots;
- compares ownership edges, static cycle candidates, compiler sites, runtime
  metrics, unsafe sites, and current schema-1 policy requirements; and
- fails only for a gateable `failed` finding.

Two gaps matter for this proposal:

1. The same candidate policy is currently applied to both source snapshots.
   The baseline policy document is not loaded, and policy-only changes are not
   part of `changedPaths` because `WorkspaceSnapshot` contains Swift sources.
2. Ownership edge deltas are keyed by qualified display names and edge kind.
   This is useful structural inventory, but it is not a semantic alias or
   call-site comparison when declaration identity is incomplete.

Schema-2 contract review must address both gaps explicitly.

### 2.7 Current review vocabulary

`MemoryReviewOutcome` currently contains `passed`, `failed`, `advisory`, and
`unassessable`. This proposal retains those values. “Unproven” may appear in
human explanations, but a memory-review result that cannot be established
should be encoded as `unassessable` or as an explicit limitation rather than by
adding an overlapping outcome.

Memory-review finding IDs are currently string literals in the evaluator. They
are not entries in `RuleRegistry`. New contract review findings are review
findings, not analysis rules. Phase 0 should introduce a validated
`MemoryReviewFindingCatalog` or equivalent immutable constants and duplicate-ID
tests before allocating the final IDs described later in this proposal.

### 2.8 Current transformation boundary

Ownership-memory applying recipes already include narrow operations such as
`enable-strict-memory-safety@1`, `reserve-collection-capacity@1`,
`clear-transient-storage-at-lifecycle@1`, `bound-cache-storage@1`, and
`establish-task-ownership@2`. Other ownership recipes, including
`adopt-ownership-parameter-contract@1` and
`adopt-noncopyable-resource@1`, are deliberately read-only admission
milestones.

This proposal does not revoke existing authority and does not promote any
milestone. Contract findings remain read-only inputs. A later recipe must still
be admitted through the current registry, trust, intent, plan, verification,
and atomic apply machinery.

---

## 3. Problem statement

Swift can determine whether a program obeys the language's ownership rules. It
cannot determine whether a repository still follows its chosen product
lifecycle.

For example:

```swift
final class ImportViewModel {
    private var importTask: Task<Void, Never>?

    func beginImport() {
        importTask = Task {
            await performImport()
        }
    }
}
```

The compiler can check syntax, concurrency, isolation, and language ownership.
It cannot decide:

- whether `ImportViewModel` should own the task;
- whether the task should retain the view model;
- whether replacement must cancel the previous task;
- which success and failure paths clear the handle;
- whether buffers captured by the task may survive until termination; or
- whether this lifecycle differs from repository intent.

The same problem appears around transactions, file and process handles,
observers, subscriptions, closure captures, actor transfers, caches,
application services, large values, noncopyable resources, unsafe buffers, and
public ownership conventions.

Without a durable contract, repositories experience:

1. **Ownership drift:** an intentionally single-owner service acquires
   incidental owners.
2. **Lifecycle drift:** creation paths grow while cancellation, clearing, or
   terminal paths disappear.
3. **Resource drift:** a unique resource escapes through storage, a closure, a
   task, or an external boundary.
4. **API drift:** an API begins consuming, storing, returning, or escaping a
   value differently.
5. **Performance drift:** protected code gains compiler-surviving copies, ARC
   sites, boxes, contexts, or allocations.
6. **Agent drift:** generated code compiles and passes tests while violating
   repository-specific lifetime assumptions.
7. **Decision loss:** the reason for an ownership design disappears from
   durable repository knowledge.

SwiftAssist should turn selected ownership intentions into explicit,
evidence-bound repository contracts.

---

## 4. Product thesis and scope

The engineer or coding agent makes semantic ownership decisions. SwiftAssist
should expose affected relationships, compare before and after state, require
declared evidence, refuse unsupported conclusions, and preserve the resulting
review record.

### 4.1 Included

The complete capability should include:

- schema-2 ownership contracts;
- ownership zones for gradual adoption;
- normalized schema-1 lifecycle and resource declarations;
- derived callable ownership signatures;
- alias and escape relationships with explicit provenance;
- task, closure, service, and unique-resource ownership;
- ownership-signature and contract change review;
- resolved call-site impact only when typed semantic evidence exists;
- separate conservative name matches when it does not;
- compiler-ownership and runtime-memory joins under their current evidence
  contracts;
- compact ownership context for coding agents; and
- a durable ownership change record linked to existing review and
  transformation proof artifacts.

### 4.2 Explicit non-goals

The feature must not claim to:

- replace Swift's ownership checker;
- implement Rust's borrow checker;
- prove arbitrary reference lifetimes;
- prove a source cycle is a runtime leak;
- prove absence of use-after-free in unsafe code;
- infer product lifecycle policy from source shape;
- automatically choose strong, weak, or unowned capture;
- automatically add `borrowing` or `consuming`;
- automatically convert classes to structs;
- automatically make a type `~Copyable`;
- eliminate ARC or optimise every API;
- assign a universal ownership or memory score;
- see through every Objective-C, reflection, C, or framework boundary;
- make incomplete semantic impact look resolved; or
- enforce repository-wide strictness without explicit adoption.

An omitted or `unspecified` contract is not a violation.

---

## 5. Authority and evidence model

### 5.1 Authority

| Operation | Source-write authority |
| --- | --- |
| Load or validate memory policy | None |
| Build an ownership-memory snapshot | None |
| Inspect ownership, retention, memory, signatures, or context | None |
| Review ownership and memory changes | None |
| Emit review or proof-reference artifacts under `.swiftassist` | None over product source |
| Produce LSP, SARIF, or Xcode diagnostics | None |
| SwiftPM/Xcode build plugin analysis | None |
| `transform plan` | Writes plan artifacts only |
| `transform apply` | Sole generic product-source write boundary |

No policy field, finding, review result, or proof reference may invoke a recipe
or authorize source mutation.

### 5.2 Evidence ladder

| Layer | May establish | Must not claim |
| --- | --- | --- |
| Syntax | Explicit modifiers, capture lists, stored declarations, task forms, and source-visible lifecycle operations | Semantic declaration identity, complete call impact, compiled operations, or runtime lifetime |
| Structural index | Bounded name-derived repository relationships within the exact parsed source set | Resolved semantic identity or complete references |
| Semantic/compiler index | Declaration identity and resolved relationships within recorded coverage | Compiler-surviving ownership operations or runtime behavior |
| Compiler ownership | Copy, destroy, ARC, borrow, consume, box, context, allocation, and unsafe sites for one exact build | Execution frequency, peak footprint, or user-visible benefit |
| Runtime memory | Scenario-bound samples, outcomes, and retained-root observations | Universal behavior outside the recorded scenario |
| Repository policy | Intended owners, escapes, transfers, lifecycles, zones, and budgets | What source, compiler, or runtime actually does |
| Governed proof | One exact plan passed its declared checks and publication contract | Correctness or performance beyond those checks |

Completeness remains multidimensional. SwiftAssist must not emit a confidence
percentage.

### 5.3 Gate preconditions

A contract finding may gate only when all of these are true:

1. an explicit candidate policy requirement applies;
2. the subject is resolved strongly enough for that exact claim;
3. every evidence capability required by the claim is current and sufficiently
   complete;
4. source, policy, producer, and artifact hashes match;
5. baseline and candidate evidence are comparable when a delta is evaluated;
6. the contract defines a deterministic failure condition; and
7. no dynamic or external boundary invalidates the conclusion.

Syntax-unique identity can support a syntax-only policy check. Cross-file
aliasing, resolved call impact, actor transfer, or framework escape requires
stronger evidence. Ambiguity is `unassessable`, never gateable.

---

## 6. Required policy schema 2

Schema 2 should extend `.swiftassist/memory.yml`. Schema 1 must remain readable
with semantically identical behavior.

### 6.1 Compatibility architecture

Do not change `MemoryPolicy.currentSchemaVersion` to `2` while retaining the
current equality-only loader. Implement schema dispatch deliberately:

1. parse the bounded YAML root only far enough to obtain `schema` and `format`;
2. choose schema-specific allowed-key tables;
3. decode a schema-specific document type;
4. validate that document strictly; and
5. normalize schema 1 or schema 2 into one immutable
   `NormalizedMemoryPolicy`.

Recommended types:

```swift
MemoryPolicyV1Document
MemoryPolicyV2Document
NormalizedMemoryPolicy
LoadedMemoryPolicy
```

If preserving the public `MemoryPolicy` type is required for source
compatibility, it may remain the schema-facing aggregate, but
`LoadedMemoryPolicy` should expose a normalized representation in addition to
the exact source document. Existing schema-1 callers and tests must continue to
observe the current defaults.

`LoadedMemoryPolicy` should retain:

- `sourceURL`;
- `sourceSHA256`, computed from exact bytes as today;
- `normalizedSHA256`, computed from deterministic sorted-key canonical JSON;
- `sourceSchemaVersion`; and
- the normalized contract registry.

The existing `memoryPolicySHA256` meaning must not silently change. In a
schema-2 memory-review report it should remain the candidate exact-byte hash,
with separately named baseline and normalized hashes.

### 6.2 Representative schema-2 document

```yaml
schema: 2
format: swiftassist-memory-policy

ownershipZones:
  - id: persistence-resources
    paths:
      - Sources/Persistence/**
    mode: resource-strict
    requirements:
      explicitPublicAPIConventions: required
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
      kind: type
    model: unique
    transfer:
      mode: operation-only
      operations:
        - Persistence.TransactionCoordinator.begin
        - Persistence.TransactionCoordinator.finish
    escape:
      storedProperty: declared-only
      storedClosure: forbidden
      escapingCallback: forbidden
      unstructuredTask: forbidden
      detachedTask: forbidden
      actorState: declared-only
      globalStorage: forbidden
      cache: forbidden
      objectiveC: forbidden
      unsafeBoundary: forbidden
    lifetime: explicit-terminal-operation

  - id: task-repository-root
    subject:
      module: Domain
      symbol: TaskRepository
      kind: type
    model: repository-root
    lifetime: application
    permittedOwners:
      - App.NorthstarApplication
      - App.DependencyContainer
    forbiddenOwners:
      - Features.TaskRowViewModel

  - id: save-transaction-parameter
    subject:
      module: Domain
      symbol: TaskRepository.save
      kind: parameter
      parameter: transaction
    model: unique
    transfer:
      mode: required
    escape:
      storedProperty: forbidden
      storedClosure: forbidden
      unstructuredTask: forbidden
      detachedTask: forbidden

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
```

The example illustrates shape. The normative decoder must use typed finite
vocabularies and reject every unknown key or unsupported combination.

### 6.3 Contract subjects

`OwnershipContractSubject` should support:

- `type`;
- `stored-property`;
- `callable`;
- `parameter`;
- `result`;
- `task`;
- `closure`;
- `resource`; and
- `service`.

A subject selector should contain:

- required `module` and `symbol`;
- required `kind`;
- optional `target`;
- required `parameter` only for parameter subjects;
- optional exact declaration signature for overload disambiguation; and
- optional declaration USR when policy intentionally requires semantic
  identity.

The loader validates shape but does not pretend to resolve the subject. The
contract resolver binds it independently against the baseline and candidate
snapshots. Zero or multiple matches produce a typed unresolved evaluation.

Current ownership parameter nodes contain a structural syntax suffix in their
qualified name. Policy must never require users to copy that suffix. Parameter
subjects should resolve through the enclosing callable plus parameter name or
label.

### 6.4 Ownership models

The initial finite vocabulary should be:

| Model | Meaning |
| --- | --- |
| `unique` | One logical owner at a time; transfer is governed separately |
| `shared` | Multiple strong owners are intentional |
| `borrowed-view` | The subject observes backing storage and must not outlive the declared owner |
| `lifecycle-owned` | A named owner governs creation, cancellation, clearing, or termination |
| `repository-root` | Application, scene, document, or process lifetime retention is intentional |
| `external` | Ownership is controlled by a declared framework, C, Objective-C, or other boundary |
| `unspecified` | No ownership assertion; inspection remains advisory |

`unspecified` must not be converted into a coverage failure unless an explicit
zone requires a contract for that subject class.

### 6.5 Transfer policy

Use a typed object rather than free-form strings:

```yaml
transfer:
  mode: operation-only
  targets: []
  operations:
    - Persistence.TransactionCoordinator.finish
```

The permitted `mode` values are `forbidden`, `permitted`, `required`,
`target-only`, `operation-only`, and `external`.

Validation rules:

- `target-only` requires non-empty unique `targets` and forbids `operations`;
- `operation-only` requires non-empty unique `operations` and forbids
  `targets`;
- `forbidden`, `permitted`, `required`, and `external` forbid both lists;
- `external` requires either an external model or an escape channel declared
  external; and
- contradictory specialized and general policies are rejected during
  normalization.

### 6.6 Escape policy

The fixed escape channels should be:

- `storedProperty`;
- `storedClosure`;
- `escapingCallback`;
- `unstructuredTask`;
- `detachedTask`;
- `actorState`;
- `globalStorage`;
- `cache`;
- `objectiveC`;
- `unsafeBoundary`; and
- `continuation`.

Each channel accepts one of:

- `unspecified`;
- `permitted`;
- `forbidden`;
- `declared-only`; or
- `external`.

Missing keys normalize to `unspecified`, not `permitted` or `forbidden`.
`declared-only` means that an observed escape must be connected to another
resolved lifecycle, owner, resource, cache, or boundary declaration.

### 6.7 Lifetime and owner policy

The initial lifetime categories should be:

- `lexical`;
- `call`;
- `task`;
- `owner`;
- `scene`;
- `document`;
- `application`;
- `process`;
- `explicit-terminal-operation`;
- `external`; and
- `unknown`.

These are repository policy categories, not compiler lifetime proofs.

Contracts may also contain `permittedOwners` and `forbiddenOwners`. Those are
qualified symbol selectors. A resolved forbidden owner is gateable only when
the retaining relation is resolved strongly enough for that claim. A
source-shape candidate remains advisory.

### 6.8 Ownership zones

Zones use normalized, repository-relative glob patterns. Extract or reuse a
shared anchored path-pattern implementation rather than copying the private
regex conversion currently used by change-review feature scope.

Modes must normalize into explicit requirements:

| Mode | Normalized behavior |
| --- | --- |
| `arc-normal` | Contracts optional; uncontracted observations advisory |
| `ownership-aware` | Ownership-signature and escape changes are reported; no absence gate unless explicitly strengthened |
| `resource-strict` | Unique-resource declarations and terminal contracts required; prohibited resolved aliases and escapes gate |
| `lifetime-strict` | Stored task/closure ownership and declared-only escape channels require contracts; incomplete identity abstains |
| `unsafe-isolated` | Changed unsafe scope requires current compiler-ownership evidence and every observed unsafe site must remain inside an accepted boundary |

An optional `requirements` mapping may strengthen the mode with fixed fields
such as:

- `explicitPublicAPIConventions: required`;
- `taskOwnershipDeclarations: required`;
- `compilerOwnershipEvidenceOnChange: required`; and
- `runtimeScenarioOnChange: SCENARIO-ID`.

Overrides may strengthen but must not weaken mode defaults. Contradictory or
unknown requirements are rejected.

### 6.9 Normalizing specialized declarations

Schema-1 and schema-2 specialized declarations remain ergonomic and
first-class. Normalize them as follows:

- `lifecycles` contributes a `lifecycle-owned` contract and lifecycle root;
- `uniqueResources` contributes a `unique` contract, transfer policy, and
  terminal-operation requirements;
- `caches` contributes intentional shared retention with count/cost/eviction
  bounds;
- `permittedUnsafeBoundaries` contributes an external/unsafe boundary; and
- `hotPaths` remains primarily an evidence and budget contract rather than
  being forced into an ownership model.

If a general and specialized declaration select the same subject, normalize
them into one effective contract:

- identical or disjoint requirements merge;
- contradictions fail policy loading;
- `contributingPolicyIDs` preserve every source declaration; and
- evaluation emits one finding per effective requirement, not duplicate
  general and specialized findings.

Existing lifecycle, resource, and cache review tests must remain semantically
equivalent under schema 1.

### 6.10 Strict decoding and canonical identity

Schema 2 must reject:

- unknown keys at every level;
- duplicate zone or contract IDs;
- duplicate normalized subject scopes where requirements conflict;
- invalid subject shapes or parameter selectors;
- unknown models, modes, channels, dispositions, or lifetime categories;
- impossible transfer-policy combinations;
- external declarations without an explicit external boundary;
- absolute, escaping, empty, or malformed zone paths;
- duplicate owners, operations, or targets;
- unresolved references where the document itself names a missing contract ID;
- contradictory general and specialized declarations; and
- any policy size or string bound exceeding existing structured-document
  limits.

Resolution against a repository is not a decoding error. It becomes a typed
contract evaluation with recorded identity completeness.

Canonical normalized output must be deterministic across YAML key order and
repository traversal order. Both exact-byte and normalized hashes appear in
inspection and review artifacts.

---

## 7. Ownership signatures and snapshot integration

### 7.1 One snapshot

The implementation must keep one ownership projection:

```text
WorkspaceSnapshot
        │
        ▼
OwnershipMemorySnapshot
  + normalized contract references
  + ownership signatures
  + contract evaluations
```

Do not add `OwnershipContractSnapshot`.

Extend `OwnershipMemorySnapshotBuilder.build` with defaulted inputs so existing
rule and transformation callers continue to build a policy-free snapshot. A
recommended shape is:

```swift
build(
    from workspace: WorkspaceSnapshot,
    overlay: WorkspaceEvidenceOverlay = .empty,
    lifecycleRoots: [LifecycleRoot] = [],
    contracts: OwnershipContractRegistry = .empty
) -> OwnershipMemorySnapshot
```

The snapshot's custom Codable implementation should decode newly added arrays
with empty defaults so older serialized fixtures remain readable if that
compatibility is required.

### 7.2 Recommended immutable models

Add the smallest coherent set of models under
`Sources/StrictSwiftCore/Workspace/OwnershipMemory`:

```text
OwnershipContractRegistry
NormalizedOwnershipContract
OwnershipContractOrigin
OwnershipContractSubject
OwnershipContractResolution
OwnershipZone
OwnershipZoneMode
OwnershipZoneRequirements
OwnershipModel
OwnershipEscapeChannel
OwnershipEscapeDisposition
OwnershipEscapePolicy
OwnershipTransferMode
OwnershipTransferPolicy
OwnershipLifetimePolicy
OwnershipSignature
OwnershipSignatureComponent
OwnershipParameterConvention
OwnershipResultConvention
OwnershipEffect
OwnershipSignatureProvenance
OwnershipContractEvaluation
OwnershipContractEvaluationStatus
```

Keep review-only diff and finding models under
`Sources/StrictSwiftCore/Review/OwnershipMemory`.

### 7.3 Signature derivation

Derive `OwnershipSignature` for:

- explicitly contracted callables and parameters;
- changed callables in an ownership zone; and
- an explicitly inspected callable.

Do not derive repository-wide semantic effects eagerly when no caller requests
them.

Each parameter should distinguish at least:

- `explicit-borrowing`;
- `explicit-consuming`;
- `inout`;
- `implicit-default`;
- closure `nonescaping`;
- closure `escaping`; and
- `unknown` where parsing or identity is incomplete.

Do not rewrite `implicit-default` as an architectural `borrowed` assertion.
Swift syntax and repository intent are separate layers.

Result conventions should include:

- `owned` when established;
- `lifetime-view` for syntax-visible nonescapable/Span-style views;
- `ordinary` when no stronger convention is explicit; and
- `unknown` when unavailable.

Effects should include, when evidence supports them:

- stores parameter;
- returns parameter or derived view;
- captures parameter strongly, weakly, or unowned;
- transfers parameter to structured, unstructured, or detached task;
- transfers parameter to actor-isolated state;
- places parameter in global or cache storage;
- crosses Objective-C or unsafe boundary; and
- invokes a declared terminal operation.

### 7.4 Provenance per component

Every component must retain:

- value;
- provenance (`syntax`, structural index, semantic/index,
  `compiler-ownership`, or repository policy);
- source location or evidence site when one exists;
- identity completeness;
- lifecycle/effect completeness where relevant;
- supporting artifact SHA-256 identities; and
- a limitation when the conclusion is partial.

For example:

```text
parameter transaction
  convention: explicit-consuming
  provenance: syntax
  location: Sources/Domain/TaskRepository.swift:88

  terminal requirement: commit-or-rollback
  provenance: repository-policy
  contract: write-transaction

  actor transfer: unavailable
  provenance: semantic/index
  limitation: no resolved semantic relation overlay was supplied
```

Never collapse these values into one certainty score.

### 7.5 Signature comparison

`OwnershipSignatureDiff` should detect:

- explicit borrowing to consuming or the reverse;
- ordinary closure to `@escaping` or the reverse;
- new stored, captured, task, actor, global, cache, Objective-C, or unsafe
  effects;
- owned/ordinary result to lifetime view or the reverse;
- unique-resource transfer changes; and
- loss of a declared terminal effect.

Mere syntax change is reportable. It gates only when the candidate contract or
zone makes the exact change a deterministic violation.

---

## 8. Alias and escape graph evolution

Use the current `OwnershipNode`, `OwnershipEdge`, and indexes. Do not replace
the graph.

### 8.1 Reuse before extension

First define and produce the existing unused edge kinds where they match the
required semantics:

- `returnsOwned` and `returnsBorrowed`;
- `aliases` and `mutatesAfterAlias`;
- `taskOwnedBy`;
- `resourceCreatedBy` and `resourceTerminatedBy`;
- `cacheRetains`; and
- `unsafeScopeContainedBy`.

Document one direction for every edge. Tests should assert source and
destination roles, not only enum counts.

Add new edge kinds only for relationships not represented today, likely:

- `transfersToTask`;
- `transfersToActor`;
- `placesInGlobalStorage`;
- `crossesObjectiveC`; and
- `crossesUnsafeBoundary`.

Do not add synonyms such as `returns-view` when `vendsLifetimeView` or
`returnsBorrowed` already expresses the relationship.

### 8.2 Identity rules

Edges use the strongest available identity:

1. declaration USR or equivalent semantic identity within explicit coverage;
2. exact structural identity bound to module, path, source SHA-256, syntax
   path, and node kind;
3. conservative unresolved identity with an explicit limitation.

Display-name proximity is never semantic identity. Baseline/candidate diffs
should prefer stable semantic identities when available and otherwise compare
structural subjects with their completeness recorded.

### 8.3 Safe interpretation

The graph may report:

- a new retaining edge or closed static retaining path;
- a new task or closure capture;
- a resolved prohibited alias;
- a declared lifecycle path no longer observed;
- a resource crossing a forbidden boundary; or
- an unresolved external effect.

It must not report a source-only closed path as a proven leak, or an unresolved
name match as a resolved escape.

---

## 9. Contract evaluation

`OwnershipContractEvaluator` should be a pure, deterministic service over an
exact `OwnershipMemorySnapshot`, normalized contract registry, and optional
validated evidence overlay.

Recommended statuses:

- `satisfied`;
- `violated`;
- `unassessable`;
- `advisory`; and
- `not-asserted`.

An evaluation should contain:

- effective contract ID and contributing policy IDs;
- resolved subject identity, or every ambiguity candidate;
- the exact requirement evaluated;
- observed nodes, edges, signature components, or evidence facts;
- required and available capabilities;
- identity and lifecycle completeness;
- source and policy hashes;
- supporting artifact hashes; and
- a bounded explanation.

Evaluation should be independent of CLI output and memory-review exit status.
`MemoryReviewEngine` translates deterministic candidate violations into
`MemoryReviewFinding` values.

Specialized schema-1 checks should migrate behind this evaluator only when
their existing outcomes remain covered by compatibility tests. Cache budgets,
hot-path budgets, strict-memory-safety target evidence, and runtime budgets may
remain specialized evaluators because they are not merely ownership models.

---

## 10. Inspection and agent context

### 10.1 Command surface

Extend current commands:

```bash
swiftassist inspect ownership Persistence.WriteTransaction \
  --policy .swiftassist/memory.yml \
  --signature \
  --impact \
  --format agent

swiftassist inspect retention TaskImportViewModel \
  --policy .swiftassist/memory.yml \
  --max-depth 12 \
  --format agent

swiftassist inspect memory TaskImportPipeline \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --runtime-memory-evidence .swiftassist/runtime-memory.json \
  --policy .swiftassist/memory.yml \
  --format agent

swiftassist inspect context TaskImportPipeline \
  --format agent
```

Add `--signature` and `--impact` to `inspect ownership`. Applicable contracts
and evaluations should be included whenever a policy is loaded; a separate
`--contracts` flag is unnecessary.

`inspect context` should discover the memory policy through
`MemoryPolicyLoader`. If an explicit override is needed, name it
`--memory-policy` to avoid collision with the existing review policy in the
governed context envelope.

### 10.2 Ownership inspection packet

Version the ownership inspection packet when adding:

- applicable normalized contracts;
- contract resolutions and evaluations;
- an optional derived signature;
- an optional `ImpactPacket`;
- exact and normalized policy hashes; and
- capability-specific limitations.

Default output should remain compact. Optional signature and impact sections
should be omitted unless requested.

### 10.3 Resolved versus conservative impact

An ownership impact section must separate:

- `resolvedCallSites` with semantic identity and coverage;
- `resolvedRequirements` and conforming implementations;
- `possibleNameMatches` from `SourceDocumentIndex`; and
- unavailable dimensions with reasons.

The current rule-specific `CompilerResolvedCallArtifact` is not a general
repository call graph. Do not silently reuse it outside its declared coverage.
Before resolved ownership call impact can ship, general semantic relations must
be added to the existing compiler/semantic evidence path or to a versioned
`WorkspaceEvidenceOverlay` input. Do not create an ownership-only semantic
manifest.

Until that prerequisite exists, resolved call-site impact is unavailable and
syntax index matches remain conservative. This limitation does not block
syntax-derived signatures or contract evaluation that needs only exact source
constructs.

### 10.4 Ownership context section

When the selected subject intersects a contract or zone, `ContextPacket`
should include a compact section such as:

```text
OWNERSHIP CONTEXT
Contracts:
  write-transaction — unique
  task-import — lifecycle-owned

Required owners and lifetimes:
  WriteTransaction — explicit terminal operation
  importTask — owned by TaskImportViewModel

Forbidden escapes:
  WriteTransaction -> stored closure
  WriteTransaction -> detached task

Lifecycle:
  importTask replacement: cancel-before-replace
  cancellation: cancelImport, deinit
  clearing: importFinished, importFailed

Required evidence on change:
  compiler ownership: required
  runtime scenario: import-10000

Limitations:
  semantic call impact unavailable
```

Adding this field should version `ContextPacket` and the governed context
envelope. Existing review policy, feature specification, accepted review, and
recipe-candidate behavior must remain intact.

---

## 11. Ownership-aware memory review

The user-facing review remains:

```bash
swiftassist review memory ...
```

Do not add `review ownership` as a parallel engine.

### 11.1 Baseline and candidate policy comparison

Schema-2 review must load two policy states:

1. the candidate policy selected by `--policy` or normal discovery; and
2. the baseline policy at the same normalized repository-relative path, if it
   exists in the baseline.

If the baseline policy is absent, record an explicit absent state. If it is
present, load it through the same schema-specific strict decoder. Never apply
candidate policy bytes and call that a baseline policy comparison.

The candidate policy remains the authority for candidate gates. The baseline
policy exists to report contract adoption, removal, and modification. A policy
change alone should appear in review even when no Swift source changed.

The report should bind:

- baseline and candidate exact policy SHA-256;
- baseline and candidate normalized policy SHA-256;
- source schema versions;
- normalized contract additions, removals, and modifications; and
- zones added, removed, or changed.

A contract change is not automatically a failure. Candidate contract
violations and zone coverage requirements determine gates. Contract removal is
advisory unless a candidate zone requires coverage.

### 11.2 Report schema

Version `MemoryReviewReport` to schema 2 and retain the current format
identifier unless compatibility requires a new one.

Add independent dimensions for:

1. policy and contract delta;
2. contract resolution and coverage;
3. contract evaluation;
4. ownership-signature delta;
5. ownership edge and escape delta;
6. lifecycle delta;
7. unique-resource delta;
8. compiler-ownership delta;
9. runtime-memory delta; and
10. evidence and comparability limitations.

Do not collapse those dimensions into a score.

### 11.3 Review behavior

Potential gateable outcomes include:

- a candidate unique-resource contract is violated by a resolved prohibited
  alias;
- a resolved forbidden escape is introduced;
- a required explicit public parameter convention is absent or changed;
- a declared lifecycle cancellation, clearing, consumer, or replacement path
  disappears;
- a declared terminal operation or destruction fallback disappears;
- a forbidden owner begins retaining a subject under sufficient identity;
- a protected zone changes without its required evidence;
- a compiler-ownership budget is exceeded under comparable evidence;
- a runtime-memory budget is exceeded under comparable evidence; or
- a permitted unsafe boundary expires or a compiler-observed site falls outside
  it.

These remain advisory unless an explicit candidate contract strengthens them:

- undeclared strong references in `arc-normal` or `ownership-aware` zones;
- static cycle candidates;
- large captures;
- unprotected ARC or allocation growth;
- cache-like storage without a cache contract;
- possible name matches under incomplete identity;
- a new Objective-C crossing without a forbidding contract; and
- runtime observations outside declared budgets.

These are `unassessable` and non-gateable:

- ambiguous subject identity;
- unavailable semantic relation coverage for a semantic claim;
- stale compiler evidence;
- incomparable compiler configurations;
- mismatched runtime fixtures or environments;
- an Objective-C or dynamic boundary that prevents tracing; and
- any conclusion that requires undeclared product intent.

Missing or incomparable evidence remains a gateable `failed` finding only when
an explicit policy requires that evidence for the changed scope, matching
current memory-review behavior.

### 11.4 Ownership-signature impact

For every changed contracted or zone-selected callable, report:

- before and after signatures;
- changed components with provenance;
- resolved call sites when typed semantic coverage exists;
- possible source-index name matches separately;
- protocol requirements and conformers only at their actual completeness; and
- call sites that syntactically use a value after a newly consuming call as a
  lead unless semantic identity makes the relationship exact.

Never report `8 resolved call sites` from `SourceDocumentIndex.references(to:)`
alone.

### 11.5 Findings and locations

Introduce an immutable memory-review finding catalog. Conceptual families are:

- contract unresolved;
- ownership model violated;
- owner policy violated;
- transfer policy violated;
- forbidden escape introduced;
- external boundary undeclared;
- zone requirement violated;
- parameter convention changed;
- result convention changed;
- closure escape changed;
- storage, task, or actor effect introduced;
- lifecycle drift;
- unique-resource drift;
- required evidence missing;
- evidence stale or incomparable; and
- runtime scenario mismatch.

Final IDs should be kebab-case and validated for uniqueness. They should not be
added to `RuleRegistry` unless a separate standalone rule is also implemented.

Add an optional exact source location to `MemoryReviewFinding`. Human, JSON,
and agent output are required for the initial release. SARIF and Xcode
diagnostics may be added only for findings with an exact location. Repository-
level policy or evidence limitations must remain report entries rather than
misleading source diagnostics.

---

## 12. Ownership change proof records

The repository already emits `TransformationProofBundle` after verified apply.
Do not replace or duplicate that publication proof.

A later `OwnershipChangeProofRecord` should be a compact audit envelope that
references existing artifacts by SHA-256:

```text
schema: 1
format: swiftassist-ownership-change-proof

intentID
contractIDs
baselinePolicySHA256
candidatePolicySHA256
baselineSourceSnapshotSHA256
candidateSourceSnapshotSHA256
memoryReviewSHA256
compilerOwnershipEvidenceSHA256[]
runtimeMemoryEvidenceSHA256[]
transformationPlanSHA256?
transformationProofSHA256?
decisionReferences[]
limitations[]
outcome
```

Rules:

- a review-only record may omit plan and transformation proof;
- an applied-change record must reference a passing, schema-valid
  `TransformationProofBundle` whose source hashes match;
- evidence is referenced, not copied or reinterpreted;
- exact review and policy bytes remain content-addressed;
- the record claims only that the linked checks passed; and
- emitting the record grants no new authority.

This is Phase 4 work, not part of the first implementation slice.

---

## 13. Transformation policy

The ownership-contract feature is initially read-only. It must not
automatically:

- add `borrowing` or `consuming`;
- make a type `~Copyable`;
- change strong, weak, or unowned capture;
- convert a reference type to a value type;
- introduce custom copy-on-write storage;
- replace pointer APIs with lifetime views;
- move values across actors;
- restructure task or resource ownership; or
- update source merely because a contract failed.

Existing admitted recipes retain their current behavior. Existing read-only
milestones should receive richer context rather than parallel replacements.
For example, a future applying ownership-parameter recipe should evolve the
current `adopt-ownership-parameter-contract@1` admission path through a new
version only after:

- exact callable and parameter identity;
- explicit semantic decisions;
- resolved call-site impact;
- toolchain compatibility;
- behavior and compilation verification;
- ownership review of the shadow workspace;
- declared diff and idempotence proof; and
- recipe admission under the current trusted registry.

No finding may select the decision or recipe version on the user's behalf.

---

## 14. Implementation map

### 14.1 Existing files to extend

```text
Sources/StrictSwiftCore/Review/OwnershipMemory/MemoryPolicy.swift
  schema dispatch, v2 DTOs, normalization, exact/canonical hashes

Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipMemoryModels.swift
  snapshot fields, contract/signature/evaluation models or shared references

Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipMemorySnapshotBuilder.swift
  contract registry input, signature derivation, evaluation composition

Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipMemorySyntaxCollector.swift
  narrowly required signature/effect edges with provenance

Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipMemoryInspector.swift
  contract evaluation and optional signature/impact sections

Sources/StrictSwiftCore/Workspace/OwnershipMemory/MemoryInspector.swift
  evidence-enriched signatures and policy scope

Sources/StrictSwiftCore/Workspace/ContextAnalyzer.swift
  compact ownership context section

Sources/StrictSwiftCore/Workspace/ImpactAnalyzer.swift
  composition only; do not upgrade syntax completeness

Sources/StrictSwiftCore/Review/OwnershipMemory/MemoryReview.swift
  baseline policy loading, report schema 2, contract/signature diffs

Sources/StrictSwiftCore/Review/OwnershipMemory/MemoryReviewPolicyEvaluator.swift
  translate normalized evaluations into findings

Sources/StrictSwiftCLI/Commands/InspectMemoryCommands.swift
  --signature and --impact, normalized policy plumbing

Sources/StrictSwiftCLI/Commands/InspectCommand.swift
  memory-policy discovery for governed context

Sources/StrictSwiftCLI/Commands/ReviewCommand.swift
  schema-2 rendering without a new review family
```

### 14.2 Recommended new files

```text
Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipContracts.swift
Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipContractResolver.swift
Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipContractEvaluator.swift
Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipSignatures.swift
Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipSignatureDeriver.swift

Sources/StrictSwiftCore/Review/OwnershipMemory/MemoryReviewFindingCatalog.swift
Sources/StrictSwiftCore/Review/OwnershipMemory/OwnershipContractDiff.swift
Sources/StrictSwiftCore/Review/OwnershipMemory/OwnershipSignatureDiff.swift
Sources/StrictSwiftCore/Review/OwnershipMemory/OwnershipChangeProofRecord.swift  # Phase 4
```

File boundaries may be adjusted to keep types cohesive. Do not extract a new
Swift package target in the initial work.

### 14.3 Dependency direction

Keep this direction:

```text
Review/OwnershipMemory
        ↓
Workspace/OwnershipMemory
        ↓
WorkspaceSnapshot and evidence-neutral core models
```

Workspace code must not depend on `MemoryReviewFinding` or review exit status.
Compiler and runtime stores enrich evaluations through explicit inputs; policy
facts must not be rewritten as source or runtime evidence.

### 14.4 Determinism and bounds

Every public collection should have a canonical order. Every durable document
should validate collection and string bounds. Agent output should continue
through `BoundedReportWriter`, and complete overflow should be stored beneath
the existing SHA-256-addressed report artifact root.

The implementation must remain stable across equivalent source traversal and
YAML key order. Any new path matching must be anchored and repository-relative.

---

## 15. Acceptance contract

The following are implementation tests, not new `ScenarioCatalog` authority.
Do not reuse or renumber the current `SA-MEM-01` through `SA-MEM-20`
references. If executable scenario descriptors are later added, allocate new
IDs through `ScenarioCatalog` and regenerate
`Documentation/ScenarioReference.generated.md`.

### 15.1 Compatibility and policy loading

- **OC-01:** A valid schema-1 policy loads with current defaults, source hash,
  lifecycle roots, and review behavior unchanged.
- **OC-02:** Existing schema-1 lifecycle, unique-resource, cache, hot-path,
  runtime-budget, and unsafe-boundary tests remain semantically equivalent.
- **OC-03:** Schema 1 rejects schema-2-only keys rather than silently ignoring
  them.
- **OC-04:** Schema 2 rejects unknown fields at every nesting level.
- **OC-05:** Duplicate contract and zone IDs are rejected.
- **OC-06:** Invalid subject, transfer, escape, lifetime, and zone combinations
  are rejected.
- **OC-07:** General and specialized declarations normalize without duplicate
  findings.
- **OC-08:** Contradictory normalized declarations fail policy loading.
- **OC-09:** Equivalent schema-2 YAML key order produces the same normalized
  SHA-256 while retaining different exact-byte hashes.

### 15.2 Contract success

- **OC-10:** A unique resource used only through permitted resolved transfers
  passes.
- **OC-11:** A repository-root service retained only by permitted owners
  passes.
- **OC-12:** A declared task lifecycle with cancellation, clearing, consumers,
  and replacement passes.
- **OC-13:** An allowed actor transfer passes only when the required identity
  evidence is available.
- **OC-14:** `unspecified` and omitted contracts produce no violation in an
  `arc-normal` zone.

### 15.3 Contract failure

- **OC-15:** A resolved additional strong alias violates a unique contract.
- **OC-16:** A unique resource escapes into a stored closure where forbidden.
- **OC-17:** A detached task captures a subject whose contract forbids that
  escape.
- **OC-18:** A forbidden view model begins retaining a repository-root service
  under sufficient identity.
- **OC-19:** A declared terminal operation or destruction fallback disappears.
- **OC-20:** A task replacement path no longer cancels the previous task.
- **OC-21:** A protected zone changes without required compiler-ownership
  evidence.

### 15.4 Ownership signatures

- **OC-22:** An explicit parameter changes from `borrowing` to `consuming`.
- **OC-23:** A nonescaping closure becomes `@escaping`.
- **OC-24:** A callable starts storing one of its parameters.
- **OC-25:** An ordinary/owned result becomes a lifetime-bounded view.
- **OC-26:** Resolved call impact is deterministically ordered when semantic
  evidence is complete.
- **OC-27:** Source-index name matches remain separate and conservative.
- **OC-28:** Overloaded callables require a disambiguating selector or produce
  an unresolved evaluation.

### 15.5 Evidence refusal

- **OC-29:** Ambiguous subject identity is `unassessable` and cannot gate.
- **OC-30:** Missing semantic relation coverage is an explicit limitation.
- **OC-31:** Stale compiler-ownership evidence is rejected by existing source
  freshness validation.
- **OC-32:** Different compiler invocation or toolchain contracts are not
  compared.
- **OC-33:** Mismatched runtime fixtures or environments are not compared.
- **OC-34:** A runtime regression outside declared policy remains advisory.
- **OC-35:** Objective-C or dynamic ownership is external/unknown rather than
  guessed.
- **OC-36:** A syntax retaining cycle is never labelled a runtime leak.

### 15.6 Review and policy delta

- **OC-37:** Review loads the baseline policy at the candidate policy's
  repository-relative path.
- **OC-38:** Policy-only contract additions, removals, and modifications appear
  in review with no Swift source delta required.
- **OC-39:** The candidate policy, not the baseline policy, supplies candidate
  gating requirements.
- **OC-40:** Baseline policy absence is represented explicitly rather than as a
  decoding error.
- **OC-41:** Exact and normalized policy hashes appear in the complete report.

### 15.7 Authority and output

- **OC-42:** Inspection writes no product source.
- **OC-43:** Memory review writes no product source.
- **OC-44:** LSP and build-plugin paths cannot invoke transformation.
- **OC-45:** No contract finding authorizes or selects a recipe.
- **OC-46:** No new automatic source fix exists.
- **OC-47:** Human, JSON, and agent output are deterministic.
- **OC-48:** Agent output obeys byte budgets and references complete persisted
  overflow.
- **OC-49:** Repository-level limitations are not forced into source
  diagnostics.
- **OC-50:** Toolchain-gated language features are not recommended for
  unsupported targets.

---

## 16. Delivery plan

### Phase 0 — Contract and refusal specification

Deliver:

- the final schema-2 vocabulary and key tables;
- the memory-review finding catalog;
- canonicalization rules;
- evidence requirements per evaluation;
- the acceptance fixtures above; and
- a compatibility snapshot for current schema-1 behavior.

No runtime behavior should change except adding tests and immutable metadata.

### Phase 1 — Policy schema and normalization

Deliver:

- schema-aware v1/v2 decoding;
- `NormalizedMemoryPolicy`;
- ownership zones and contracts;
- specialized declaration normalization;
- exact and normalized hashes;
- strict validation and bounds; and
- schema-1 compatibility tests.

No source mutation. No gate changes for schema 1.

### Phase 2 — Read-only ownership signatures and inspection

Deliver:

- syntax-derived signature conventions;
- provenance per signature component;
- contract resolution and evaluation;
- reuse or production of existing edge kinds;
- `inspect ownership --signature --impact`;
- policy-aware `inspect memory`; and
- bounded ownership context in `inspect context`.

Semantic effects remain unavailable unless a typed shared relation overlay is
present. Do not substitute name matching.

### Phase 3 — Ownership-aware memory review

Deliver:

- baseline/candidate policy loading and diff;
- contract evaluation diff;
- signature diff;
- alias and escape delta;
- lifecycle and unique-resource delta;
- separated resolved and conservative impact;
- policy-backed gates;
- schema-2 human, JSON, and agent reports; and
- optional exact locations on findings.

This is the first product-complete release of Ownership Contracts and Ownership
Change Review.

### Phase 4 — Evidence joins and proof references

Deliver:

- typed semantic relation input through the existing compiler/semantic
  evidence path;
- compiler-ownership signature/effect joins where the manifest actually
  supports them;
- runtime retained-root links only through declared allocation-site identity;
- `OwnershipChangeProofRecord` linked to memory review and
  `TransformationProofBundle`;
- ownership review artifacts in governed context and provenance; and
- location-backed SARIF/Xcode/LSP explanations where appropriate.

### Phase 5 — Governed recipe evaluation

Evaluate new versions of current read-only ownership milestones only after:

- acceptance behavior is stable;
- dogfood false-positive evidence is acceptable;
- exact intent schemas supply every semantic decision;
- planning can bind every required evidence capability;
- recipe-specific shadow verification exists;
- ownership review runs against the shadow result;
- safe refusal is executable; and
- registry admission is complete.

---

## 17. First agent work packet

The first implementation pull request should be intentionally narrow: **Phase
1 policy schema and normalization only**.

### 17.1 In scope

1. Add schema dispatch to `MemoryPolicyLoader`.
2. Preserve schema-1 decoding, validation, defaults, discovery, confinement,
   and exact-byte hashing.
3. Add schema-2 DTOs for zones and contracts.
4. Add the typed finite ownership, transfer, escape, lifetime, subject, zone,
   and requirements vocabularies.
5. Add `NormalizedMemoryPolicy` and `OwnershipContractRegistry`.
6. Normalize schema-1 lifecycle and unique-resource declarations first.
7. Preserve cache, hot-path, runtime-budget, strict-memory-safety, and unsafe
   evaluation behavior unchanged.
8. Add deterministic canonical JSON and `normalizedSHA256`.
9. Add focused tests for OC-01 through OC-09.
10. Update [MemoryPolicy.md](Documentation/MemoryPolicy.md) only after behavior
    and tests exist.

### 17.2 Out of scope

- snapshot contract evaluations;
- signature derivation;
- graph edge changes;
- CLI flag changes;
- memory-review schema changes;
- semantic call impact;
- proof records;
- LSP/SARIF output; and
- any transformation change.

### 17.3 Exit criteria

- every existing `MemoryPolicyTests` assertion passes unchanged unless the test
  is explicitly extended for a new additive property;
- schema-1 `MemoryReviewTests` remain green;
- schema 1 rejects schema-2 keys;
- schema 2 rejects all unknown and contradictory fields;
- canonical normalized output is deterministic;
- no source file outside policy models, tests, and documentation is modified;
- no command gains source-write authority; and
- the full test suite passes.

### 17.4 Validation commands

Use the repository test wrapper:

```bash
Scripts/run-tests.sh --filter MemoryPolicyTests
Scripts/run-tests.sh --filter MemoryReviewTests
Scripts/run-tests.sh --filter OwnershipMemorySnapshotTests
Scripts/run-tests.sh
```

When later phases change snapshot construction or review hot paths, build the
release executable in an external scratch directory and run the repository's
performance gates as required by `AGENTS.md`.

---

## 18. Dogfood strategy

SwiftAssist currently has no checked-in `.swiftassist/memory.yml`. Dogfooding
therefore requires a separately reviewed policy addition; it must not be
smuggled into the schema implementation.

Begin with a small set of actual repository subjects:

- `WorkspaceSnapshot` and `OwnershipMemorySnapshot` as immutable shared values;
- the cached ownership projection in `AnalysisSourceState`;
- `LoadedMemoryPolicy`, `CompilerOwnershipEvidenceStore`, and
  `RuntimeMemoryEvidenceStore` as immutable evidence holders;
- `VerificationWorkspace` cleanup in review and transformation flows;
- `TransformationPlan`, `TransformationContentStore`, and content-addressed
  blobs;
- task ownership in any concurrent inspection/review operations; and
- file/process/unsafe boundaries in verification and evidence production.

Dogfood should answer:

- Can the vocabulary express real intent without excessive declarations?
- Are qualified subject selectors stable enough across refactoring?
- Are overload and parameter ambiguities visible?
- Does ownership context reduce raw repository context for an agent?
- Do schema-1 repositories remain unaffected?
- Are contract failures understandable and actionable?
- Can a fixture detect a deliberately introduced ownership regression?
- Is changed-scope review practical in CI?
- Do policy changes remain visible without becoming automatic failures?

A later Northstar pilot requires explicit authorization, a pinned commit,
disposable workspace, recorded source and policy hashes, and a small initial
scope such as long-lived services, synchronization tasks, import pipelines,
caches, or datastore lifecycles.

---

## 19. Success criteria

### Trust and correctness

- No gate occurs without explicit candidate policy and sufficient evidence.
- Ambiguous identity never becomes deterministic authority.
- Source-only analysis never claims a runtime leak.
- Compiler evidence never claims execution frequency.
- Runtime evidence never claims universal behavior.
- Policy facts never impersonate source or runtime observations.
- Schema-1 behavior is preserved.
- Read-only commands do not write product source.

### Product usefulness

- Ownership-sensitive API changes are visible in memory review.
- Contract changes are visible even without Swift source changes.
- Unique-resource escapes are detected where identity is complete.
- Task lifecycle drift is machine-reviewable.
- Agents receive bounded repository-specific ownership context.
- Reviewers can distinguish resolved impact from possible name matches.
- Ownership decisions survive beyond one pull request.

### Operational quality

- Output is deterministic and byte-bounded.
- Complete overflow is content-addressed.
- Changed-code review remains practical in CI.
- Runtime scenarios run only when explicitly declared by the surrounding
  workflow.
- Compiler and semantic producer changes remain versioned and isolated.
- False-positive rates are acceptable for opt-in gates.

---

## 20. Risks and mitigations

### Excessive policy burden

**Risk:** repositories declare ownership for everything.

**Mitigation:** contracts are opt-in, `unspecified` is non-violating, zones
support gradual adoption, and specialized lifecycle/resource declarations
remain ergonomic.

### False precision

**Risk:** a structural graph appears semantic.

**Mitigation:** retain provenance and completeness on every resolution, edge,
signature component, effect, and finding. Keep possible name matches separate.

### Baseline policy confusion

**Risk:** candidate policy is mistaken for baseline intent.

**Mitigation:** load and hash both policy states. Candidate policy supplies
gates; baseline policy supplies change history.

### Overload and parameter identity instability

**Risk:** qualified names do not uniquely select a callable.

**Mitigation:** support exact signature/USR disambiguation and abstain on
multiple matches. Never expose syntax-path suffixes as policy selectors.

### Stale or contradictory contracts

**Risk:** policy drifts or duplicates specialized declarations.

**Mitigation:** compare baseline/candidate normalized policy, report unused and
unresolved contracts, merge compatible declarations, and reject
contradictions.

### Compiler implementation churn

**Risk:** SIL or normalized ownership artifacts change across toolchains.

**Mitigation:** retain current producer, normalization, toolchain, invocation,
and comparability contracts. Do not parse raw IR in review.

### Objective-C and dynamic behavior

**Risk:** framework ownership cannot be traced completely.

**Mitigation:** model explicit external boundaries and remain unassessable
beyond them.

### Runtime cost and noise

**Risk:** memory scenarios are expensive or unstable.

**Mitigation:** run only declared scenarios, retain raw samples, and require
explicit sample, statistic, variance, and comparability policy.

### Modifier folklore

**Risk:** developers add `borrowing`, `consuming`, or `~Copyable` as style
changes.

**Mitigation:** keep modifier changes decisions-required and read-only until
API intent, call impact, toolchain support, and verification are explicit.

### Subsystem fragmentation

**Risk:** contracts become a parallel analyzer or review engine.

**Mitigation:** extend `MemoryPolicy`, `OwnershipMemorySnapshot`, existing
inspect commands, `ContextPacket`, `MemoryReviewEngine`, and the governed
transformation boundary.

---

## 21. Positioning

Do not market this feature as:

- Rust mode for Swift;
- a Swift borrow checker;
- automatic memory optimization;
- leak-proof Swift; or
- an ARC replacement.

The credible positioning is:

> SwiftAssist Ownership Contracts make important repository ownership and
> lifetime decisions explicit, show how code and policy changes affect those
> decisions, verify compiled and measured consequences where comparable
> evidence exists, and prevent silent architectural drift.

For coding agents:

> SwiftAssist supplies the bounded ownership rules and affected relationships
> relevant to a change, then independently reviews whether the result preserved
> them.

For Swift engineers:

> It is an architectural ownership review and evidence system around the Swift
> compiler, not a substitute for the language, Instruments, or engineering
> judgment.

---

## 22. Final recommendation

Proceed with Ownership Contracts and Ownership Change Review as an extension of
the implemented Ownership and Memory Engineering capability.

Implement it in this sequence:

```text
schema-2 policy + normalization
        → contract resolution and syntax signatures
        → bounded inspection and agent context
        → baseline/candidate policy and ownership review
        → typed semantic/evidence joins
        → proof references
        → separately admitted recipe versions
```

The desired outcome is not a retrofitted Rust borrow checker. It is a
repository-level system that remembers how ownership is intended to work,
shows when that design changes, measures declared consequences where evidence
exists, and prevents humans or agents from degrading it invisibly.

---

## Appendix A — Current-to-proposed type mapping

| Current type | Proposed change |
| --- | --- |
| `MemoryPolicy` | Schema-aware v1/v2 document handling; preserve current public compatibility where required |
| `LoadedMemoryPolicy` | Add source schema, normalized policy, normalized SHA-256, and contract registry |
| `LifecycleRoot` | Continue as the snapshot root projection of lifecycle declarations |
| `WorkspaceEvidenceOverlay` | Later accept typed shared semantic relations; do not add ownership-only evidence |
| `OwnershipMemorySnapshot` | Add normalized contract references, selected signatures, and evaluations with decode defaults |
| `OwnershipEdgeKind` | Produce existing unused kinds before adding narrowly missing transfer/boundary kinds |
| `OwnershipMemoryInspectionPacket` | Version and add applicable contracts, evaluations, and optional signature/impact |
| `MemoryInspectionPolicyScope` | Prefer normalized applicable contracts while preserving specialized sections where useful |
| `ContextPacket` | Version and add an optional compact ownership context section |
| `MemoryReviewRequest` | Resolve baseline policy from the candidate policy's relative path; later accept shared semantic relation evidence |
| `MemoryReviewReport` | Version to add policy/contract/signature dimensions and both policy identities |
| `MemoryReviewFinding` | Add catalog-backed IDs and optional exact source location |
| `TransformationProofBundle` | Remains the publication proof; referenced by later ownership change records |

## Appendix B — Repository source map at the proposal baseline

This proposal was grounded in:

- `AGENTS.md`;
- `Package.swift`;
- `VERSION`;
- `README.md`;
- `swiftassist-ownership-memory-engineering-proposal-v0.1.md`;
- `Documentation/OwnershipMemory.md`;
- `Documentation/MemoryPolicy.md`;
- `Documentation/CompilerOwnershipEvidence.md`;
- `Documentation/RuntimeMemoryEvidence.md`;
- `Documentation/QualityGovernance.md`;
- `Documentation/TransformationReference.generated.md`;
- `Documentation/ScenarioReference.generated.md`;
- `Sources/StrictSwiftCore/Workspace/WorkspaceModels.swift`;
- `Sources/StrictSwiftCore/Workspace/WorkspaceBuilder.swift`;
- `Sources/StrictSwiftCore/Workspace/ContextAnalyzer.swift`;
- `Sources/StrictSwiftCore/Workspace/ImpactAnalyzer.swift`;
- `Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipMemoryModels.swift`;
- `Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipMemorySyntaxCollector.swift`;
- `Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipMemorySnapshotBuilder.swift`;
- `Sources/StrictSwiftCore/Workspace/OwnershipMemory/OwnershipMemoryInspector.swift`;
- `Sources/StrictSwiftCore/Workspace/OwnershipMemory/MemoryInspector.swift`;
- `Sources/StrictSwiftCore/Review/OwnershipMemory/MemoryPolicy.swift`;
- `Sources/StrictSwiftCore/Review/OwnershipMemory/MemoryReview.swift`;
- `Sources/StrictSwiftCore/Review/OwnershipMemory/MemoryReviewPolicyEvaluator.swift`;
- `Sources/StrictSwiftCore/Infrastructure/CompilerOwnershipEvidence.swift`;
- `Sources/StrictSwiftCore/Infrastructure/RuntimeMemoryEvidence.swift`;
- `Sources/StrictSwiftCore/Transformation/TransformationModels.swift`;
- `Sources/StrictSwiftCore/Transformation/TransformationEngine.swift`;
- `Sources/StrictSwiftCore/Transformation/TransformationRegistry.swift`;
- `Sources/StrictSwiftCLI/Commands/InspectCommand.swift`;
- `Sources/StrictSwiftCLI/Commands/InspectMemoryCommands.swift`;
- `Sources/StrictSwiftCLI/Commands/ReviewCommand.swift`;
- `Tests/StrictSwiftTests/OwnershipMemoryTests/MemoryPolicyTests.swift`;
- `Tests/StrictSwiftTests/OwnershipMemoryTests/OwnershipMemorySnapshotTests.swift`;
- `Tests/StrictSwiftTests/OwnershipMemoryTests/MemoryInspectorTests.swift`;
- `Tests/StrictSwiftTests/OwnershipMemoryTests/MemoryReviewTests.swift`; and
- `Tests/StrictSwiftTests/IntegrationTests/CLIInspectionContractTests.swift`.

## Appendix C — Implementation and dogfood result

The completed implementation extends the existing subsystem with:

- strict schema-2 policy decoding, normalization, zones, contracts, and exact
  plus normalized policy identities while retaining schema-1 behavior;
- ownership signatures, contract resolution/evaluation, alias and escape
  relationships, typed semantic relation overlays, and bounded impact/context
  packets in the existing immutable ownership-memory snapshot;
- schema-2 baseline/candidate memory review with contract, zone, signature,
  lifecycle, resource, compiler, runtime, SARIF, Xcode, and proof-reference
  surfaces; and
- a checked-in SwiftAssist dogfood policy at `.swiftassist/memory.yml`.

Dogfooding found three implementation defects that were corrected and covered
by regression tests:

1. a parameter shadowing a stored task could impersonate task cancellation;
2. cancellation through an exact local alias of a stored task was missed; and
3. ownership-edge review trapped when overloaded declarations produced the
   same display-name relationship key.

After tuning, the `PendingSourceKitRequest.timeoutTask` lifecycle contract is
resolved as satisfied: `receive` cancels and clears the task, while `timeout`
clears it. A repository-wide review against `HEAD` completes successfully and
persists its full report beneath `.swiftassist/dogfood/ownership-contracts`.
The review intentionally records absent semantic, compiler-ownership, and
runtime-memory evidence as limitations because the dogfood policy does not
require those capabilities.

No production-source recommendation was applied: the useful dogfood signal was
that the declared lifecycle already conforms to repository intent. The tool
was tuned where its initial source interpretation was wrong rather than
changing correct product code to satisfy it.
