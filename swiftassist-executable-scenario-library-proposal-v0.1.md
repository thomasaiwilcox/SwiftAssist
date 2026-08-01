# SwiftAssist executable engineering scenario portfolio

## Repository-grounded proposal for twenty recipe, verification, and safe-abstention scenarios

- **Status:** implemented; baseline analysis retained below as design history
- **Version:** 0.1
- **Date:** 1 August 2026
- **Product:** SwiftAssist 3 and later
- **Repository baseline:** `de09eada62c7` (`Add change quality governance`)
- **Primary purpose:** make SwiftAssist's supported transformation boundary executable, understandable, and difficult to overstate

> **Implementation authority (1 August 2026).** This proposal records the
> baseline inspected at `de09eada62c7` and the admission criteria used during
> implementation. Current availability is generated from the executable in
> `Documentation/ScenarioReference.generated.md`; current recipe authority is
> generated in `Documentation/TransformationReference.generated.md`. Where a
> baseline statement below says a facility “does not currently” exist, Appendix
> C records the implemented outcome. Agents should cite the stable
> `SA-SCENARIO-*` and `SA-GATE-*` references here, then use the two generated
> references for current executable status.

---

## 1. Executive decision

SwiftAssist should adopt a portfolio of twenty realistic Swift engineering
scenarios, but it should not describe all twenty as recipes and it should not
place speculative intent files beside executable ones.

The inspected repository has six registered transformation recipes:

```text
actor-backed-repository@1
add-enum-case@1
add-stored-property@1
derive-test-double@1
recompose-source-family@1
state-machine@1
```

It also has two read-only coordination facilities, `transform conflicts` and
`transform suite-plan`. These are useful foundations for a seventh current
demonstration, but they are not a seventh recipe and they do not provide an
atomic multi-repository apply.

The portfolio should therefore have four honest availability states:

1. **Implemented** — backed by a recipe or platform facility in the current
   executable.
2. **Hardening required** — the core operation exists, but a claimed acceptance
   property is not yet enforced strongly enough.
3. **Recipe candidate** — fits the existing bounded planner model after named
   engine work; no executable intent is published yet.
4. **Evidence milestone** — must remain documentation, a decision packet, or a
   no-operation result until stronger evidence and a recipe-specific verifier
   exist.

The first release of the library should contain twenty scenario descriptors and
documentation, executable fixtures for the six registered recipes, and a
platform fixture for saved-plan coordination. The remaining thirteen entries
should be visible as roadmap contracts with explicit admission gates. They must
not appear in `Documentation/TransformationReference.generated.md` until their
recipes are actually registered.

This produces a stronger and more accurate product statement than “twenty
executable recipes”:

> The agent owns product meaning and every unresolved semantic decision.
> SwiftAssist may perform only a registered, deterministic operation supported
> by the available evidence. The scenario portfolio continuously proves both
> successful execution and safe refusal.

---

## 2. Repository baseline and constraints

This proposal is based on the implementation under
`Sources/StrictSwiftCore/Transformation`, the immutable workspace under
`Sources/StrictSwiftCore/Workspace`, the generic recomposition services under
`Sources/StrictSwiftCore/Cohesion`, the CLI in
`Sources/StrictSwiftCLI/Commands/TransformCommand.swift`, and the current
acceptance documents and tests.

### 2.1 What the transformation runtime already proves

`TransformationEngine` already separates planning from source mutation:

- `transform plan` loads an exact workspace, resolves an exact `recipe@version`,
  writes canonical intent and content-addressed blobs, and emits a saved plan;
- a plan binds the recipe-registry fingerprint, intent hash, project-root
  identity, source snapshot, topology, source identities, operations,
  approvals, decisions, budgets, and verification contract;
- `transform apply` reloads and re-plans before doing work, rejects stale
  workspaces and tampered blobs, verifies in a disposable shadow, enforces the
  declared diff, checks idempotence, runs the configured build and tests, and
  publishes through `AtomicWorkspaceTransaction`;
- failed shadow verification does not publish source;
- interrupted publication has a journalled recovery path;
- managed output can carry recipe and intent provenance;
- reports are available in bounded agent form.

Those are the correct foundations for executable scenarios. The scenario
harness should call the same public engine paths as users. It should not create
a permissive test-only apply path.

### 2.2 The current evidence boundary

The build-free `WorkspaceLoader` makes syntax authoritative and can make
SwiftPM target membership authoritative. It currently reports semantic,
compiler, and index capabilities as unavailable. Although the wider analysis
system has semantic and project-evidence facilities, `TransformationEngine.plan`
does not currently accept and bind those artifacts into a transformation
workspace.

Consequences for this portfolio are deliberate:

- name-derived references, construction sites, conformers, and switch sites
  remain conservative leads;
- a future recipe cannot become safe merely by listing `.compiler`, `.index`,
  `.semantic`, or `.projectEvidence` in its descriptor;
- recipes that need those capabilities will produce an empty blocked plan until
  the planning API can ingest authoritative, hash-bound evidence;
- Apple framework, concurrency propagation, and exact call-site recipes need
  that integration before they can write source.

### 2.3 The current change-contract boundary

`ChangeContractVerifier` has substantive generic checks for:

- `equivalent`: syntax-derived declaration and public-surface preservation;
- `additive`: preservation of prior declaration/public surfaces plus the
  configured public-API-growth limit;
- `managed-generation`: matching provenance in generated output.

For `migration` and `refactor`, the current generic check proves only that the
plan is not automatic. It does not prove migration compatibility, behavior
preservation, cancellation, lifecycle, routing, or performance.

`VerificationContractDescriptor` currently contains booleans for parse, build,
test, idempotence, and managed-drift requirements. It has no registry of
recipe-specific verifiers. Advanced scenarios therefore require a real
verification extension point, not just a different `ChangeContract` value.

### 2.4 Typed intent is expressive, but not yet schema-strict

`TransformationIntent` supports strings, integers, doubles, booleans, arrays,
objects, and nulls and requires an exact `recipe@version`. Its canonical values
are hash-bound into the plan.

The shared decoder does not reject unknown keys, and the six current recipes
read only the keys they need. An extra misspelled key can therefore be silently
ignored. Every new recipe needs a declared, versioned key schema and rejection
of unknown or ill-typed values. Existing recipes should receive the same
hardening through a compatibility-conscious recipe version or an explicitly
approved safety tightening.

The intent language must remain data. Scenario manifests must never introduce
shell commands, Swift snippets to execute, predicates, or another programmable
language.

### 2.5 Descriptor metadata is not uniformly enforced yet

Recipe descriptors declare `supportedSourceRoles`, and transformation policy
declares a `managedRoot`. The generic engine does not currently enforce either
field for every operation. `derive-test-double@1` performs its own `Tests/`
path check, but the other generators do not have an equivalent central check.

