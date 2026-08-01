# SwiftAssist change quality governance

## Repository-grounded proposal for evidence-labelled change review, architectural coherence, requirement evidence, test challenge, and longitudinal repository health

- **Status:** high-level product and architecture proposal
- **Version:** 0.1
- **Date:** 1 August 2026
- **Product:** SwiftAssist 3
- **Repository baseline:** `b4a1bd2` (`feat: evolve StrictSwift into SwiftAssist v3`)
- **Relationship to existing work:** proposed read-only review layer over the implemented analysis, workspace-intelligence, transformation, verification, and agent-reporting foundations

---

## 1. Executive decision

SwiftAssist should add a change-scoped quality-governance capability, but it
should not add a subjective quality scorer, an AI-authorship detector, or a
second architecture configuration system.

The new capability should answer a narrower and more defensible question:

> Given an exact baseline, the exact candidate workspace, the repository's
> existing policy, and any explicit feature specification, what changed, which
> declared constraints are satisfied or violated, what review leads are
> supported, and what remains unproven?

The recommended public surface is one coordinated command family:

```text
swiftassist review change
swiftassist review challenge
swiftassist review compare
```

`review change` is the primary operation. It compares two SHA-256-bound
workspace snapshots, inventories the structural delta, runs existing analysis,
evaluates explicit change policy, associates declared requirement evidence,
and emits one bounded report.

`review challenge` is an optional, expensive follow-up. It applies a bounded
registry of mutations only in disposable shadow workspaces and records whether
the selected tests distinguish each compiling mutation.

`review compare` compares two saved review/health artifacts. It reports
dimension-by-dimension repository trends without reducing them to an
"entropy score."

Pre-task guidance should remain part of the implemented intelligence surface:

```text
swiftassist inspect context SYMBOL
```

It should be enriched with applicable policy, declared architectural exemplars,
known exceptions, and prior accepted review artifacts. A new top-level `brief`
command would duplicate a command that already exists.

This design preserves the current authority model:

```text
Analysis and review       read source and emit evidence
Inspect                   returns bounded, evidence-labelled context
Transform plan            writes artifacts, never source
Transform apply           remains the only generic source-write boundary
Review challenge          mutates disposable shadows only
```

An advisory review packet must never become transformation authority. If a
developer decides to change source in response, that work remains either a
handwritten edit, a narrow admitted `fix`, or a separately authorised
`transform plan` / `transform apply` campaign.

---

## 2. What is already implemented

The supplied vision was written as though repository intelligence and the
generic transformation runtime were future foundations. On the inspected
baseline, those foundations are already present and should be treated as the
starting point.

### 2.1 Product and command surface

`Package.swift` defines SwiftAssist 3 as the primary product while retaining
the StrictSwift compatibility products. `SwiftAssistCLI` currently registers:

```text
check       ci           baseline      explain
rules       evidence     fix           feedback
benchmark   inspect      transform      recompose
```

The proposal therefore adds `review`; it does not re-propose `inspect`,
`transform`, recipe discovery, conflict detection, suite planning, or the
SwiftAssist rebrand.

### 2.2 Immutable workspace intelligence

`WorkspaceLoader` already supplies path-confined discovery, concurrent parsing,
SwiftPM target membership, source-role classification, exact source hashes, a
topology hash, and an immutable `WorkspaceSnapshot`.

`SourceDocumentIndex` already indexes:

- declarations and their source-bound identities;
- syntax references;
- construction-site candidates;
- conformances;
- switch sites;
- conservative test associations.

Its current declaration `signature` is the trimmed physical declaration line,
not a complete multiline declaration header. Exact signature and public-surface
delta therefore require a small source-accurate index extension; the proposal
does not treat the current string as a complete API model.

`ImpactAnalyzer` and `ContextAnalyzer` already produce compact packets with
`ImpactCompleteness` values of `authoritative`, `conservative`,
`not-proven-complete`, or `unavailable`. `InspectCommand` exposes those packets
under deterministic byte and item budgets through `BoundedReportWriter`.

The current limitation is explicit in the implementation: a build-free
workspace query has authoritative syntax bytes, may have authoritative SwiftPM
topology, and has no semantic, index, or compiler capability. Review must not
silently upgrade those name-based relationships.

### 2.3 Evidence-tiered analysis

The rule system already distinguishes:

- `EvidenceTier.deterministic` from `EvidenceTier.advisory`;
- syntax, semantic, compiler, index, and project-graph provenance;
- required capabilities and explicit abstention;
- gateable findings from non-gateable review leads;
- production and test source roles;
- stable finding IDs and typed decision packets.

The existing architecture and testing surface is relevant to quality review:

- deterministic configured dependency and source-family checks;
- advisory coupling and file-fragmentation analysis;
- advisory executable-region duplication packets from `DuplicationAnalyzer`;
- assertion, isolation, determinism, flaky-pattern, and timeout test rules;
- complexity and declaration-size rules.

Review should compose those facts and findings at change scope. It should not
fork the rule registry or restate the rule catalogue in a new policy file.

### 2.4 Transformation policy and proof

The generic transformation runtime is implemented. It has:

- exact versioned `TransformationIntent` values;
- a validated `TransformationRegistry`;
- content-addressed schema-2 plans and blobs;
- `ArchitectureBudgets` and `TransformationMetrics`;
- explicit transformation assessments and approvals;
- mechanical `ChangeContract` values;
- fresh replanning and idempotence;
- shadow build, test, parse, and SwiftAssist verification;
- declared-diff enforcement;
- atomic publication and recovery;
- schema-1 `TransformationProofBundle` records;
- managed-source provenance headers;
- conflict and suite planning;
- matched agent benchmark records and executable adoption gates.

These contracts should be consumed where useful, not duplicated. In
particular:

- the existing `ChangeContract` describes the mechanical envelope of a recipe;
  it is not a feature acceptance specification;
- `TransformationIntent` supplies inputs to one recipe; it is not a general
  product-requirement document;
- `ArchitectureBudgets` describe generated/transformed operations; arbitrary
  handwritten change metrics need their own names and semantics;
- a successful `TransformationProofBundle` proves the declared campaign gates,
  not that the feature is desirable or complete.

### 2.5 Reusable isolated execution

`CampaignShadowWorkspace` already creates an exact disposable copy of the dirty
and untracked working state, using a detached Git worktree plus overlay when
possible and a confined content copy otherwise. `CampaignProcessRunner` already
provides argv-based execution, timeouts, output capture, and optional network
denial.

Those services are the right substrate for test challenge. They currently live
in `Cohesion/RecompositionVerificationSupport.swift` even though the generic
transformation engine also uses them. Before a third client is added, they
should be extracted behind neutral internal verification-workspace APIs while
preserving recomposition and transformation behavior.

---

## 3. The remaining product problem

SwiftAssist can prove many local or configured facts and can safely execute an
authorised deterministic campaign. It does not yet represent a change as a
first-class object.

That leaves several questions spread across manual repository exploration,
separate commands, and human review:

- What declarations, imports, targets, and public signatures changed relative
  to the selected baseline?
- Did the change add a configured architecture violation or exceed an explicit
  feature budget?
- Does a new type diverge from an explicitly declared exemplar?
- Is a new protocol supported by known conformers, or is completeness
  unavailable?
- Does the candidate add a second API convention on a comparable surface?
- Which feature requirements have executed evidence, which have only advisory
  support, and which are unassessed?
- Do selected tests fail when a bounded behavior-bearing expression changes?
- Is repository growth becoming more fragmented, coupled, or publicly exposed
  across accepted changes?
- Which files were produced by a SwiftAssist plan, and which lineage is merely
  asserted by external metadata?

The important unit is not "AI-generated code." It is an exact repository
change. The same governance must apply to human, agent, generated, and mixed
work. Authorship is neither reliable evidence nor relevant authority.

---

## 4. Goals and non-goals

### 4.1 Goals

1. Make the exact structural shape of a candidate change visible.
2. Reuse configured architecture rules instead of creating parallel policy.
3. Evaluate change-specific budgets and constraints only when explicitly
   declared.
4. Compare APIs and architectural shapes with declared exemplars, with honest
   completeness.
5. Bind feature requirements to concrete structural or executed evidence.
6. Challenge changed production behavior with bounded isolated mutations.
7. Track factual repository-health dimensions across saved snapshots.
8. Enrich agent context before implementation with applicable policy and known
   examples.
9. Keep every conclusion evidence-labelled, reproducible, and bounded.
10. Preserve all current mutation-authority boundaries.

### 4.2 Non-goals

SwiftAssist should not:

- detect whether code was written by AI;
- emit an AI-slop percentage or universal quality score;
- infer product intent from code, a branch name, or a commit message;
- infer a repository's architecture from naming and then gate on that guess;
- treat file, protocol, mock, or line counts as defects by themselves;
- call a passing test proof that a requirement is correct;
- call a test failure proof that every mutation was behaviorally meaningful;
- infer feature boundaries from arbitrary Git commits for historical metrics;
- fetch remote branches or packages silently during review;
- write source, resolve review findings, or apply mutations to the candidate;
- make the build plugin run expensive review or mutation campaigns implicitly;
- add a hidden telemetry database or background repository-health daemon;
- replace code review, product judgment, accessibility review, migration runs,
  performance measurement, or security threat modeling.

---

## 5. Product model

Quality governance should be a read-only change-analysis layer spanning the
existing planes, not a fifth source of authority.

```text
Baseline revision or directory          Exact current workspace
              │                                   │
              ▼                                   ▼
       ReviewSnapshot A                    ReviewSnapshot B
              └──────────────┬────────────────────┘
                             ▼
                    Change inventory
                             │
              ┌──────────────┼──────────────┐
              ▼              ▼              ▼
       Existing analysis  Review policy  Feature specification
              │              │              │
              └──────────────┼──────────────┘
                             ▼
                Evidence-labelled review report
                             │
                  optional explicit follow-up
                             ▼
               Isolated bounded test challenge
```

The resulting workflow is:

```bash
swiftassist inspect context TaskProgress \
  --budget-bytes 12000 --format agent

swiftassist review change \
  --base origin/main \
  --specification .swiftassist/features/task-progress.yml \
  --format agent

swiftassist review challenge \
  --review .swiftassist/reviews/task-progress/review.json \
  --maximum-mutations 8 \
  --format agent

swiftassist review compare \
  accepted-baseline.json \
  .swiftassist/reviews/task-progress/review.json \
  --format agent
```

`--base` must resolve to a locally available revision. SwiftAssist must never
fetch it. Non-Git use should be supported with an explicit `--before PATH`.
Exactly one baseline source is accepted.

The candidate is the exact current working state, including dirty and untracked
files. The report records both snapshot hashes and the resolved base commit when
Git supplied the baseline. The base revision and candidate must be materialised
without changing the active checkout.

A `ReviewSnapshot` needs two synchronized views:

- a repository-content identity map for exact in-scope file bytes, including
  Swift files excluded from analysis and relevant non-Swift project/resource
  files;
- the existing `WorkspaceSnapshot` for configured, parsed, analyzable Swift
  source and evidence-labelled index queries.

This distinction is required by the current code. `WorkspaceLoader` applies the
analysis include/exclude policy before it constructs `WorkspaceSnapshot`, so a
generated or otherwise excluded Swift file may be intentionally absent. Review
must still inventory that file and label it `not-analyzed`; it must not pretend
the file did not change or parse it in defiance of analysis policy.