Before the portfolio claims role-safe or managed-root-safe generation, the
engine must validate every create/replace/delete against the descriptor,
ownership mode, authoritative target membership where available, and the
configured managed root.

### 2.6 Current recipe behavior that the examples must represent exactly

The examples must not document a more capable recipe than the executable:

- `add-stored-property@1` inserts a defaulted property into one exact
  class/struct/actor and explicitly listed or registry-declared representations.
  It does not rewrite initializers, `CodingKeys`, mappers, migrations, or export
  versions. Existing-property detection is currently name-based.
- `add-enum-case@1` adds only the enum declaration. Its default-less switch
  search is workspace-wide and syntax-derived, not semantically tied to the
  target enum. It reports manual extension points; it does not write the switch
  branches.
- `derive-test-double@1` supports direct async, non-generic function
  requirements. It generates an actor with immutable handler closures and
  invocation counts. It does not currently generate captured-call arrays,
  mutable handler configuration, or a reset API.
- `actor-backed-repository@1` always generates both a `NameProtocol` and an
  actor with in-memory storage. Protocol omission is not configurable. Its
  managed existing-output check currently trusts matching provenance rather
  than comparing exact regenerated bytes.
- `state-machine@1` validates unique names, declared transition endpoints,
  unique `(state,event)` pairs, and reachability. It generates a deterministic
  legal-transition table with a default `InvalidTransition`; it does not
  require every Cartesian state/event pair to be listed.
- `recompose-source-family@1` adapts the existing configured recomposition
  engine. Its admitted families and blockers come from repository
  configuration and cohesion analysis rather than a generic “merge small
  files” heuristic.

These constraints are not incidental documentation notes. They define what the
first scenario fixtures may assert.

---

## 3. Product goals and non-goals

### 3.1 Goals

The portfolio should:

1. show the full request → intent → evidence → plan → approval → shadow proof →
   publication chain;
2. turn implemented scenarios into continuously executed acceptance fixtures;
3. make decisions-required, protected, blocked, stale, tampered, failed, and
   recovered outcomes first-class examples;
4. keep proposed recipes visible without making them look installed;
5. force every future recipe to name the additional evidence and verifier it
   needs;
6. demonstrate cohesive Swift rather than maximizing generated declarations;
7. preserve exact source ownership and managed-generation boundaries;
8. give agents a compact catalog with stable proposal references;
9. reuse the transformation acceptance contract and matched agent benchmarks;
10. prevent documentation drift through generated references and registry
    cross-checks.

### 3.2 Non-goals

The portfolio should not:

- become a prompt collection or unconstrained source generator;
- register placeholder recipes that emit no trustworthy implementation;
- call all twenty scenarios “available”;
- teach agents to edit managed output;
- bypass review because generated source builds;
- equate a non-automatic migration/refactor plan with semantic proof;
- execute arbitrary commands supplied by scenario YAML;
- require live model calls in ordinary pull-request CI;
- claim that path/symbol conflict detection is multi-agent locking;
- claim cross-repository atomic publication;
- make SwiftAssist the owner of product architecture decisions.

---

## 4. The portfolio as a separate, read-only catalog

The scenario catalog should be separate from `TransformationRegistry`.
`TransformationRegistry` is executable authority: if a versioned ID is present,
`transform plan` may invoke that recipe. The scenario catalog is explanatory
and may contain future targets.

The proposed read-only surface is:

```text
swiftassist scenarios list --format agent
swiftassist scenarios show SA-SCENARIO-04 --format agent
swiftassist scenarios reference --format markdown
```

`scenarios show` should report:

- stable scenario ID and proposal reference;
- availability and execution level;
- installed recipe identity, if any;
- requested capabilities and current availability;
- transformation class, ownership, and change contract;
- executable variants and expected outcomes;
- admission gates for roadmap entries;
- what is proven, advisory, or unavailable.

It must not plan or apply source. It may link an implemented entry to the
ordinary `transform plan` command.

### 4.1 Stable references

Every entry receives an immutable ID of the form `SA-SCENARIO-NN`. Scenario
metadata and README files carry the same ID. Agents can then cite, for example:

```text
Decision follows SA-SCENARIO-09: cancellation propagation remains explicit.
SwiftAssist abstained because the SA-GATE-COMPILER-IDENTITY gate is unavailable.
```

Renaming a scenario does not change its ID. Replacing its engineering contract
requires a new scenario revision, not silent reinterpretation.

### 4.2 Availability and execution levels

Availability and execution are separate fields:

| Availability | Meaning |
| --- | --- |
| `implemented` | A current registry recipe or platform facility backs the entry. |
| `hardening-required` | The implementation exists but one or more advertised acceptance claims remain incomplete. |
| `recipe-candidate` | A bounded planner is plausible after named engine work. |
| `evidence-milestone` | Source-writing is inadmissible until stronger evidence and verification exist. |

| Execution | Meaning |
| --- | --- |
| `plan-apply` | The fixture plans, supplies recorded approvals, verifies, and applies in a disposable repository. |
| `plan-only` | The expected outcome is a decision, protected, blocked, or error result. |
| `platform` | The fixture exercises coordination or publication infrastructure rather than one recipe. |
| `documentation-only` | CI validates metadata and references but creates no transformation intent. |

No `recipe-candidate` or `evidence-milestone` entry may contain a loadable
`Intent/intent.yml`. It uses a `proposedRecipe` string and an admission-gate
list. This prevents future examples from being mistaken for installed commands.

---

## 5. Repository layout

The repository already has `Acceptance`, `Documentation`, and one SwiftPM test
target rooted at `Tests/StrictSwiftTests`. The portfolio should use those
existing boundaries:

```text
Acceptance/Scenarios/
  catalog.yml
  01-add-stored-property/
    scenario.yml
    README.md
    Fixture/
      Package.swift
      Sources/
      Tests/
      .swiftassist/
    Intent/
      success.yml
      missing-default.yml
    Expected/
      success.plan.json
      success.proof.json
      missing-default.plan.json
    After/
  ...

Tests/StrictSwiftTests/ScenarioAcceptanceTests/
  ScenarioCatalogTests.swift
  ImplementedRecipeScenarioTests.swift
  CoordinationScenarioTests.swift
  ScenarioArtifactTests.swift

Scripts/verify-scenarios.sh
Documentation/ScenarioReference.generated.md
```

`Tests/ScenarioAcceptanceTests` should not be created as an unconfigured
sibling directory: `Package.swift` currently declares one test target at
`Tests/StrictSwiftTests`. Keeping scenario tests beneath that target avoids a
second package target and ensures `Scripts/run-tests.sh` runs them.

Each fixture is a small independent Swift package. The harness copies it to a
unique external temporary directory before planning. It never applies a
scenario to the checked-in fixture or the active repository.

### 5.1 Scenario manifest

The catalog needs its own strict schema. A representative implemented entry is:

```yaml
schema: 1
format: swiftassist-acceptance-scenario
id: add-stored-property
proposalReference: SA-SCENARIO-01
availability: implemented
execution: plan-apply
kind: recipe
recipe: add-stored-property@1
variants:
  - id: lossless-success
    intent: Intent/success.yml
    expected: Expected/success.plan.json
  - id: missing-default
    intent: Intent/missing-default.yml
    expected: Expected/missing-default.plan.json
```

A future entry is different by construction:

```yaml
schema: 1
format: swiftassist-acceptance-scenario
id: migrate-callback-to-async
proposalReference: SA-SCENARIO-09
availability: evidence-milestone
execution: documentation-only
kind: proposed-recipe
proposedRecipe: migrate-callback-to-async@1
admissionGates:
  - SA-GATE-STRICT-INTENT
  - SA-GATE-COMPILER-IDENTITY
  - SA-GATE-RECIPE-VERIFIER
  - SA-GATE-CANCELLATION
```

The decoder must reject unknown keys, duplicate IDs, invalid references,
absolute or escaping paths, a current `recipe` absent from the executable
registry, and an intent attached to a non-implemented entry.

### 5.2 Expected outcomes

The current engine can throw before producing a plan as well as return one of
five assessments. Expected results therefore need more than `expected-status`:

```text
plan-status       automatic | review | decisions-required | protected | blocked
plan-error        invalid-intent | unsafe-path | ambiguous-symbol | ...
proof-status      passed | failed
apply-error       stale-workspace | tampered-blob | approval-required | ...
recovery-status   recovered | nothing-to-recover
```

Every variant must declare the phase at which it ends and prove that source is
unchanged for every failure before publication.

### 5.3 Canonical expected artifacts

The checked-in expectation should be a stable projection, not a copied raw
runtime object. A full plan includes `projectRootSHA256`, and its summary
includes an absolute `planArtifact` path. Proofs include command records whose
durations and temporary paths are environmental. Raw byte comparison against a
file generated in another checkout would therefore be brittle.

The canonical plan projection should include:

- recipe and registry fingerprint;
- intent ID and intent hash;
- assessment, ownership, and change contract;
- operation IDs, kinds, relative paths, expected/output hashes, and affected
  symbols;
- decisions, approvals, manual extension points, warnings, and blockers;
- effective budgets and metrics;
- source/topology relationship assertions, without preserving an absolute
  checkout identity.

The canonical proof projection should include check names and statuses,
applied operation IDs, approval IDs and recorded provenance, and before/after
snapshot relationships. It should omit elapsed times and temporary paths while
retaining raw logs as run artifacts.

Within one copied fixture root, the harness must still run planning twice and
assert byte-identical raw plans and blobs. Canonicalization is for portable
checked-in expectations, not an excuse to weaken in-run determinism.

---

## 6. Engine work required by the portfolio

### 6.1 Strict recipe intent schemas — `SA-GATE-STRICT-INTENT`

Add a reusable intent-schema validator with exact required, optional, and
nested keys, expected value kinds, enum domains, and cross-field checks. The
validated schema version must be part of the recipe descriptor fingerprint.

This gate is required for every new recipe. No recipe may silently accept a
misspelled semantic decision.

### 6.2 Operation ownership and source-role enforcement — `SA-GATE-OWNERSHIP`

Before content blobs are admitted to a plan, validate:

- `managed` creates/replacements are under `managedRoot`, unless the recipe
  explicitly declares another managed root;
- test-only generators target an authoritative test source root;
- production-only generators do not target test, fixture, or generated build
  output;
- `one-shot` source is never later treated as managed merely because it has a
  scaffold header;
- protected paths and symlink/path escape checks remain mandatory.

This centralizes a contract currently enforced inconsistently by individual
recipes.

### 6.3 Recipe-specific verification — `SA-GATE-RECIPE-VERIFIER`

Introduce a versioned verifier registry parallel to, but separate from, the
recipe registry. A descriptor may require verifier IDs such as:

```text
representation-round-trip@1
signature-propagation@1
codable-compatibility@1
persistence-migration@1
callback-continuation@1
runtime-benchmark@1
```

Verifiers run only in the shadow workspace. They receive the bound plan,
before/after snapshots, typed recipe evidence, and an allowlisted runner. They
return named `TransformationCheck` values and artifacts. Scenario YAML cannot
supply arbitrary commands.

Adding verifier identities changes the proof contract and should accompany a
new transformation-plan schema, with existing schema-1 and schema-2 readers
retained as required by the compatibility policy.

### 6.4 Evidence-bound transformation planning — `SA-GATE-COMPILER-IDENTITY`

Extend `transform plan` to accept explicit compiler/index/project-evidence
artifacts. Validate their hashes and source coverage, expose their capability
status in `WorkspaceSnapshot`, and bind their identities into the plan.

Build success after mutation is necessary but does not prove that the planner
found every source identity beforehand. Recipes for signature, isolation,
routing, or target membership must be able to require complete planning
evidence and abstain when it is missing.

### 6.5 Historical and runtime fixtures

Two more named gates are needed:

- `SA-GATE-HISTORICAL-FIXTURES`: versioned input stores or payloads are copied
  into the shadow and exercised by a registered compatibility verifier;
- `SA-GATE-RUNTIME-MEASUREMENT`: a registered benchmark runner compares bound
  baseline and candidate measurements against an explicit threshold.

`swiftassist benchmark compare` measures matched agent value. It is not a
runtime performance verifier for transformed application code, and
`Scripts/run-performance-gates.sh` measures SwiftAssist itself. Neither should
be relabelled as proof for Scenario 19.

### 6.6 Current-recipe hardening

Before the implemented portfolio is advertised as a high-quality acceptance
suite, close these small but material gaps:

1. make `add-stored-property` verify that an existing same-name property has the
   requested type and compatible access/default contract before returning
   satisfied;
2. prevent explicit representation lists from bypassing a declared lossy
   projection policy, or document that only registry-selected families carry
   that assurance;
3. make `derive-test-double` reject overload/name collisions and other shapes
   that cannot produce unique handler storage;
4. make managed `actor-backed-repository` compare exact regenerated bytes and
   report drift, as the test-double and state-machine recipes already do;
5. decide whether the repository protocol is mandatory policy or add an
   explicit `introduceProtocol` decision in a new recipe version;
6. enforce descriptor source roles and `managedRoot` centrally;
7. add direct acceptance coverage for actor repository generation,
   recomposition through the generic transformation engine, and coordination.

These are reasons to strengthen the fixtures, not reasons to weaken the product
claims.

---

## 7. Portfolio summary

| ID | Scenario | Backing | Availability | Execution | Class / contract |
| --- | --- | --- | --- | --- | --- |
| SA-SCENARIO-01 | Stored-property propagation | `add-stored-property@1` | implemented; exact-satisfaction hardening required | plan/apply + refusal variants | T1 / additive |
| SA-SCENARIO-02 | Enum-case declaration and switch consequences | `add-enum-case@1` | implemented | plan/apply + verification-failure variants | T1 / additive |
| SA-SCENARIO-03 | Source-family recomposition | `recompose-source-family@1` | implemented | plan/apply + blocked variants | T0 / equivalent |
| SA-SCENARIO-04 | Async protocol test double | `derive-test-double@1` | implemented; overload hardening required | plan/apply + drift variants | T2 / managed-generation |
| SA-SCENARIO-05 | Actor-backed repository | `actor-backed-repository@1` | hardening required | plan/apply + ownership variants | T2 / additive |
| SA-SCENARIO-06 | Deterministic state machine | `state-machine@1` | implemented | plan/apply + invalid/blocked variants | T2 / managed-generation |
| SA-SCENARIO-07 | Dependency propagation | proposed `propagate-dependency@1` | recipe candidate | documentation-only until gates pass | T1 / refactor |
| SA-SCENARIO-08 | Representation adapter | proposed `derive-representation-adapter@1` | recipe candidate | documentation-only until gates pass | T2 / managed-generation or additive |
| SA-SCENARIO-09 | Callback-to-async migration | proposed `migrate-callback-to-async@1` | evidence milestone | documentation/decision packet | T3 / refactor |
| SA-SCENARIO-10 | Explicit task ownership | proposed `establish-task-ownership@1` | evidence milestone | documentation/decision packet | T3 / refactor |
| SA-SCENARIO-11 | Actor reentrancy hardening | proposed `harden-actor-reentrancy@1` | evidence milestone | documentation/decision packet | T3 / refactor |
| SA-SCENARIO-12 | Sendable and isolation propagation | proposed `propagate-concurrency-contract@1` | evidence milestone | documentation/decision packet | T3 / refactor |
| SA-SCENARIO-13 | SwiftUI state ownership | proposed `correct-swiftui-state-ownership@1` | evidence milestone | documentation/decision packet | T3 / refactor |
| SA-SCENARIO-14 | Cohesive SwiftUI feature scaffold | proposed `scaffold-swiftui-feature@1` | recipe candidate | documentation-only until registered | T2 / additive |
| SA-SCENARIO-15 | Persistence schema evolution | proposed `evolve-persistence-schema@1` | evidence milestone | documentation/decision packet | T3 / migration |
| SA-SCENARIO-16 | Codable compatibility evolution | proposed `evolve-codable-model@1` | recipe candidate after verifier work | documentation-only until registered | T1 or T3 / migration |
| SA-SCENARIO-17 | App Intent end to end | proposed `add-app-intent@1` | recipe candidate | documentation-only until registered | T2 / additive |
| SA-SCENARIO-18 | Typed navigation and deep link | proposed `add-navigation-destination@1` | recipe candidate | documentation-only until registered | T1 / additive or refactor |
| SA-SCENARIO-19 | Measured hot-path optimization | proposed `optimize-measured-hot-path@1` | evidence milestone | documentation/decision packet | T0 admitted forms, otherwise T3 |
| SA-SCENARIO-20 | Saved-plan and suite coordination | current coordinator/engine | partially implemented platform | platform | not a recipe |

Future class and contract values in this table are admission targets, not
entries in the current executable registry.

---

## 8. Implemented recipe scenarios

### SA-SCENARIO-01 — Propagate a defaulted stored property

**Request.** Add `environmentConstraint` to `Task` and a declared persistence
representation.

**Current executable scope.** `add-stored-property@1` can target an exact
class, struct, or actor and insert one defaulted property into the target and
explicitly named representations. If `representations` is absent, it may use a
matching family from `.swiftassist/representations.yml`.

**Fixture design.** Use `Task` and `PersistedTask` with synthesized memberwise
construction compatible with the default. Do not claim export-adapter,
initializer, coding-key, or migration rewriting. The success variant expects a
`review` plan, the stable `stored-property-policy` approval, exact replace
operations, successful build/tests, and zero operations on re-plan.

**Required variants.**

1. lossless registry-backed propagation and successful apply;
2. absent `property.default` → `decisions-required`, decision
   `existing-value`, no operations;
3. malformed lossy registry without `lossPolicy` → `invalid-intent` error;
4. protected target → `protected`, no operations;
5. exact already-present property → automatic no-op after the satisfaction
   check is hardened;
6. same-name incompatible property → blocked/error, never a false no-op.

**What is proven.** Exact declarations received the requested property, prior
syntax-derived declaration/public surfaces were preserved, the package built
and tested in shadow, and the change was idempotent.

**What is not proven.** Persistence migration, encoding compatibility, mapper
completeness, or semantics of the chosen default.

### SA-SCENARIO-02 — Add an enum case and expose switch consequences

**Request.** Add `.archived` to `TaskStatus`.

**Current executable scope.** `add-enum-case@1` changes only the exact enum
declaration. Workspace-wide default-less switches are conservative manual
extension points because the current source index cannot establish their enum
identity.

**Fixture design.** Separate three facts that the draft conflated:

- a target with no affected exhaustive switch can apply successfully;
- a syntax-discovered switch can force a decision or block planning;
- a genuinely affected exhaustive switch left unchanged should make post-build
  verification fail and publish nothing.

**Required variants.**

1. successful declaration addition with `switchPolicy.unprovenCompleteness:
   review` and approval `enum-case-policy`;
2. omitted switch policy with default-less switches → `decisions-required`;
3. explicit `block` policy → `blocked`, no operations;
4. already-present case → automatic no-op;
5. affected exhaustive switch → failed proof and unchanged fixture bytes.

**What is proven.** The declaration addition is exact; switch uncertainty is
reported; uncompilable consequences cannot be published.

**What is not proven.** UI labels, filtering semantics, raw-value compatibility,
or complete switch identity.

### SA-SCENARIO-03 — Recompose an admitted source family

**Request.** Reduce a configured family of fragmented files while preserving
its declaration surface.

**Current executable scope.** `recompose-source-family@1` delegates to
`RecompositionEngine`, optionally selects a configured `family`, and maps the
engine's create/replace/delete operations into the generic transformation
runtime.

**Fixture design.** Reuse the smallest representative shapes already exercised
by `Tests/StrictSwiftTests/CohesionTests/RecompositionTests.swift`: an owner file, extension fragments,
deduplicable imports, separate production/test roles, and explicit source-family
configuration. Add an API surface and a consumer test so the equivalent
contract has independent pressure.

**Required variants.**

1. automatic admitted recomposition through `transform plan` and `apply`;
2. a selected review family requiring `recomposition-layout` approval;
3. protected/generated or unsupported source excluded/blocked according to the
   recomposition engine's actual assessment;
4. conditional-compilation ambiguity that produces no automatic operations;
5. declaration, public API, normalized diagnostics, build, test, and
   idempotence checks.

**What is proven.** The admitted family changes only by the declared physical
operations while its syntax-derived declaration/public surface and normalized
verification output remain equivalent.