---

## 6. One coordinated command family

### 6.1 `swiftassist review change`

Initial form:

```bash
swiftassist review change \
  (--base REVISION | --before DIRECTORY) \
  [--specification FILE] \
  [--policy FILE] \
  [--output DIRECTORY] \
  [--format human|json|agent] \
  [--budget-bytes 12000] \
  [--max-items 20]
```

It should produce:

- exact added, removed, modified, and byte-identical moved Swift files;
- exact relevant non-Swift file changes, classified separately from parsed
  source evidence;
- source-role and target deltas;
- declaration additions, removals, and changed source-accurate syntax headers;
- import and available dependency-topology deltas;
- syntax-derived public API delta, labelled with its limitations;
- protocol declarations and conservative conformer deltas;
- changed test declarations;
- managed, configured-generated, and unclassified source ownership;
- current configured rule findings on the changed surface;
- exact policy checks and advisory architecture packets;
- feature-requirement evidence status when a specification is supplied;
- repository-health dimensions for the candidate;
- capability, abstention, truncation, and artifact metadata.

Changed-file classification should be conservative:

- a move is deterministic only when removed and added bytes have the same
  SHA-256 identity;
- a similarity-based rename remains an advisory lead or an add/remove pair;
- a file is SwiftAssist-managed only when its provenance header and referenced
  plan/intent can be validated;
- generated-looking paths or headers may satisfy an explicit configured rule,
  but should otherwise be reported as `unclassified`, not proven generated.

The command should not claim to infer a semantic purpose. If no feature
specification supplies a purpose, the report describes only the observed
change surface.

### 6.2 `swiftassist review challenge`

Initial form:

```bash
swiftassist review challenge \
  --review REVIEW_JSON \
  [--tests full|selected] \
  [--maximum-mutations 8] \
  [--operator OPERATOR_ID] \
  [--format human|json|agent]
```

The saved review binds the candidate snapshot and changed production paths.
Challenge must reject a stale current workspace rather than silently mutate a
different candidate.

The initial mutation registry should remain deliberately small. Suitable
operators include:

- invert a Boolean literal or a supported Boolean condition;
- replace a supported comparison with its adjacent boundary variant;
- remove one supported emitted event expression;
- replace a collection-return expression with an empty collection;
- replace an optional-return expression with `nil`;
- skip one supported state-transition assignment.

Every operator needs exact SwiftSyntax shape predicates. Operators are versioned
and registered like recipes or rules, with deterministic IDs and generated
documentation. They are not arbitrary text substitutions.

For each mutation, SwiftAssist should:

1. create a fresh exact shadow of the candidate;
2. prove the selected baseline test command passes before challenge begins;
3. apply one mutation to exact source bytes in the shadow;
4. parse the changed file;
5. build the mutation separately;
6. run the declared selected or full test command only if it builds;
7. store command output by hash and discard the shadow;
8. prove the active candidate snapshot did not change.

Outcomes must be distinct:

| Outcome | Meaning |
| --- | --- |
| `invalid` | The mutation did not parse or compile; it provides no test-strength evidence |
| `killed` | The mutation compiled and the selected tests failed |
| `survived` | The mutation compiled and the selected tests passed |
| `timed-out` | The configured build or test budget expired |
| `unassessable` | The baseline was not green or required execution capability was unavailable |

"Killed" and "survived" are deterministic observations about the exact
mutation and exact selected command. The architectural interpretation remains
advisory. Selected-test relevance is conservative unless a repository-authored
test mapping makes it authoritative.

### 6.3 `swiftassist review compare`

Initial form:

```bash
swiftassist review compare BASELINE_REPORT CANDIDATE_REPORT \
  [--format human|json|agent]
```

The comparison requires compatible metric schema, scope, and policy identity.
It reports each dimension independently:

- production/test Swift file count;
- declarations and protocols;
- syntax-derived public API surface;
- import/dependency edges and cycles where topology is authoritative;
- single-conformer protocol candidates and their completeness;
- fragmentation decision packets;
- duplication decision packets;
- suppressions, baselined findings, and review exceptions;
- build/test duration when recorded under comparable commands;
- mutation survival by operator and selected test scope;
- agent-visible context bytes when a matched benchmark record is linked.

There is no weighted aggregate. A report may factually say that files grew
faster than declarations or that public syntax expanded while product
requirements remained unchanged; the engineering interpretation remains
explicitly separate.

---

## 7. Persisted artifacts and bindings

The review command should follow the transformation engine's content-addressed
artifact discipline without adopting transformation authority.

```text
.swiftassist/reviews/REVIEW_ID/
  request.json
  review.json
  health.json
  logs/
  challenge.json             # optional
  artifacts/                 # overflow from bounded stdout
```

Recommended persisted format identifiers are
`swiftassist-review-request`, `swiftassist-change-review`,
`swiftassist-repository-health`, and `swiftassist-test-challenge`, each starting
at schema 1. Compact agent envelopes use `schemaVersion` and an `agent-...`
format, matching the existing distinction between persisted transformation
artifacts and bounded agent reports.

The full review artifact should bind:

- schema and format;
- tool version;
- resolved base revision, when present;
- baseline repository-content, source, and topology hashes;
- candidate repository-content, source, and topology hashes;
- analysis-configuration hash;
- rule-registry fingerprint;
- review-policy hash;
- feature-specification hash, when present;
- linked transformation plan/proof hashes, when validated;
- every evidence command and output hash;
- deterministic inventory and health metrics;
- review findings, requirement states, exceptions, and limitations.

Agent stdout remains a bounded index containing stable IDs, counts, evidence,
changed paths/symbols, requirement states, blockers, and artifact references.
Full source, full diffs, test output, and mutation content stay in artifacts.