**What is not proven.** A universal judgement that fewer files are better, or
equivalence outside the currently checked declaration and command surfaces.

### SA-SCENARIO-04 — Derive a bounded async protocol test double

**Request.** Generate a reusable actor-isolated test double for an async
throwing protocol.

**Current executable scope.** `derive-test-double@1` supports non-generic async
function requirements with supported parameter forms. The generated actor has
one immutable `@Sendable` handler per function and a string-keyed invocation
count. Variables, subscripts, associated types, synchronous requirements, and
generic requirements block generation.

**Fixture design.** Use a public `Sendable` protocol with uniquely named async
functions and a test that drives configured handlers and reads invocation
counts. Do not expect call capture or a generated reset facility.

**Required variants.**

1. supported async/throwing protocol → review, managed create, approval
   `managed-test-double`, successful consumer tests;
2. generic or associated-type requirement → blocked, no operations;
3. output outside a test source root → blocked;
4. existing unowned output → blocked;
5. manually changed owned output → exact regeneration plan and drift warning;
6. overloaded requirements → blocked after collision hardening.

**What is proven.** Generated bytes derive deterministically from the bounded
protocol surface, carry provenance, compile, pass their consumer tests, and
regenerate exactly.

**What is not proven.** That invocation counts alone make a good assertion, or
that unsupported protocol features can be mocked safely.

### SA-SCENARIO-05 — Generate an actor-backed in-memory repository

**Request.** Create a small actor-owned in-memory repository for one entity and
identifier.

**Current executable scope.** `actor-backed-repository@1` always creates a
public `NameProtocol` plus a public actor with value, values, save, and remove
operations. The architecture choice requires approval
`repository-architecture`. `managed` and `one-shot` ownership are supported.

**Fixture design.** Describe the actual generated architecture. Do not claim
that the recipe avoids a single-conformer protocol: it intentionally creates
one today. Use an explicit policy budget of two introduced types, one protocol,
and one file. Add actor-concurrency consumer tests.

**Required variants.**

1. managed in-memory repository and successful apply;
2. one-shot scaffold with the current persistence manual extension point;
3. existing unowned output → blocked;
4. protected/path-escaping output → blocked or error with no writes;
5. deliberately lower type/protocol budget → blocked plan;
6. edited managed output → regeneration after exact drift hardening.

**Admission issue.** Matching recipe/intent provenance currently causes an
automatic no-op without comparing expected bytes. This scenario remains
`hardening-required` for the managed-drift claim until that behavior matches
the test-double and state-machine recipes.

**What is not proven.** That a repository protocol is appropriate for a given
product, persistence durability, ordering of dictionary values, or cross-process
synchronization.

### SA-SCENARIO-06 — Generate a deterministic state machine

**Request.** Generate a sync state machine from explicit states, events, and
legal transitions.

**Current executable scope.** `state-machine@1` generates one managed `Sendable`
structure with nested `State`, `Event`, and `InvalidTransition` types. The
planner validates uniqueness, endpoints, unique state/event pairs, and
reachability. Unlisted pairs throw at runtime.

**Fixture design.** Treat the supplied transitions as the complete legal table,
not as a requirement to enumerate every state/event pair. Consumer tests check
every declared transition and representative invalid transitions independently
of the rendering code.

**Required variants.**

1. reachable machine → review, approval `state-machine-contract`, build/tests;
2. unreachable declared state → blocked, no operations;
3. duplicate `(state,event)` or undeclared endpoint → invalid-intent error;
4. existing byte-identical managed source → automatic no-op;
5. drifted managed source → exact regeneration;
6. shuffled transition ordering → identical generated output; state and event
   declaration order remains fixed because `CaseIterable` order is observable.

**What is proven.** The generated transition function corresponds to the
validated explicit table and has stable bytes.

**What is not proven.** Product correctness of the state vocabulary or side
effects; those remain in handwritten observers as the recipe already states.

---

## 9. Bounded recipe candidates

These entries belong in the catalog immediately but cannot carry executable
intents until a versioned recipe is registered.

### SA-SCENARIO-07 — Propagate a dependency through declared roots

**Proposed recipe.** `propagate-dependency@1`, T1, in-place, `refactor`, review.

Version 1 should require exact owner type, initializer/container declaration,
live provider, test provider, preview provider, and child forwarding sites. It
must preserve the repository's existing injection style and must not infer a
container, global, singleton, factory, or service locator.

**Admission gates.** Strict intent, authoritative project topology, exact
compiler/index identity for the declared construction-site closure,
recipe-specific signature propagation verification, successful builds/tests for
all affected targets, and zero unresolved declared sites after re-plan.

The current syntax index can supply useful leads but cannot prove call-site
completeness. The generic refactor verifier is insufficient.

### SA-SCENARIO-08 — Derive an explicit representation adapter

**Proposed recipe.** `derive-representation-adapter@1`, T2, managed or one-shot,
`managed-generation` or `additive`, review.

Each source and destination field must be classified as direct, renamed,
transformed, defaulted, omitted, or lossy with written policy. The recipe should
reuse `RepresentationRegistry` identities but needs a separate field-mapping
schema; the registry currently records family membership and projection policy,
not per-field conversions.

**Admission gates.** Strict intent, source-accurate field inventory, no
unclassified fields, type-compatible direct mappings, exact generated bytes,
lossless round-trip fixtures where claimed, and explicit directional fixtures
for lossy mappings.

### SA-SCENARIO-14 — Scaffold a cohesive SwiftUI feature slice

**Proposed recipe.** `scaffold-swiftui-feature@1`, T2, managed or one-shot,
`additive`, review.

The intent should supply the target, state/actions, existing domain command,
dependency seam if genuinely needed, preview data, and output ownership. It
must not generate domain behavior from prose.

The default recipe budget should be at most four files, four introduced types,
one protocol, and no protocol unless explicitly requested. A state-owner type
should be optional rather than automatic. Empty wrappers, service locators, and
one-file-per-method layouts are inadmissible shapes.

**Admission gates.** Strict intent, central source-role enforcement,
authoritative target membership, generated API snapshot, preview compilation,
focused tests, accessibility placeholders only where product content is
explicit, and architecture-budget enforcement.

### SA-SCENARIO-16 — Evolve a Codable model compatibly

**Proposed recipe.** `evolve-codable-model@1`, T1 only for admitted explicit
shapes; otherwise T3. In-place, `migration`, review or decisions-required.

The bounded T1 form may add a field only when coding keys, missing-key default,
encoding policy, old payloads, new payloads, and unknown-enum policy are all
explicit. Custom `init(from:)`, polymorphic decoding, version-dependent
transforms, or semantic derivation move the scenario to T3.

**Admission gates.** Strict intent, historical payload fixtures, a registered
Codable compatibility verifier, old decode, new encode, supported-value
round-trips, explicit unknown-value behavior, build/tests, and idempotence.

The current `add-stored-property@1` is not this recipe and must not be used as a
substitute.

### SA-SCENARIO-17 — Add an App Intent that reuses domain behavior

**Proposed recipe.** `add-app-intent@1`, T2, managed/one-shot plus bounded
in-place registration, `additive`, review.

The intent explicitly names the existing domain command, App Intent target,
parameters, entity/query types, availability, shortcut metadata, routing site,
and output paths. Generated `perform()` code delegates to the declared domain
operation and must not duplicate task-completion behavior.

**Admission gates.** Strict intent, transformation access to hash-bound Apple
project evidence, authoritative target membership, availability checks,
framework import validation, exact registration diff, architecture budgets,
build/tests for the affected Apple targets, and a manual extension point for
product-specific presentation.

### SA-SCENARIO-18 — Add a typed destination and deep link

**Proposed recipe.** `add-navigation-destination@1`, T1, in-place, `additive`
for a purely additive router or `refactor` when existing signatures change,
review.

The intent must name the route type/case/payload, URL pattern and parser,
router, platform presentation sites, and restoration policy. Version 1 should
support one declared navigation architecture rather than synthesize a new one.

**Admission gates.** Strict intent, exact route and switch identity, duplicate
URL-pattern detection, parser fixtures for valid/invalid URLs, round-trip route
fixtures where restoration is claimed, affected-platform builds/tests, and a
recipe-specific route propagation verifier.

---

## 10. Evidence milestones and conservative abstention

These scenarios are valuable precisely because they define what SwiftAssist
must not currently automate. Their first executable form may be a read-only
inspection packet or a registered T3 recipe that returns decisions-required
with no operations.

### SA-SCENARIO-09 — Migrate a callback API to async/throws

Required decisions are continuation type, single-resume contract, callback
ordering, error identity, cancellation bridge, executor/actor isolation, and
compatibility-wrapper lifetime. A build cannot prove these properties.

Admission requires compiler identity, control-flow validation of every resume
path, explicit cancellation fixtures, double-callback fixtures, error mapping
tests, compatibility API checks, and a callback-continuation verifier. Until
then the scenario must return decisions and source locations only.

### SA-SCENARIO-10 — Establish explicit task ownership

Required decisions are lifecycle owner, cancellation point, result/error
consumer, task-local and priority inheritance, and whether detached execution
is intentional. Syntax can identify `Task {}` and `Task.detached` candidates but
cannot infer the correct owner.

Admission requires exact task/reference identity, owner and cancellation
fixtures, lifecycle-specific tests, and a recipe verifier that demonstrates no
lost required result. T3 must never choose an owner automatically.

### SA-SCENARIO-11 — Harden actor reentrancy

The intent may select immutable capture, generation-token validation,
post-await revalidation, phase splitting, or a non-suspending mutation helper.
SwiftAssist must not rank these as equivalent rewrites.

Admission requires compiler identity, suspension-point and state-access
analysis, an explicit strategy, invariant-specific concurrent tests, and a
recipe verifier. The current generic refactor contract adds no semantic proof.

### SA-SCENARIO-12 — Propagate Sendable and isolation contracts

The scenario covers approved protocol, conformer, closure, generic, and managed
test-double changes. Every `@unchecked Sendable` requires its own stable
approval and written invariant. `@MainActor` may not be added merely to silence
a diagnostic.

Admission requires hash-bound compiler diagnostics, exact declaration and
conformance identities, unsupported reference-state checks, affected-target
rebuilds, diagnostic closure, and managed-output propagation. Transformation
planning cannot currently ingest the required compiler/index evidence.

### SA-SCENARIO-13 — Correct SwiftUI state ownership

Required intent names the source of truth, creation site, lifetime owner,
identity persistence, child mutation rights, and environmental ownership.
Property wrappers are lifecycle contracts, not interchangeable tokens.

Initial product value should be a bounded context/decision packet. Source
mutation remains inadmissible until an admitted SwiftUI shape, exact use-site
identity, preview/runtime fixtures, and lifecycle-specific verifier exist.

### SA-SCENARIO-15 — Evolve a persistence schema

Required intent names old/new schema identities, optionality/default or
derivation, relationship behavior, CloudKit assumptions, failure policy,
historical stores, and round-trip expectations.

Admission requires transformation-bound project evidence, historical store
fixtures, an isolated migration runner, post-migration invariant and round-trip
checks, CloudKit schema/entitlement constraints where relevant, explicit
failure behavior, and rollback of source publication on verifier failure.
Neither `add-stored-property@1` nor the generic migration contract provides
this proof.

### SA-SCENARIO-19 — Optimize a measured hot path

Only a small registry of admitted equivalent operators should ever be T0: for
example, hoisting demonstrably invariant construction when initialization,
thread safety, and lifetime are unchanged. Other changes remain T3.

Admission requires a bound baseline workload, behavioral fixtures, an
allowlisted runtime benchmark verifier, warm-up/sample policy, noise handling,
minimum improvement, accepted-output equality, and no regression gate. Agent
benchmark records and SwiftAssist's own performance gates are different
measurements and cannot satisfy this scenario.

---

## 11. Platform scenario

### SA-SCENARIO-20 — Coordinate saved plans and suite planning

**Request.** Detect conflicts and stale assumptions before independently
publishing changes planned by multiple actors or across repositories.

**Current executable scope.** `TransformationCoordinator.conflicts` compares
saved plans with the same `projectRootSHA256` and reports overlapping operation
paths or affected symbols. `transform suite-plan` plans intents across sorted
repositories and reports blocked results and conflicts. It is read-only.

`TransformationEngine` separately rejects stale source/topology, preserves the
dirty and untracked baseline in its shadow, prevents publication after failed
verification, and publishes one repository campaign atomically with recovery.

**Required executable variants.**

1. two same-repository plans with an overlapping path;
2. two plans whose paths differ but affected symbols overlap;
3. a non-overlapping same-repository pair with no reported conflict;
4. a plan made stale by an earlier applied campaign, rejected before
   publication;
5. a dirty and untracked baseline preserved through shadow verification;
6. a verification failure with no publication;
7. a fault-injected single-repository transaction restored from its journal;
8. read-only suite planning for two fixture repositories.

**Explicit limitations.** This is saved-plan collision detection, not agent
locking, scheduling, leases, merge conflict resolution, or global symbol
identity. Plans from different project-root identities are not compared for
symbol conflict. Suite planning does not apply anything, and there is no atomic
cross-repository transaction.

The scenario should be renamed if future coordination semantics expand; it
must never use “multi-agent atomic apply” for today's behavior.

---

## 12. Scenario verification policy

Every implemented scenario inherits `Documentation/TransformationAcceptance.md`.
The portfolio adds the following concrete harness contract.

### 12.1 Catalog integrity

- exactly one descriptor exists for each `SA-SCENARIO-01` through
  `SA-SCENARIO-20`;