Repository-content enumeration needs a canonical exclusion contract for VCS
metadata, build products, dependency checkouts, scratch directories, and the
review output directory itself. The exact excluded roots are recorded in the
report. Policy and specification files that affect the result are bound
separately by hash, so excluding operational `.swiftassist` run directories
does not hide governance inputs or create a self-referential report hash.

Timestamps and durations should live in execution records that are excluded
from the canonical deterministic report hash. Given the same tool, registries,
policy, evidence, base, and candidate, canonical `review.json` bytes should be
identical.

---

## 8. Configuration without a second constitution

SwiftAssist already has three relevant policy surfaces:

1. `.swiftassist.yml` schema 2 for analysis rules, dependency boundaries,
   source roles, capabilities, and recomposition families;
2. `.swiftassist/transform.yml` schema 1 for transformation ownership,
   protected paths, architecture budgets, and verification;
3. `.swiftassist/representations.yml` schema 1 for authoritative
   representation families.

A monolithic architectural constitution would duplicate those contracts and
create precedence problems. The new file should contain only change-review
policy that cannot be expressed by the existing schemas. Discovery should
prefer `.swiftassist/review.yml` and accept the equivalent `.strictswift` path
during the compatibility window:

```yaml
schema: 1
format: swiftassist-review-policy

budgets:
  maximumAddedSwiftFiles: 6
  maximumAddedDeclarations: 12
  maximumAddedProtocols: 1
  maximumSyntaxPublicAPIGrowth: 2
  maximumAddedImports: 4

patterns:
  - id: repository
    subjects:
      - { module: Domain, nameSuffix: Repository }
    exemplars:
      - { module: Domain, symbol: TaskRepository }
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
```

Rules remain in `.swiftassist.yml`. For example, forbidden imports and module
directions must continue to use `import-direction`, `foundation-in-core`,
`layered-dependencies`, `module-boundary`, and related configured rules. Review
may present their results at change scope but must not accept a second spelling
of the same dependency policy.

Review budgets are separate from `ArchitectureBudgets` because they measure an
arbitrary before/after change rather than recipe output. Their internal
evaluators can share primitives, but schema fields must retain precise
semantics. A project may deliberately configure the same limits in both files;
SwiftAssist should not assume the transformation defaults govern handwritten
work.

Exceptions apply only to the named review check and symbols. They require a
non-empty rationale and approval reference. An expired exception produces a
deterministic policy finding. An exception suppresses no rule finding and
authorises no transformation.

---

## 9. Feature specification and requirement evidence

The existing `TransformationIntent` and `ChangeContract` must not be overloaded
for product acceptance. Introduce a separate, non-Turing-complete
`FeatureSpecification`:

```yaml
schema: 1
format: swiftassist-feature-specification
id: environmental-task-filtering
summary: Add environmental context filtering to tasks.

scope:
  allowedPaths:
    - Sources/Context/**
    - Tests/ContextTests/**

constraints:
  - id: no-weatherkit-in-domain
    kind: forbidden-import
    paths: [Sources/Domain/**]
    value: WeatherKit
  - id: public-api-boundary
    kind: maximum-syntax-public-api-growth
    modules: [ContextDomain]
    maximum: 2
  - id: preserve-existing-task-decode
    kind: required-evidence
    evidence: existing-task-decode

requirements:
  - id: unconstrained-visible
    statement: A task without an environmental constraint remains visible.
  - id: missing-data-permissive
    statement: Missing weather data does not hide a task.
  - id: deterministic-filter
    statement: Identical inputs produce the same filtering result.

requiredEvidence:
  - id: unconstrained-task-test
    requirement: unconstrained-visible
    kind: test-runner
    runner: package-tests
    selector: TaskAvailabilityEvaluatorTests/unconstrainedTaskRemainsVisible
  - id: missing-data-test
    requirement: missing-data-permissive
    kind: test-runner
    runner: package-tests
    selector: TaskAvailabilityEvaluatorTests/missingDataRemainsVisible
  - id: deterministic-test
    requirement: deterministic-filter
    kind: test-runner
    runner: package-tests
    selector: TaskAvailabilityEvaluatorTests/identicalInputsAreDeterministic
```

The exact initial constraint and evidence kinds should be small and typed.
Arbitrary predicates, shell fragments, or natural-language assertions must not
be executable configuration.

Requirement outcomes should be:

| Outcome | Meaning |
| --- | --- |
| `satisfied` | Every declared evidence item for the requirement produced its specified deterministic observation |
| `violated` | A deterministic structural constraint or declared evidence command failed |
| `review` | Available advisory evidence supports a review lead but cannot settle the requirement |
| `unproven` | No accepted evidence establishes the requirement |
| `unassessable` | Required capability or command infrastructure was unavailable |

`satisfied` means the declared evidence contract was satisfied. It does not
mean SwiftAssist has formally proven the natural-language product statement.
The report must retain both the statement and the exact evidence that was
accepted.

Test discovery by name is not proof. A required test must be selected through a
typed repository test runner and run against the exact candidate snapshot, with
its argv, exit status, duration, and output hash recorded. SwiftAssist can map a
`swiftpm` runner to a confined `swift test --filter` invocation; Xcode or custom
runners require an explicit argv template in review policy, with no shell
evaluation. Reusing a production helper to calculate the expected value may
create an advisory oracle-independence finding even though the test command
passes.

Like analysis schema 2 and transformation intent loading, every new persisted
schema should reject unknown keys, invalid identifiers, unsupported versions,
duplicate IDs, escaping paths, and incorrectly typed values. Misspelled policy
must never become a silent default.

If a SwiftAssist transformation contributed to the change, the review may link
the plan and proof hashes. The feature specification remains independent: a
mechanically valid additive plan can still leave product requirements unproven.

---

## 10. Change inventory and proportionality

The first valuable implementation is factual change shape, not conceptual AI
review.

### 10.1 Deterministic or policy-deterministic dimensions

When backed by exact snapshot bytes and sufficient topology, SwiftAssist can
deterministically report:

- Swift files added, removed, modified, and byte-identically moved;
- production/test source counts;
- declarations and source-accurate syntax headers added, removed, or changed;
- protocol declarations added;
- import statements added or removed;
- configured dependency-policy violations in the candidate;
- exact budget comparisons;
- managed-source provenance headers and linked plan identities;
- required declared test commands that passed or failed;
- expired review exceptions.

"Policy-deterministic" should not become a third `EvidenceTier`. It is a
deterministic observation with `basis: explicit-policy`. This preserves the
existing evidence model while explaining why the fact can gate.

### 10.2 Conservative dimensions

The current index can provide useful but incomplete leads for:

- conformer count;
- construction sites;
- references;
- tests related to a symbol;
- switch exhaustiveness associations;
- public surface based on syntax declaration headers and explicit access
  control, without compiler-export completeness;
- similarly named representation candidates.

The initial report must carry the same `ImpactCompleteness` values already used
by `inspect`. Public API should be described as `syntax-public-surface` until a
compiler symbol graph or API-digester adapter makes a stronger claim possible.

### 10.3 Proportionality without a score

An explicit budget breach is a policy fact. A comparison with other changes is
advisory.

SwiftAssist should compare a change only with:

- explicitly declared exemplars;
- prior saved review artifacts using the same metric schema, scope, and policy;
- an explicitly selected comparison cohort.

It should not infer that commits are features, choose a comparison cohort from
commit messages, or label a large change disproportionate because it exceeds a
repository-wide median. When enough compatible records exist, the report may
show distributions such as median and range for each dimension, leaving the
judgment separate.

---

## 11. Architectural patterns and drift

### 11.1 Declared exemplars before inferred vocabulary

An automatically inferred vocabulary of repositories, coordinators, services,
stores, providers, and models would be easy to overstate. SwiftAssist should
begin with project-authored pattern groups and exemplars in review policy.

For a declared subject and exemplar, the index can extract a typed shape:

- nominal kind (`actor`, `class`, `struct`, `enum`, `protocol`);
- attributes and global-actor annotations;
- inherited types and conformances;
- access control;
- member names and argument labels;
- `async`, `throws`, and mutability effects;
- return type spellings;
- imports and target/module membership;
- references to configured observation types;
- syntax-public declaration count.

A difference in one of those fields is a deterministic syntax fact. Whether it
is unacceptable drift is:

- policy-deterministic when the policy declares an exact required trait and the
  necessary capability is authoritative;
- advisory when the policy merely asks for comparison with an exemplar;
- unassessable when semantic identity or complete conformance/reference data is
  required but absent.

Example output:

```text
Pattern: repository
Candidate: TaskProgressRepository
Exemplar: TaskRepository

Observed differences:
- candidate is a protocol plus one syntax-visible conformer;
- exemplar is an actor;
- candidate exposes callback registration;
- exemplar returns AsyncStream from changes();
- candidate adds public syntax outside the declared feature module.

Completeness:
- declarations and effects: authoritative syntax;
- conformer count: conservative;
- callback consumers: not proven complete;

Assessment: advisory pattern-divergence review.
```

### 11.2 API consistency

API consistency should use the same pattern-shape model rather than a separate
analyzer. It can compare naming, labels, effects, return shapes, isolation, and
visibility across an explicitly selected group.

The first release should not infer cancellation semantics, empty-versus-nil
meaning, or error taxonomy from type spellings. Those require explicit policy,
compiler evidence, documentation contracts, or runtime tests.

### 11.3 Conceptual overlap

The existing `DuplicationAnalyzer` compares executable regions and already
provides a good design precedent: bounded candidate generation, separate
similarity dimensions, explicit differences, caution signals, limitations, and
no automatic extraction.

Conceptual overlap should be a later analyzer using an expanded
`SourceDocumentIndex`. Candidate features may include:

- stored property type identities;
- method and effect shapes;
- resolved dependencies and calls;
- construction and consumption sites;
- test associations;
- representation-family membership;
- documentation terms when explicitly enabled.

Candidate generation must be bucketed rather than all-pairs. The report should
show independent feature overlap and material differences; it should not emit a
single semantic-equivalence percentage. Every result remains advisory.

---

## 12. Test evidence

### 12.1 Reuse current testing rules

Change review should include existing test-rule findings on changed test
sources. It should not replace `AssertionCoverageRule`, `TestIsolationRule`,
`DeterministicCodeRule`, `FlakyTestPatternRule`, or `AsyncTestTimeoutRule` with
change-only copies.

New broadly useful source-local checks should enter the normal rule registry,
remain advisory unless mechanically proven, and receive generated rule
documentation. Plausible later rules include:

- a test expected value directly calculated by a production helper under test;
- tests whose only observable assertion is collaborator invocation count;
- production and generated test code sharing the same derived decision table;
- contract tests absent for explicitly registered multiple implementations.

These are not suitable for the first vertical slice. Accurate implementation
needs a richer member/call index and, for stronger identity, semantic or index
coverage.

### 12.2 Test selection

`SourceDocumentIndex.tests(relatedTo:)` currently produces conservative
associations. It can prioritize a selected challenge, but it cannot prove that
the selected set is complete.

The initial challenge modes should therefore be explicit:

- `full`: run the configured complete test command;
- `selected`: run feature-specification selectors or repository-authored test
  mappings and report their completeness;
- no silent "relevant tests" mode that presents name/reference guesses as
  authoritative.

### 12.3 Generated tests