- all IDs, proposal references, and paths are unique and normalized;
- installed recipe references resolve to the executable registry;
- proposed recipe references do not resolve to the executable registry;
- the generated scenario reference is byte-current;
- a roadmap entry cannot contain an executable intent;
- no T3 target declares `automatic` as an allowed assessment.

### 12.2 Planning

For each executable variant, assert:

- exact assessment or typed error;
- operation kind, relative path, input/output hash, and affected symbols;
- exact decisions, approvals, extension points, warnings, and blockers;
- effective budgets and metrics;
- byte-identical repeated plan and blobs within the same fixture root;
- zero operations for every blocked, protected, or decisions-required plan.

### 12.3 Apply and proof

For each apply variant, assert:

- recorded non-empty provenance for every approval;
- exact baseline copied into the shadow;
- declared-diff equality;
- required parse, change-contract, idempotence, build, test, and managed checks;
- expected after-tree bytes;
- no undeclared path changes;
- no active recovery journal after successful publication.

### 12.4 Failure safety

For every stale, tampered, blocked, invalid, failed-verification, or
fault-injected variant, compare the complete fixture tree before and after,
excluding only the declared run-artifact directory. No source or project file
may change.

### 12.5 Managed output

Every scenario that claims managed ownership must demonstrate:

- exact provenance;
- byte-identical regeneration;
- idempotent no-op when unmodified;
- a deterministic replacement or explicit failure after manual drift;
- no silent retention of the edit.

A recipe that only checks provenance may be demonstrated as implemented, but
it cannot pass this acceptance gate.

### 12.6 Semantic and migration claims

T3 scenarios never become automatic. `migration` and `refactor` scenarios need
named recipe-verifier checks in addition to the generic
`semantic-change-approval` check. A missing verifier is a blocked admission
gate, not a warning.

---

## 13. CI and generated documentation

`Scripts/verify-scenarios.sh` should delegate test execution to the repository's
supported runner:

```bash
Scripts/run-tests.sh --filter ScenarioAcceptanceTests
```

The CI design should have three cost tiers:

1. **Catalog lane, every pull request:** schema validation, stable references,
   registry cross-checks, generated-reference diff, and documentation-only
   roadmap validation.
2. **Fixture lane, every pull request:** deterministic planning plus build/test
   apply for the six current recipes and coordination fixtures.
3. **Extended lane, scheduled/release:** fault injection, recovery, all managed
   drift cases, historical migrations, runtime benchmarks, and retained matched
   agent benchmark validation.

No lane should make network package resolution implicit. Fixtures should use
small local packages and the external scratch behavior already enforced by
`Scripts/run-tests.sh`.

`Documentation/ScenarioReference.generated.md` is generated from the scenario
catalog and joined with the executable recipe registry. It labels every entry
with availability. It must never hand-copy a recipe count or current recipe
metadata. The existing
`Documentation/TransformationReference.generated.md` remains the sole generated
reference for executable recipes.

Scenario READMEs may explain product quality in prose, but expected status,
recipe identity, operations, and checks come from canonical executable
artifacts wherever the entry is implemented.

---

## 14. Delivery plan

### Phase 0 — Correct the acceptance substrate

1. Add strict scenario metadata types and stable proposal references.
2. Add portable canonical plan/proof projections.
3. Add central ownership/source-role validation.
4. Add strict per-recipe intent-schema support.
5. Harden current stored-property, test-double, and actor-repository
   satisfaction/drift behavior.
6. Add the read-only scenario catalog command and generated reference.

Exit criterion: the catalog can distinguish executable authority from roadmap
metadata, and current managed/role claims are mechanically enforceable.

### Phase 1 — Admit the current portfolio

Build fixtures for SA-SCENARIO-01 through SA-SCENARIO-06 and the platform
fixture SA-SCENARIO-20. Reuse existing unit-test helpers only where they exercise
the same public plan/apply path; scenario expectations remain separate,
reviewable artifacts.

Exit criterion: every implemented claim has success, abstention/failure,
determinism, idempotence, and publication-safety coverage.

### Phase 2 — Add bounded recipe verification

Implement the recipe-verifier registry, evidence-bound planning inputs, and
historical fixture runner. Preserve old plan readers and bind every verifier
identity and artifact hash into new plans/proofs.

Exit criterion: a recipe can require evidence stronger than generic build/test
booleans, and missing evidence deterministically blocks planning or apply.

### Phase 3 — Admit high-value recipe candidates

In order:

1. SA-SCENARIO-08 representation adapters;
2. SA-SCENARIO-16 bounded Codable evolution;
3. SA-SCENARIO-07 dependency propagation;
4. SA-SCENARIO-18 typed navigation;
5. SA-SCENARIO-17 App Intents;
6. SA-SCENARIO-14 SwiftUI feature scaffolding.

Each recipe is independently versioned and registered only after its positive,
negative, ambiguous, drift, determinism, idempotence, and proof fixtures pass.

### Phase 4 — Deliver useful T3 decision packets

Add bounded read-only inspection/decision output for SA-SCENARIO-09 through
SA-SCENARIO-13 and SA-SCENARIO-15. This phase does not require source-writing to
be valuable.

Exit criterion: the agent receives exact locations, unavailable evidence,
allowed strategies, and stable decision IDs without unsafe operations.

### Phase 5 — Admit semantic mutation selectively

Only admit a T3 operation when its specific evidence and verifier contract has
been adjudicated on neutral fixtures and a separately authorized disposable
real-code snapshot. SA-SCENARIO-19 additionally requires the runtime benchmark
gate.

There is no requirement that every T3 scenario eventually mutate source. A
permanent, high-quality abstention boundary is an acceptable outcome.

---

## 15. Success criteria

The proposal is complete when:

1. all twenty stable scenario descriptors and READMEs are present;
2. the generated catalog distinguishes installed, hardening-required,
   candidate, and evidence-milestone entries;
3. every installed recipe scenario executes in CI through the public engine;
4. SA-SCENARIO-20 proves the current coordination boundary without claiming
   cross-repository atomicity;
5. no proposed recipe has an executable intent or appears in the generated
   transformation reference;
6. every no-operation, blocked, protected, stale, tampered, and failed variant
   proves no source publication;
7. every claimed managed scenario proves exact drift behavior;
8. every migration claim uses historical fixtures and a registered verifier;
9. every performance claim uses a registered runtime measurement gate;
10. every T3 scenario remains non-automatic;
11. unknown intent and scenario keys fail closed;
12. checked-in expectations are portable while in-run plans remain
    byte-deterministic;
13. selected matched agent benchmark records pass
    `swiftassist benchmark compare` without correctness regression;
14. architecture budgets constrain generated surface without being presented
    as a universal quality score;
15. agents can cite a stable `SA-SCENARIO-NN` or `SA-GATE-*` reference for every
    capability claim or refusal.

---

## 16. Risks and mitigations

### Documentation implies executable authority

**Mitigation:** separate the scenario catalog from the recipe registry; forbid
intent files for future entries; generate availability labels.

### Golden files become path- or timing-dependent

**Mitigation:** compare canonical projections across checkouts and raw bytes
only within the same fixture root; retain raw artifacts for diagnosis.

### Scenario fixtures merely duplicate unit tests

**Mitigation:** exercise public planning/apply boundaries and verify end-to-end
proofs, while keeping low-level edge cases in unit tests.

### Generated examples bless weak generated architecture

**Mitigation:** document exact current output, add architecture budgets, and
mark known recipe gaps as hardening-required. In particular, do not claim the
current actor repository avoids a single-conformer protocol.

### Generic build/test success is mistaken for semantic proof

**Mitigation:** require named recipe verifiers for migration, refactor,
concurrency, lifecycle, compatibility, and performance claims.

### CI becomes prohibitively expensive

**Mitigation:** small local fixture packages, shared external SwiftPM scratch,
plan-focused pull-request coverage, and scheduled fault/migration/performance
lanes.

### Metrics are gamed

**Mitigation:** budgets remain bounded safety constraints and review inputs,
not a quality score. Scenario acceptance evaluates cohesive behavior and
explicit decisions as well as counts.

### T3 placeholders create pressure to automate

**Mitigation:** treat decision packets and permanent abstention as successful
product outcomes; require separate admission evidence for every source-writing
subcase.

---

## 17. Recommendation

Adopt the twenty entries as a long-term acceptance portfolio, not as a promise
of twenty current recipes.

Start by creating the catalog and hardening the six registered recipes where
their present behavior is weaker than the proposed claims. Then ship seven
implementation-backed demonstrations: six recipe scenarios plus the saved-plan
coordination scenario. Add the bounded recipe candidates only after strict
intent and recipe-specific verifier infrastructure exists. Keep the semantic
scenarios as evidence milestones and decision packets until their claims can be
independently tested.

The portfolio should communicate one consistent standard:

> SwiftAssist support means the exact recipe is registered, every semantic
> input is explicit, required evidence is available, the plan is deterministic,
> the recipe-specific contract is independently verified, ambiguity produces
> no operation, and publication cannot damage unrelated work.

That standard makes the library useful to coding agents, reviewers, and the
recipe roadmap without allowing examples to outrun the implementation.

---

## Appendix A — Primary implementation references

- `Sources/StrictSwiftCore/Transformation/TransformationIntent.swift`
- `Sources/StrictSwiftCore/Transformation/TransformationModels.swift`
- `Sources/StrictSwiftCore/Transformation/TransformationRegistry.swift`
- `Sources/StrictSwiftCore/Transformation/TransformationEngine.swift`
- `Sources/StrictSwiftCore/Transformation/ChangeContractVerifier.swift`
- `Sources/StrictSwiftCore/Transformation/TransformationCoordination.swift`
- `Sources/StrictSwiftCore/Transformation/AtomicWorkspaceTransaction.swift`
- `Sources/StrictSwiftCore/Transformation/Recipes/`
- `Sources/StrictSwiftCore/Workspace/WorkspaceBuilder.swift`
- `Sources/StrictSwiftCore/Workspace/SourceDocumentIndex.swift`
- `Sources/StrictSwiftCore/Workspace/RepresentationRegistry.swift`
- `Sources/StrictSwiftCore/Cohesion/`
- `Sources/StrictSwiftCLI/Commands/TransformCommand.swift`
- `Tests/StrictSwiftTests/TransformationTests/TransformationEngineTests.swift`
- `Tests/StrictSwiftTests/CohesionTests/RecompositionTests.swift`
- `Documentation/TransformationEngine.md`
- `Documentation/TransformationAcceptance.md`
- `Documentation/TransformationReference.generated.md`
- `Documentation/AgentBenchmarks.md`

## Appendix B — Proposal reference glossary

| Reference | Meaning |
| --- | --- |
| `SA-GATE-STRICT-INTENT` | The exact versioned recipe schema rejects unknown, missing, ill-typed, and incompatible fields. |
| `SA-GATE-OWNERSHIP` | Operation paths and source roles are valid for the declared ownership and descriptor. |
| `SA-GATE-RECIPE-VERIFIER` | A versioned independent verifier is bound into the plan and proof. |
| `SA-GATE-COMPILER-IDENTITY` | Required compiler/index/project evidence is authoritative, source-covered, hash-bound, and available during planning. |
| `SA-GATE-HISTORICAL-FIXTURES` | Versioned prior data/store fixtures pass the declared compatibility or migration checks. |
| `SA-GATE-RUNTIME-MEASUREMENT` | A bound runtime workload demonstrates the declared improvement without accepted-output regression. |
| `SA-GATE-CANCELLATION` | Cancellation ownership, propagation, and observable behavior are explicit and independently tested. |

## Appendix C — Implemented outcome

The proposal has been executed without converting evidence milestones into
unsafe semantic mutation authority.

- `Acceptance/Scenarios/catalog.yml` covers exactly twenty strict manifests,
  fifty-five canonical expected artifacts, fixture sources, intents and local
  READMEs.
- `swiftassist scenarios list`, `show` and `reference` expose the separate
  scenario catalog. The transformation registry remains the only mutation
  authority.
- All recipe intents use declared strict schemas. Unknown keys and wrong value
  shapes fail closed.
- The engine centrally enforces descriptor source roles, managed output roots,
  architecture budgets and ownership before admitting operations.
- `VerificationContractDescriptor.recipeVerifier` binds a named verifier into
  the saved plan. Migration and refactor operations are rejected when no
  recipe verifier is bound, and apply fails if the recipe does not emit the
  named check.
- Scenarios 1–8, 14, and 16–18 are executable bounded recipe fixtures.
  Scenario 20 is an executable platform fixture. Scenarios 9–13, 15, and 19
  are installed read-only evidence-packet recipes: incomplete intent returns
  `decisions-required`; a complete packet remains `blocked`; neither path can
  contain operations.
- The newly admitted v1 recipes deliberately support less than their long-term
  scenario: direct/renamed representation adapters, exact anchored dependency
  and navigation sites, a two-type/one-file SwiftUI scaffold, optional
  same-key Codable evolution, and a one-parameter App Intent delegating to an
  existing static async domain command.
- `Scripts/verify-scenarios.sh` executes catalog, recipe, coordination and
  generated-reference checks. `.github/workflows/scenario-acceptance.yml`
  makes that contract a pull-request gate.

The evidence milestones remain open for future source-writing admission. In
particular, this implementation does not claim callback single-resume proof,
task lifetime completeness, actor invariant proof, compiler-complete Sendable
propagation, SwiftUI lifecycle proof, old-store persistence migration, or a
runtime application benchmark gate. Their executable result is safe
abstention, exactly as required by the corresponding scenario references.