Managed test doubles and generated structural tests may contribute evidence
about conformance, invocation recording, round trips, or decision-table
coverage. They must not be treated as independent proof of product behavior
when generated from the same intent and recipe as the implementation.

The review artifact should record shared lineage so this limitation is visible.

---

## 13. Longitudinal repository health

SwiftAssist should store no implicit historical database. A review run emits a
portable `health.json`; CI or the repository may retain selected artifacts.
`review compare` operates only on explicit inputs.

Each metric must contain:

- value;
- unit;
- source scope;
- evidence/provenance;
- completeness;
- configuration and registry identity;
- snapshot hash.

Recommended initial factual metrics are those the current code can already
derive or nearly derive:

- Swift source files by source role and target;
- declarations by `SymbolKind`;
- imports and configured module edges;
- syntax-public declarations;
- configured source families and fragmentation packets;
- executable duplication packets by classification;
- rule findings by evidence, category, and source role;
- baselined findings and suppression counts;
- managed generated bytes linked to validated plans;
- build and test command duration from proof/review records.

Later metrics may include single-conformer protocols, conceptual-overlap
candidates, mutation results, and accepted-feature budgets once the supporting
index/evidence is strong enough.

"Files per feature" is available only when a feature specification or saved
review explicitly defines that feature. "Agent context per task" is available
only from the existing matched benchmark schema. Neither should be inferred
from Git history.

Repository health output should distinguish facts from interpretations:

```text
Fact:
  production Swift files +18%
  production declarations +7%
  median declarations per file -9%

Review lead:
  physical fragmentation increased faster than declaration growth.

Not established:
  whether the additional boundaries are justified by ownership or build needs.
```

---

## 14. Provenance and lineage

SwiftAssist can already prove lineage for its own managed transformations:

- intent ID and hash;
- recipe ID/version and registry fingerprint;
- plan and blob hashes;
- affected operations and symbols;
- approvals and their provenance;
- proof checks and command-output hashes;
- before/after source snapshot hashes;
- managed-source headers.

Review should consume and expose that evidence when it validates. It should not
invent lineage for handwritten files or infer that a file is agent-authored.

A feature specification may provide external references such as an issue, ADR,
or review approval, but those are declared metadata unless an authoritative
connector or signed manifest proves more.

Symbol-level provenance can be added later as an `inspect` query over validated
plans, proofs, managed headers, and saved review reports. The truthful result is
often:

```text
Known:
- symbol exists in candidate snapshot X;
- file was created by plan Y using recipe Z;
- plan Y passed proof bundle P.

Unknown:
- who authored the feature decision;
- whether later handwritten edits changed the symbol's product semantics.
```

---

## 15. Evidence and gating model

The proposal should reuse existing evidence types wherever their semantics fit.

### 15.1 Review findings

Review findings use:

- `EvidenceTier.deterministic` or `.advisory`;
- the existing analysis provenance when produced by a rule or index fact;
- `gateable` only for deterministic findings evaluated against explicit policy;
- `ImpactCompleteness` for relationship and inventory dimensions.

Review-specific evidence records additionally need a source kind such as:

```text
workspace-delta
analysis-finding
explicit-review-policy
feature-specification
transformation-proof
test-execution
mutation-execution
historical-comparison
```

This should be a separate review-evidence enum rather than adding test and
mutation execution to `FindingProvenance`, whose current meaning is the strongest
static-analysis layer used by a rule.

### 15.2 Requirement states

`satisfied`, `violated`, `review`, `unproven`, and `unassessable` are requirement
outcomes, not additional evidence tiers.

### 15.3 Exit status

`review change` may fail only for:

- invalid/stale inputs or unavailable required capability;
- a deterministic candidate analysis failure under existing configuration;
- a deterministic review-policy or feature-specification violation configured
  to gate.

Advisory pattern, proportionality, duplication, test-quality, or trend packets
never affect exit status.

`review challenge` may have a separate `--fail-on-survivor` policy. The default
should report survivors without failing, because operator relevance and test
scope may be intentionally narrow.

---

## 16. Concrete codebase integration

### 16.1 New logical area

Add a cohesive `Sources/StrictSwiftCore/Review` area. Avoid one file per small
value type; the following names describe responsibilities rather than a
mandatory file count:

```text
Review/
  ReviewModels.swift
  ChangeReviewEngine.swift
  ReviewPolicy.swift
  FeatureSpecification.swift
  ArchitectureComparison.swift
  TestChallenge.swift
  RepositoryHealth.swift
```

Add `Sources/StrictSwiftCLI/Commands/ReviewCommand.swift` and register it in
`StrictSwiftCLI.swift`.

### 16.2 Existing integration points

| Existing code | Recommended integration |
| --- | --- |
| campaign content hashing | Extract a path-confined repository-content snapshot for exact inventory, independent of analysis selection |
| `WorkspaceLoader` | Load baseline and candidate analysis snapshots with identical explicit request semantics |
| `WorkspaceSnapshot` | Remain the immutable input; do not add mutable review state |
| `SourceDocumentIndex` | Add exact declaration/member shape needed by API and pattern comparison |
| `Analyzer` | Expose an internal/public snapshot-consuming detailed analysis entry so review does not rediscover and reparse the same workspace |
| `ImpactAnalyzer` / `ContextAnalyzer` | Reuse completeness and enrich context with applicable review policy/exemplars |
| `RuleRegistry` / `AgentReporter` | Reuse rule facts and stable IDs; do not create review copies of rules |
| `BoundedReportWriter` | Reuse agent byte limits and overflow artifact references |
| `DuplicationAnalyzer` | Reuse decision-packet design and candidate-bucketing precedent for later conceptual overlap |
| `TransformationPolicy` / `ArchitectureBudgets` | Link transformed-change evidence, but retain distinct review-budget semantics |
| `TransformationPlan` / `TransformationProofBundle` | Validate and expose managed lineage and verification already performed |
| `CampaignShadowWorkspace` / `CampaignProcessRunner` | Extract behind neutral verification support, then reuse for baseline materialisation and mutation challenge |
| `ChangeContractVerifier` | Keep mechanical recipe verification separate from feature requirement evaluation |
| `AgentBenchmarkRun` / `AgentBenchmarkComparator` | Link matched context/repair metrics instead of inventing a second agent-value record |

### 16.3 Baseline materialisation

Generalise the existing campaign worktree support with an internal request such
as:

```swift
struct VerificationWorkspaceRequest {
    let projectRoot: URL
    let revision: String?
    let overlayCurrentContent: Bool
}
```

Transformation keeps its current `HEAD` plus exact dirty/untracked overlay.
Review base materialisation uses the locally resolved revision with no overlay.
Non-Git review uses a confined explicit directory. The refactor must preserve
current shadow-workspace behavior and tests before review depends on it.

Submodules, Git LFS placeholders, ignored untracked files, and project roots
inside a larger repository require explicit behavior in the review contract.
The first release may block unsupported cases rather than produce an incomplete
baseline silently.

### 16.4 Analysis correlation

The candidate can use the current repository's complete configured evidence.
The historical baseline often cannot: compiler and project-evidence manifests
may be bound to candidate bytes, and configuration may itself have changed.
The first release should therefore run normal detailed analysis on the
candidate and use the baseline primarily for structural inventory. It must not
silently apply stale candidate evidence to baseline source.

Baseline finding correlation is available only when a separately valid base
analysis or saved base report is supplied. In that case,
`Violation.stableId` is suitable for many correlations, especially findings
with `stableIdentityKey`, but line-based IDs can change when unrelated lines
move. The review engine must not call every unmatched candidate finding newly
introduced.

Initial reporting should distinguish:

- exactly correlated existing finding;
- exactly new stable finding;
- candidate finding on a changed path with no reliable baseline correlation;
- candidate finding outside the changed surface.

Only exact correlation may support a deterministic "new finding" claim. The
normal candidate `ci` result remains authoritative for whether a gateable
finding currently violates policy.

---

## 17. Delivery roadmap

### Phase 0 — Stabilise shared review substrate

- extract neutral verification-workspace and process-runner support from the
  recomposition file without changing transformation/recomposition behavior;
- add local-revision materialisation with no remote fetch;
- add a canonical repository-content snapshot with explicit operational
  exclusions and separate analysis-selection status;
- expose snapshot-consuming detailed analysis;
- define and fixture canonical review schemas;
- add path, symlink, dirty/untracked, subdirectory-root, and cleanup tests.

**Outcome:** two exact content/analysis snapshot pairs and one candidate
analysis result can be created without touching the active checkout or
duplicating parsing. Baseline analysis remains optional and evidence-bound.

### Phase 1 — Diff-aware review vertical slice

- add `swiftassist review change`;
- implement exact file/import inventory and source-accurate declaration-header
  and access-control shapes;
- report syntax-public API and conformance/reference limitations honestly;
- attach existing candidate rule findings to changed paths;
- add bounded human, JSON, and agent output;
- emit a content-bound `review.json` and `health.json`;
- support exact review budgets with no inferred architecture.

**Outcome:** immediate useful change review with low semantic risk.

### Phase 2 — Review policy and feature specification

- add schema-1 review policy with budgets, explicit exemplars, exceptions, and
  typed/argv-template test runners;
- add schema-1 feature specification with typed constraints and required
  evidence;
- implement requirement outcomes and proof bindings;
- enrich `inspect context` with applicable policies, exemplars, exceptions, and
  specification scope.

**Outcome:** agents receive constraints before implementation and exact
requirement gaps after it.

### Phase 3 — Architectural and test-evidence packets

- extend the source index with attributes, member/effect shapes, access, and
  return-type spellings;
- compare declared subjects with declared exemplars;
- reuse existing test-rule findings on the changed test surface;
- add explicit full/selected test execution and lineage-aware generated-test
  caveats;
- add semantic/index adapters only where stronger completeness is available.

**Outcome:** API and architecture divergence is visible without being presented
as inferred truth.

### Phase 4 — Bounded test challenge

- add a validated mutation-operator registry and generated reference;
- implement fresh-shadow, one-mutation execution;
- separate invalid, killed, survived, timed-out, and unassessable outcomes;
- bind all results to exact source and test-command hashes;
- add cost limits, deterministic ordering, and cancellation cleanup.

**Outcome:** concrete evidence about what the selected tests distinguish.

### Phase 5 — Longitudinal comparison

- stabilise portable repository-health artifacts;
- add `swiftassist review compare`;
- require compatible scope/policy identities;
- report dimension trends and explicit comparison cohorts;
- integrate existing matched agent benchmark references.

**Outcome:** repository evolution is measurable without a score or hidden
database.

### Phase 6 — Conceptual overlap and provenance queries

- add bounded conceptual-overlap candidates after index identity is adequate;
- link representations, consumers, tests, and explicit exemplars;
- expose validated plan/proof/review lineage through `inspect`;
- retain advisory status and explicit unknowns.

**Outcome:** higher-level duplication and maintenance history become reviewable
without authorship detection or automatic deletion.

---

## 18. Acceptance and verification

### 18.1 Review engine gates

Every release of `review change` should prove:

- identical inputs produce byte-identical canonical reports;
- shuffled discovery order does not change inventory or finding order;
- base revision resolution is exact and never fetches;
- dirty and untracked candidate files are included;
- the active checkout is byte-identical before and after review;
- symlink and path escapes are rejected;
- stale policy, specification, plan, proof, or review artifacts are rejected;
- unavailable semantic/index/compiler evidence produces limitation or
  abstention records;
- output truncation is deterministic and references a complete artifact;
- advisory packets never change exit status;
- exceptions cannot suppress ordinary rules or authorise transformations;
- schema and legacy product compatibility are tested.

### 18.2 Mutation gates

Every mutation operator should prove:

- exact supported syntax shapes and negative abstention fixtures;
- no text-based fallback;
- one mutation per fresh shadow;
- candidate baseline green before interpretation;
- parse failure, compile failure, test failure, timeout, and survivor are
  distinguished;
- no network unless explicitly allowed by repository policy;
- active candidate source remains unchanged even after interruption;
- output and command records are hash-bound;
- operator ordering and maximum budgets are deterministic;
- representative accepted survivors are manually adjudicated before any
  operator is promoted in CI guidance.

### 18.3 Real-repository acceptance

Follow the existing Northstar discipline: pinned commit, disposable export or
worktree, reduced priority, workload guards, recorded source/tool/policy hashes,
and retained adjudication. Never inspect or mutate an active product tree merely
to collect acceptance evidence.

Start with read-only review reports. Mutation challenge on a real product
snapshot should require separate authorisation because it can be expensive even
though it remains isolated.

---

## 19. Success criteria

The feature should be judged by evidence quality and engineering utility, not
finding volume.

Recommended measures:

- zero false gateable review findings in the accepted deterministic fixture set;
- percentage of advisory packets accepted, dismissed, or marked unassessable;
- requirement evidence gaps discovered before merge;
- deterministic architecture-policy violations discovered before merge;
- mutation survivors that lead to an independently authored test improvement;
- review time and agent-visible bytes compared with matched manual review;
- reduction in review comments about already-configured architecture policy;
- change in post-merge architecture cleanup work;
- percentage of reports with complete versus conservative topology/identity;
- execution cost per useful mutation result;
- stability of repository-health dimensions across accepted features;
- no regression in the existing agent benchmark defect gates.

A useful human-owned product metric is accepted feature value relative to
structural cost. SwiftAssist can provide the requirement-evidence and structural
dimensions, but it should not pretend to measure product value or combine them
into a universal ratio.

---

## 20. Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| Review duplicates existing analysis | Compose `AnalyzerResult` and configured rules; do not create review-specific copies |
| Review policy becomes a second constitution | Keep dependency/source policy in schema 2 and transformation policy in its existing file |
| Syntax public API is overstated | Name it `syntax-public-surface` and carry completeness until compiler API evidence exists |
| Line shifts create false "new finding" claims | Require exact correlation; otherwise report a candidate finding on changed source |
| Exemplar comparison freezes architecture | Make comparison advisory unless an exact trait is explicitly required; support scoped expiring exceptions |
| Agents game file/protocol budgets | Show multiple dimensions and keep budgets explicit; never infer a quality score |
| Git history is mistaken for feature history | Compare only explicit saved reports/cohorts; never infer feature boundaries from commits |
| Mutation compile failures inflate kill rate | Classify them as `invalid`, never `killed` |
| Selected tests are incomplete | Require explicit selection source and completeness; offer full-suite mode |
| Mutation challenge is too expensive | Bound changed code, operators, count, commands, timeout, and concurrency |
| Temporary mutations escape | Use fresh confined shadows, hash the active candidate before/after, and publish nothing |
| Feature tests merely mirror implementation | Record shared lineage and add advisory oracle-independence analysis |
| Review artifacts consume agent context | Store full reports/logs on disk and emit bounded summaries |
| Provenance becomes AI surveillance | Record only validated tool artifacts and declared external references; do not infer authorship |
| Advisory findings become transform authority | Preserve separate review and transformation registries and require new typed intent/approval for every source write |
| New infrastructure fragments the core | Extract already-shared verification services once and keep review types cohesive within the existing core target |

---

## 21. Recommended first implementation

The first implementation should stop after a narrow but complete vertical
slice:

1. exact local Git revision or explicit-directory baseline;
2. exact current dirty/untracked candidate snapshot;
3. added/removed/modified/exact-move repository inventory, including Swift
   files excluded from analysis;
4. declaration, protocol, import, target, role, and syntax-public deltas;
5. existing candidate analysis results attached to changed paths;
6. schema-1 review policy containing only change budgets;
7. deterministic budget evaluation;
8. evidence/completeness/limitation records;
9. bounded agent report plus full content-bound artifact;
10. tests proving no active-workspace mutation and deterministic output.

Do not include automatic pattern inference, conceptual duplication, feature
test execution, mutation testing, or historical scoring in that first slice.
Those depend on the report and snapshot contracts being trusted.

This vertical slice is useful on its own and exercises the right integration
points without broadening mutation authority.

---

## 22. Final recommendation

Proceed with quality governance as a native SwiftAssist change-review layer.
Build it around the exact contracts the codebase already has:

```text
ReviewSnapshot (repository content + WorkspaceSnapshot)
  + AnalyzerResult
  + existing rule and impact evidence
  + explicit review policy
  + optional FeatureSpecification
  + validated transformation proof
        ↓
  content-bound ChangeReviewReport
        ↓
  optional isolated TestChallengeReport
        ↓
  explicit longitudinal comparison
```

The decisive product principle is:

> SwiftAssist should make structural cost, policy conformance, requirement
> evidence, test strength, and uncertainty visible for an exact change. It
> should not convert those dimensions into a claim that it knows what "good
> architecture" means in the abstract.

That extends SwiftAssist coherently. The analyser still proves or advises. The
workspace layer still labels completeness. The transformation engine still
owns the only generic source-write boundary. The campaign runtime supplies
isolated execution. Agent reports remain bounded. And engineering judgment
stays explicit precisely where the available evidence runs out.
