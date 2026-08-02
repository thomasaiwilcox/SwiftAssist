# SwiftAssist recipe opportunity ledger and evidence-guided admission

- **Status:** accepted and implemented through Phase 5
- **Version:** 2.0
- **Date:** 2 August 2026
- **Product:** SwiftAssist 3 and later
- **Repository baseline:** `f4488b36ed2799defb0dd13f8f4933e5436e42ae`
- **Initial proving environment:** SwiftAssist itself, followed by an explicitly
  authorised Northstar pilot

The command and artifact contracts are documented in
[RecipeOpportunities.md](RecipeOpportunities.md) and
[TrustedRecipeRegistry.md](TrustedRecipeRegistry.md). The proposal-to-code
acceptance inventory is
[RecipeOpportunityImplementation.md](RecipeOpportunityImplementation.md). The implementation keeps
the original evidence gates but now carries them through typed gaps, admitted
source scaffolding, cryptographic candidate approval, declarative recipe
acceptance, maintainer admission, and signed registry publication.

## Executive decision

SwiftAssist provides a recipe opportunity ledger and a deliberately narrow
trusted custom-recipe promotion system.

The repository's evidence foundations are immutable
workspace snapshots, strict versioned transformation intents, content-addressed
plans, exact plan/apply separation, shadow verification, validated change-review
artifacts and an executable scenario catalog. The completed system adds
repository-owned declarative recipe loading, SSH public-key identities, role
thresholds, signed decisions, admission, registry history, deprecation, and
revocation without adding an arbitrary plugin ABI.

The implemented system establishes three deliberately separate
boundaries:

1. **Observation** records that an authorised change was not fully covered by
   the installed recipe set. It is evidence, not a recommendation.
2. **Assessment** compares immutable observations and recommends a destination:
   recipe evolution, new built-in recipe, skill, component, rule, policy,
   declaration, documentation, or continued bespoke work. It grants no write
   authority.
3. **Admission** either follows the existing built-in engineering process or,
   for a repository-owned declarative recipe, requires accepted success/refusal
   scenarios, signed maintainer admission, and signed registry publication.

No observation or assessment should be able to modify product source, install a
recipe, or widen an existing recipe. This preserves the repository's existing
authority rule: `transform apply` is the sole generic source-write boundary.

## Historical review of the original proposal

The following table records the repository facts at the 1.0 design review. It
is retained as rationale for the chosen implementation sequence; Phases 3–5
now resolve the listed gaps through the bounded contracts documented later.

The original proposal has a strong central idea: accepted bespoke work should
leave structured evidence about recurring mechanics that might become
deterministic. Its most important principles should be retained:

- observations are cheap to contribute and expensive to promote;
- repetition is evidence, not proof of a good abstraction;
- contradictory and rejected examples remain visible;
- semantic inputs and refusal cases matter as much as successful examples;
- a recipe is only one possible destination for recurring knowledge;
- compilation alone never grants transformation authority;
- automatic clustering and generation should not be the first implementation.

Several parts, however, described infrastructure that the repository did not
contain at the 1.0 review baseline.

| Proposal assumption | 1.0 repository fact | Sequencing consequence |
| --- | --- | --- |
| Teams can install repository-specific recipes | `TransformationRegistry.builtIn` is compiled from concrete recipe values; the CLI always uses that registry | Initial promotion means a reviewed SwiftAssist code change, not publication to a private registry |
| `recipes admit`, `recipes deprecate`, and registry signing exist or can be added independently | There is no recipe loader, package ABI, registry file, admission model, or deprecation model | External/custom recipe distribution needs a separate design before admission commands are credible |
| Review approvals identify trusted actors | `transform apply --approve` records a caller-supplied string and timestamp, and review-policy `approvedBy` is descriptive text | Current approvals are provenance, not authentication or cryptographic authorisation |
| Recipes emit typed gap packets | Plans have typed decisions and approvals, but blockers, warnings, and manual extension points are strings | The MVP must record an observer-classified gap; typed recipe gaps require a plan-schema evolution |
| Evidence can be reduced to ordered grades | Change review and transformation proofs expose independent facts with different scopes | Preserve evidence dimensions; do not introduce a scalar or ordinal quality grade |
| An opportunity has one mutable status record | The strongest existing artifacts are immutable, hash-bound documents | Derive current state from immutable observations and superseding assessments rather than editing a central record |
| `opportunities scaffold` may write recipe source | Repository policy reserves generic source writes for `transform apply` | Initial scaffolding may render a checklist or run artifact only; source scaffolding must itself use an admitted transformation recipe |
| Northstar is available as a normal local proving checkout | This repository contains pinned Northstar acceptance configuration and reports, not Northstar product source | A Northstar pilot must be separately authorised and use the existing pinned/disposable acceptance discipline |

The proposed candidate areas also need to be compared with the executable
registry rather than treated as an empty roadmap. SwiftAssist already has
bounded recipes for SwiftUI feature scaffolding, App Intent integration,
navigation propagation, Codable evolution, representation adapters, dependency
propagation, test doubles, and stored-property propagation. It also has T3
evidence-milestone recipes that intentionally produce no source operations.
Opportunity recording should start from the exact capabilities and limitations
in the generated [transformation reference](TransformationReference.generated.md)
and [scenario reference](ScenarioReference.generated.md).

## Existing foundations to reuse

This feature should be a thin evidence-management layer over existing contracts,
not a second analysis or transformation engine.

| Existing facility | Codebase contract to reuse |
| --- | --- |
| Immutable repository identity | `WorkspaceSnapshot` records source identities, `sourceSnapshotSHA256`, and `topologySHA256` in [WorkspaceModels.swift](../Sources/StrictSwiftCore/Workspace/WorkspaceModels.swift) |
| Installed recipe authority | `TransformationRegistry.builtIn` plus an optional completely validated signed repository registry, their combined descriptor fingerprint, and exact `recipe@version` lookup in [TransformationRegistry.swift](../Sources/StrictSwiftCore/Transformation/TransformationRegistry.swift) |
| Typed recipe input | Strict descriptor-owned key and type validation in [TransformationIntentSchema.swift](../Sources/StrictSwiftCore/Transformation/TransformationIntentSchema.swift) |
| Saved mechanical intent | Schema-3 `TransformationPlan`, typed gaps, operation hashes, decisions, approvals, blockers, budgets, and metrics, with schema-1/schema-2 decoding retained, in [TransformationModels.swift](../Sources/StrictSwiftCore/Transformation/TransformationModels.swift) |
| Source-write boundary | Fresh replanning, shadow verification, declared-diff equality, idempotence, and atomic publication in [TransformationEngine.swift](../Sources/StrictSwiftCore/Transformation/TransformationEngine.swift) |
| Review evidence | Strictly loaded `ChangeReviewReport` with exact base/candidate, content, source, topology, configuration, rule-registry, policy, file, declaration, and lineage identities in [ReviewModels.swift](../Sources/StrictSwiftCore/Review/ReviewModels.swift) and [ReviewDocuments.swift](../Sources/StrictSwiftCore/Review/ReviewDocuments.swift) |
| Acceptance vocabulary | Transformation class, ownership, change contract, admission gates, variants, and limitations in [ScenarioCatalog.swift](../Sources/StrictSwiftCore/Transformation/ScenarioCatalog.swift) |
| Bounded agent output | `BoundedReportWriter` and content-addressed continuation artifacts already used by transformation and review commands |
| Read-only product acceptance | The pinned, disposable, workload-guarded process in [TransformationAcceptance.md](TransformationAcceptance.md) and the Northstar acceptance documents |

Two details matter when binding these artifacts:

- A review's `passed` field means its deterministic configured checks did not
  fail. It does not mean a human accepted the change or approved it as an
  architectural exemplar.
- A transformation proof's `planSHA256` is the engine's canonical plan hash.
  An opportunity resolver should retain both that canonical identity and, when
  useful, the raw file SHA-256. It should not assume they are interchangeable.

## Goals

The opportunity ledger should:

1. make a recipe gap cheap to record after a material, reviewed change;
2. bind the record to strict existing review and transformation artifacts;
3. derive changed paths, declarations, metrics, and lineage rather than asking
   an agent to retype them;
4. retain semantic inputs, possible intent fields, verification ideas, and
   refusal cases as explicitly advisory statements;
5. group related observations only through explicit repository-owned topics in
   the first release;
6. compare evidence without erasing contradictions or producing an opaque score;
7. recommend the correct institutional destination;
8. produce a concrete authoring and acceptance checklist for a design-ready
   candidate;
9. make no change to recipe authority, source authority, or plugin behaviour;
10. remain local-first, deterministic to inspect, and suitable for Git review.

## Non-goals

The completed implementation does not:

- load arbitrary Swift packages, dynamic libraries, scripts, shell commands,
  network hooks, or custom executable verifiers as recipes;
- infer that a merged or passing change is exemplary;
- use opaque model similarity, confidence thresholds, or automatic topic mutation;
- let observations, assessments, approvals, or admissions mutate product source;
- use a model-generated confidence or return-on-investment score;
- inspect or mutate an active Northstar checkout to gather examples;
- expose private signing material to prompts or durable artifacts;
- change the SwiftPM/Xcode plugin from analysis-only behaviour.

## Authority invariants

The following invariants are required from the first commit:

1. `opportunities record`, `assess`, `list`, `show`, `report`, and `scaffold`
   may write only beneath their selected governance artifact/output
   directories. They never write Swift source; `scaffold` renders a checklist.
2. Recording an observation does not change `TransformationRegistry.builtIn`,
   its fingerprint, a scenario descriptor, or transformation policy.
3. An observation never upgrades advisory text into deterministic evidence.
4. A candidate assessment never authorises `transform apply` and is not an
   application approval.
5. T3 semantic-judgement work remains non-writing unless a future, separately
   admitted bounded subcase satisfies the transformation acceptance contract.
6. Generated source scaffolding cannot be a side effect of opportunity review.
7. Missing policy, signatures, or actor authentication blocks privileged
   promotion; it is never simulated with an `actor` string in YAML.
8. Existing rule, review, transformation, and scenario registries remain
   separate authorities.

## Workflow

```text
authorised implementation
        |
        v
persisted change review (+ optional saved plan/proof/challenge)
        |
        v
immutable opportunity observation
        |
        +----> no recurrence or semantic work ----> retain / classify bespoke
        |
        v
explicitly grouped observations
        |
        v
immutable candidate assessment
        |
        +----> skill / component / rule / policy / declaration / documentation
        |
        v
recipe authoring checklist and acceptance work
        |
        v
normal built-in review OR declarative package acceptance
        |
        v
signed maintainer admission and registry publication when external
```

Only compiled built-in registration or the last signed external publication
step changes executable recipe authority.

## Phase 1: immutable opportunity observations

### Observation model

The durable output should be canonical JSON. A small YAML or JSON request may be
accepted as user input, following the existing intent/request pattern. The
loader must reject unknown keys recursively.

```swift
public struct RecipeOpportunityObservation: Codable, Hashable, Sendable {
    public let schema: Int
    public let format: String
    public let id: String
    public let topic: String
    public let toolVersion: String
    public let recordedAt: Date
    public let review: OpportunityReviewBinding
    public let transformationRegistrySHA256: String
    public let scenarioCatalogSHA256: String
    public let gap: OpportunityGap
    public let change: OpportunityChangeIndex
    public let suggestions: OpportunitySuggestions
    public let supersedesObservationSHA256: [String]
}
```

The format identifier should be
`swiftassist-recipe-opportunity-observation`, schema 1. `id` identifies one
occurrence. `topic` is an explicit, repository-owned grouping key such as
`selection-command-surfaces`; it is not automatically inferred.

The observation should store a bounded index, not a copy of every upstream
artifact.

### Identity and topic semantics

Observation identity has two layers with different purposes:

- `id` is the human-facing occurrence identifier used in filenames and CLI
  lookup. It is unique within one ledger and must satisfy the existing portable
  identifier rules.
- the SHA-256 of canonical observation JSON is the immutable content identity.
  Cross-document evidence, assessment, exemplar, and supersession references
  use this hash rather than `id`.

Canonical observation JSON uses sorted keys, no escaped slashes, and an ISO-8601
UTC date representation. The content hash covers the complete encoded
observation; the hash is not embedded in the value it hashes. Recording the same
`id` with the same canonical bytes is an idempotent no-op. The same `id` with
different bytes is a ledger conflict, even if the earlier file has moved.
`recordedAt` is assigned only on the first successful write; an idempotent retry
returns the existing observation rather than manufacturing a new timestamp.

Supersession is a relationship, not invalidation. A new observation may name an
older content hash in `supersedesObservationSHA256`, but the older observation
remains valid, addressable, included in topic coverage, and available to later
assessments. Reports describe the relationship without hiding the earlier
evidence.

A topic is only a stable grouping label. It does not assert mechanical
equivalence, recurrence, a common destination, candidate status, or recipe
fitness. Topic identifiers should be lowercase kebab-case and remain stable once
used; a wrongly grouped observation is corrected through another immutable
record, not by redefining the topic's meaning.

### Required review binding

Every observation must bind a strict `ChangeReviewReport`:

```swift
public struct OpportunityArtifactReference: Codable, Hashable, Sendable {
    public let repositoryRelativePath: String?
    public let contentSHA256: String
}

public struct OpportunityReviewBinding: Codable, Hashable, Sendable {
    public let artifact: OpportunityArtifactReference
    public let base: String
    public let baseSnapshotSHA256: String
    public let baseSourceSnapshotSHA256: String
    public let baseTopologySHA256: String
    public let candidateSnapshotSHA256: String
    public let candidateSourceSnapshotSHA256: String
    public let candidateTopologySHA256: String
    public let analysisConfigurationSHA256: String
    public let ruleRegistrySHA256: String
    public let reviewPolicySHA256: String
    public let featureSpecificationSHA256: String?
    public let passed: Bool
}
```

The request may name an absolute or relative local path so the recorder can open
an artifact. A durable `repositoryRelativePath` is emitted only when the
resolved regular file is contained by the repository root. Durable locators:

- use `/` separators and normalized, non-empty components;
- forbid absolute paths, `~`, `.`/`..`, backslashes, and symlink escape;
- are optional and never participate in evidence authority;
- may resolve to `.swiftassist/artifacts/opportunities/<contentSHA256>` when an
  explicitly retained content-addressed copy exists.

A missing or moved locator does not alter the observation. Commands that need
the upstream bytes report `artifact-unavailable` unless the same content hash is
available through another allowed locator. They never accept different bytes at
the old path. This allows committed observations to move between developer
machines and CI without preserving checkout-specific absolute paths.

The same reference and locator contract applies to review, plan, proof,
challenge, overflow, and future external-evidence artifacts.

The hashes are authority. The recorder loads the review with
`ReviewArtifactLoader.loadChangeReview`, validates its contract, hashes its
exact bytes, and copies the bindings from the validated value. It does not copy
the review's machine-local candidate path into the durable observation.

The recorder derives from the review:

- changed paths, before/after hashes, byte deltas, source roles, and targets;
- added, removed, and modified declaration identities;
- dependency and conformance deltas;
- review metrics, policy outcomes, findings, limitations, and capability
  statuses;
- validated transformation lineage already present in the report.

The output may retain only the subset needed for bounded listing and reporting.
The review artifact remains the complete source of evidence.

### Optional plan and proof bindings

An observation may additionally name a saved plan and proof. The recorder must
validate them rather than trusting supplied recipe, status, or hash text.

A valid plan binding includes:

- exact recipe and intent identity;
- canonical plan SHA-256 and raw file SHA-256;
- recipe-registry, source-snapshot, and topology hashes;
- assessment;
- decision and approval IDs;
- manual extension points and blockers;
- operations and affected symbols when present.

A proof binding is accepted only when its schema/format is supported, its
`planSHA256` equals the canonical bound plan identity, its recipe and intent
match, and its before/after source identities are consistent with the recorded
change. Proof checks and command identities remain separate facts. A passing
proof does not prove product semantics beyond those checks.

### Gap categories

Schema 1 should use a small vocabulary that reflects current observable
outcomes:

```swift
public enum OpportunityGapCategory: String, Codable, Sendable {
    case missingRecipe = "missing-recipe"
    case nearFitRecipe = "near-fit-recipe"
    case unsupportedRecipeVersion = "unsupported-recipe-version"
    case unsupportedIntentShape = "unsupported-intent-shape"
    case missingPlanningCapability = "missing-planning-capability"
    case decisionsRequired = "decisions-required"
    case protectedSource = "protected-source"
    case blockedPlan = "blocked-plan"
    case manualExtension = "manual-extension"
    case verificationFailure = "verification-failure"
    case suspectedRecipeDefect = "suspected-recipe-defect"
    case semanticJudgement = "semantic-judgement"
    case oneOff = "one-off"
    case unknown
}
```

The observation must record whether a category was derived from a typed engine
outcome or supplied by the observer. For example, `unsupported-recipe-version`
can be derived from `TransformationError`, while `near-fit-recipe` and
`suspected-recipe-defect` are observer claims. The latter must not be rendered
as established defects.

The observation also records recipes considered. An explicitly named installed
recipe must resolve through the discovered executable `TransformationRegistry`. An unknown recipe
is retained as an unresolved suggestion, not silently treated as installed.

### Advisory suggestions

These fields are valuable but never deterministic:

- why the installed recipe did not fit;
- whether recurrence is expected and why;
- possible typed intent fields;
- semantic inputs that must remain caller-owned;
- possible stable operations;
- possible independent verification;
- likely refusal conditions;
- possible institutional destination.

Each should be labelled `observer-supplied` in agent output. They must not be
mixed into `ReviewEvidenceRecord` or reported as syntax, compiler, project, or
test evidence.

Observer input must also be mechanically bounded. Schema 1 should enforce:

- a maximum request size of 32 KiB, checked before YAML/JSON decoding, and a
  maximum combined advisory-prose size of 16 KiB;
- at most 32 values in any advisory list, with duplicate set-like values
  rejected and deterministic sorting in canonical output;
- at most 2 KiB for a rationale/detail and 256 UTF-8 bytes for each list item;
- portable identifiers of at most 128 UTF-8 bytes;
- valid UTF-8 with C0 control characters prohibited except line feed;
- no source excerpts, command output, environment dumps, serialized prompts,
  attachments, or executable snippets in observer fields.

Derived change indexes must have their own limits. When an exact review contains
more paths or declarations than the bounded observation index permits, the
observation stores counts and a content-addressed overflow reference rather than
truncating silently.

The request schema contains no credential, token, signature, environment, or
arbitrary metadata fields. Size and shape restrictions reduce accidental secret
capture but cannot prove prose is secret-free; reports must not claim otherwise.
Obvious private-key blocks or credential-shaped values should be rejected as a
conservative input check, with the caller required to provide a redacted
rationale.

### Recording request and command

The input should be concise:

```yaml
schema: 1
format: swiftassist-recipe-opportunity-request
id: northstar-archive-selection-2026-08-02
topic: selection-command-surfaces
review: .swiftassist/reviews/archive-selection/review.json
plan: .swiftassist/runs/archive-selection/plan.json
gap:
  category: near-fit-recipe
  attemptedRecipe: add-app-intent@1
  rationale: The domain command existed, but toolbar and context-menu surfaces remained manual.
semanticInputs:
  - destructive-confirmation-policy
  - selection-cardinality
candidateIntentFields:
  - surfaces
  - minimum-selection-count
verificationIdeas:
  - exact declared surface coverage
  - focused enablement tests
refusalIdeas:
  - command identity is ambiguous
  - a requested surface has no unique declared anchor
```

```bash
swiftassist opportunities record observation.yml \
  --output .swiftassist/opportunities/observations/northstar-archive-selection-2026-08-02.json
swiftassist opportunities list --format agent
swiftassist opportunities show northstar-archive-selection-2026-08-02 --format agent
swiftassist opportunities report --topic selection-command-surfaces --format markdown
```

`record` validates and persists one new immutable observation. It must refuse to
overwrite an existing ID with different bytes. A correction creates another
observation with `supersedesObservationSHA256`; the earlier artifact remains
visible.

`list`, `show`, and `report` are read-only. Agent output is bounded and points to
a content-addressed continuation artifact when necessary.

## Evidence model

The system should not introduce `raw < build-verified < reviewed < exemplary`
as a single ordering. Those states answer different questions and can be
misleading when collapsed.

Instead, reports should display independent dimensions:

| Dimension | What SwiftAssist may say |
| --- | --- |
| Observation integrity | The observation schema is valid and its own canonical bytes have this SHA-256 |
| Review integrity | The strict review artifact is valid and has the recorded candidate identities |
| Review outcome | Configured deterministic checks passed or failed; advisory and unproven items remain listed |
| Transformation lineage | A validated plan/proof is linked, with exact recipe, intent, operations, checks, and before/after identities |
| Test evidence | A bound command or accepted requirement observation exists, with its precise selector and limitations |
| Acceptance | Not established by current SwiftAssist artifacts unless an external Git/review reference is supplied and explicitly labelled external |
| Exemplar status | A candidate assessment proposes the observation and a signed reviewer approval or `mark-exemplar` event establishes that exact choice; it is not an engine evidence grade |

Rejected implementations remain useful. They can expose a refusal condition,
an invalid abstraction, or a verification weakness and must remain in topic
reports.

## Phase 2: candidate assessments

An assessment is another immutable, strictly decoded, canonical JSON artifact.
It references exact observation hashes and never rewrites observations.

```swift
public enum OpportunityDisposition: String, Codable, Sendable {
    case recipeEvolution = "recipe-evolution"
    case newRecipe = "new-recipe"
    case newBuiltInRecipe = "new-built-in-recipe"
    case engineeringSkill = "engineering-skill"
    case sharedComponent = "shared-component"
    case analysisRule = "analysis-rule"
    case reviewPolicy = "review-policy"
    case repositoryDeclaration = "repository-declaration"
    case documentation
    case bespoke
    case insufficientEvidence = "insufficient-evidence"
    case rejected
}

public enum AssessmentObservationDisposition: String, Codable, Sendable {
    case supporting
    case negativeRefusal = "negative-refusal"
    case contradictory
    case invalidEvidence = "invalid-evidence"
    case irrelevant
}

public struct AssessmentObservationCoverage: Codable, Hashable, Sendable {
    public let observationSHA256: String
    public let disposition: AssessmentObservationDisposition
    public let rationale: String
}

public struct RecipeOpportunityAssessment: Codable, Hashable, Sendable {
    public let schema: Int
    public let format: String
    public let id: String
    public let version: Int
    public let topic: String
    public let topicObservationSetSHA256: String
    public let observationCoverage: [AssessmentObservationCoverage]
    public let disposition: OpportunityDisposition
    public let transformationClass: TransformationClass?
    public let ownershipModes: [SourceOwnershipMode]
    public let intentSchema: TransformationIntentSchemaDescriptor?
    public let changeContract: ChangeContract?
    public let architectureBudgets: ArchitectureBudgets?
    public let stableOperations: [String]
    public let variableInputs: [String]
    public let semanticDecisions: [String]
    public let refusalConditions: [String]
    public let verificationRequirements: [String]
    public let selectedExemplarSHA256: [String]
    public let limitations: [String]
    public let supersedesAssessmentSHA256: String?
}
```

At assessment creation, the ledger enumerates every valid observation for the
topic and computes `topicObservationSetSHA256` from the sorted observation
hashes joined with line feed. `observationCoverage` must contain every member of
that set exactly once. Every entry requires a non-empty rationale; an assessment
cannot silently omit an inconvenient observation. The writer re-enumerates the
topic immediately before atomic publication and fails as stale if the set has
changed during assessment construction.

The dispositions are deliberately distinct:

- `supporting` contributes positive evidence for the assessed generalisation;
- `negative-refusal` describes a valid case that a proposed recipe should
  intentionally refuse;
- `contradictory` challenges the claimed stable mechanic or destination;
- `invalid-evidence` identifies a schema-valid observation whose underlying
  implementation or evidence cannot support a conclusion;
- `irrelevant` shares the grouping label but does not address the mechanic being
  assessed.

A malformed observation is not `invalid-evidence`; it is excluded from the
valid set and reported separately as a ledger validation failure. Selected
exemplars must be `supporting` observations. Negative-refusal and contradictory
observations must remain visible in the candidate's refusal and limitation
analysis.

An assessment loader verifies that every referenced observation exists, matches
the topic, and has the recorded canonical hash. Later observations do not mutate
or invalidate the historical assessment. Current reports compare the stored set
with the live valid topic set and display, at minimum:

```text
Valid topic observations at assessment time: 12
Covered by assessment: 12
Used in candidate reasoning: 9
Excluded as invalid or irrelevant: 3
Exclusion rationale complete: yes
Supporting: 5
Negative/refusal: 3
Contradictory: 1
Invalid evidence: 1
Irrelevant: 2
New valid observations since assessment: 0
Coverage complete: yes
```

If new observations exist, the assessment remains an exact historical decision
but is labelled `outdated-for-current-topic`; it cannot be presented as a
complete assessment of the current ledger until superseded.

The reviewer should explicitly answer:

1. Are the implementations mechanically equivalent, or only superficially
   similar?
2. Which consequences are stable across the bound observations?
3. Which values are caller-owned semantic inputs?
4. Which source shapes are exact enough to support deterministic anchors?
5. What must cause `decisions-required`, `blocked`, or `protected`?
6. Which property can a recipe-specific verifier establish independently of
   generated text?
7. Which transformation class and ownership modes match the operation?
8. Would shared runtime code remove the duplication more directly?

T3 should be the default when uncertainty is material. Frequency does not turn
semantic judgement into T1 or T2 work.

### Classification guidance

- Choose **recipe evolution** when an installed recipe lacks one narrow input,
  source shape, surface, or verifier and its existing meaning can be preserved
  through a new exact version.
- Choose **new built-in recipe** when typed inputs, bounded source roles,
  deterministic operations, refusal cases, ownership, and independent
  verification can all be stated.
- Choose **engineering skill** when a repeatable workflow still needs judgement
  or orchestration across several tools.
- Choose **shared component** when repeated source is runtime behaviour that
  callers should reuse rather than regenerate.
- Choose **analysis rule** when the durable value is reliable detection and no
  universally safe rewrite exists.
- Choose **review policy** when the team is declaring budgets, exemplars, or
  forbidden divergence.
- Choose **repository declaration** when automation needs authoritative source
  roles, representation families, ownership, or other explicit topology.
- Choose **bespoke** when product meaning dominates or independent verification
  is unavailable.

## Aggregation and prioritisation

Durable grouping is explicit by `topic`. `opportunities cluster` suggests
possible duplicates using visible, exact signals, but it never merges them:

- the same installed recipe and gap category;
- overlapping changed paths, source roles, targets, or declarations;
- repeated manual extension-point text from the same recipe version;
- matching observer-supplied candidate fields;
- matching scenario or feature-specification references.

Prioritisation should show dimensions already present in the artifacts:

- observation count and time span;
- valid and passing review counts;
- plan/proof-backed observation counts;
- changed file, byte, declaration, dependency, and public-surface distributions;
- repeated recipe versions, assessments, decisions, blockers, and manual
  extension points;
- capability limitations and contradictory observations;
- matched agent-benchmark metrics only when their exact pair contract is valid.

The initial report must not claim compile-repair counts, human review defects,
future-use probability, implementation cost, or maintenance cost unless those
values are separately supplied and labelled as reviewer estimates. It must not
combine the dimensions into a hidden ROI score.

## Typed recipe gaps

Schema-3 plans distinguish `automatic`, `review`, `protected`,
`blocked`, and `decisions-required`; decisions and approval requirements have
stable IDs. They also add typed gaps with stable IDs, source, related decisions/paths,
missing-evidence labels, addressability hints, and recommended actions:

```swift
public struct TransformationGap: Codable, Hashable, Sendable {
    public let id: String
    public let category: TransformationGapCategory
    public let summary: String
    public let source: TransformationGapSource
    public let potentiallyRecipeAddressable: Bool
    public let relatedDecisionIDs: [String]
    public let relatedPaths: [String]
    public let supported: [String]
    public let unsupported: [String]
    public let semanticInputsRequired: [String]
    public let missingEvidence: [String]
    public let recommendedAction: TransformationGapRecommendedAction
    public let existingOpportunity: String?
}
```

The change updates plan validation, canonical hashing, schema-1/schema-2
compatibility, plan summaries, scenario canonical artifacts, expected fixtures,
and deterministic tests. `potentiallyRecipeAddressable` remains a classification
hint. A recipe cannot name or mutate opportunity-ledger state during planning.

Schema-1 and schema-2 plans remain decodable. Scenario canonical plan artifacts
use schema 2 and retain typed gaps. Gap packets are evidence only; existing
decision, approval, blocker, policy, and apply checks remain authoritative.

## Recipe authoring and actual admission

For this repository, a design-ready assessment renders an authoring checklist
tailored to the existing architecture. Source scaffolding is separately
available through the admitted `scaffold-declarative-recipe@1` transformation.

The built-in admission path is:

1. Implement `TransformationRecipe` under
   `Sources/StrictSwiftCore/Transformation/Recipes`.
2. Define an immutable `TransformationDescriptor` with exact version, class,
   required capabilities, ownership, source roles, managed roots, strict intent
   schema, change contract, verifier, budgets, and example.
3. Add the versioned recipe to `TransformationRegistry.builtIn`.
4. Add focused engine/recipe tests for strict input, deterministic ordering,
   safe ambiguity, protected paths, stale/tampered input, ownership, change
   contract, verifier failure, and idempotence as applicable.
5. Add or evolve an `EngineeringScenarioDescriptor`, scenario manifest,
   fixture, success variant, and refusal/decision variants under
   `Acceptance/Scenarios`.
6. Prove the applicable gates in
   [TransformationAcceptance.md](TransformationAcceptance.md), including an
   independently authorised disposable real-code snapshot where required.
7. Regenerate `Documentation/TransformationReference.generated.md` and
   `Documentation/ScenarioReference.generated.md` from the executable.
8. Run `Scripts/run-tests.sh`, `Scripts/verify-scenarios.sh`, and the applicable
   release/performance/agent-benchmark gates.
9. Merge the implementation through normal repository review and protection.

Only step 3, delivered in a built executable after the remaining gates pass,
makes a built-in recipe resolvable. A repository-owned recipe instead follows
the signed flow in [TrustedRecipeRegistry.md](TrustedRecipeRegistry.md). An
approved assessment is never itself a registry entry.

### Scaffolding boundary

`opportunities scaffold` renders only:

- a descriptor checklist;
- an intent-schema draft;
- required success, refusal, ambiguity, protected, stale, and idempotence
  scenario names;
- a verifier contract outline;
- the exact assessment and observation hashes from which it was derived.

It may write that material beneath the selected run/artifact directory. The
separate admitted `scaffold-declarative-recipe@1` recipe creates an incomplete,
non-authoritative declarative package skeleton through `transform plan` and
`transform apply`. That skeleton still requires authored success and refusal
scenarios, validation, signed admission, and signed registry publication.
`opportunities scaffold` is not a second generic source-write boundary.

## Trust and Git integration

### Trust model

Repository review and Git protection remain recommended. SwiftAssist also
enforces a strict repository trust policy containing SSH public keys, reviewer
and maintainer roles, and distinct-signature thresholds.

Recommended repository controls include CODEOWNERS for recipe code and scenario
manifests, protected branches, required review, and signed commits where the
repository already enforces them. These are external controls; an observation
report must not present them as SwiftAssist proof unless their state is supplied
through a future validated evidence format.

Fields such as `recordedBy`, `reviewedBy`, or `approvedBy` may be displayed as
descriptive attribution, but they must not unlock commands or be called a
signature.

### Signed decisions and declarative loading

The reusable trust subsystem provides:

- canonical signed envelopes and exact hash bindings;
- a strict repository trust-policy schema;
- public-key identity and role resolution;
- threshold evaluation;
- recipe deprecation/revocation and fail-closed policy-change behaviour;
- external OpenSSH signing without copying private key bytes into governed
  artifacts or reports, including agent- or hardware-backed keys supported by
  the local OpenSSH configuration;
- tests for stale payloads, wrong roles, unmet thresholds, duplicate or unknown
  document fields, and altered candidate, scenario, implementation, admission,
  or registry hashes.

Signed candidate decisions are still insufficient alone. The external format
adds strict declarative templates, constrained interpolation, exact-output
verification, success/refusal scenario acceptance, manifest/scenario/admission
hashes, signed chained registries, and status transitions. It deliberately does
not introduce an executable package/plugin ABI.

## Storage

A minimal repository-local layout is:

```text
.swiftassist/
  opportunities/
    observations/
      <observation-id>.json
    assessments/
      <assessment-id>-v<version>.json
    reports/
      opportunity-summary.md
  artifacts/
    opportunities/
      <sha256>
```

Topic state remains derived from immutable ledger files. Executable custom
recipe state is separately published in the signed
`.swiftassist/recipes/trusted-registry.json`, with immutable predecessor
versions under `.swiftassist/recipes/registry`.
Corrections and reassessments use exact SHA-256 supersession links.

Small observations and accepted assessments may be committed. Large logs and
source material belong in the existing content-addressed artifact area; durable
documents store their hashes and locators. The team decides retention through
Git and CI policy.

Because `.swiftassist/opportunities` is not currently one of change review's
operational exclusions, committed ledger changes will appear in later repository
content snapshots. That is desirable for durable governance documents. Large
derived output should stay under `.swiftassist/artifacts`, which review already
excludes.

Opportunity reports must prevent those durable records from obscuring the work
being studied. They should classify review paths into three visible scopes:

- `product-change`: ordinary source, tests, resources, and other repository
  content involved in the authorised implementation;
- `opportunity-governance-change`: committed files beneath
  `.swiftassist/opportunities`;
- `operational-artifact`: existing excluded runs, reviews, reports, build
  products, and content-addressed artifacts.

All committed content continues to participate in the review's exact repository
snapshot identity. The classification changes presentation, not hashing.
Occurrence metrics and duplicate suggestions default to `product-change` and
show governance counts separately. A review with no product change cannot be
used to record a recipe-gap observation, preventing ledger maintenance from
recursively producing observations about observations.

## Northstar pilot

Northstar is a useful proving repository, but the pilot must follow the same
isolation rules as existing product acceptance:

1. obtain separate authorisation for the exact Northstar checkout or pinned
   export;
2. begin with read-only review of accepted or candidate changes;
3. record opportunity observations only after a complete review artifact
   exists;
4. never probe an active build/index workload merely to enrich an observation;
5. keep the first pilot manual-link only and measure recording burden;
6. review results after a representative body of normal work, not after a fixed
   calendar interval alone.

The most useful first observations are likely to be narrow gaps in installed
recipes, because their transformation class, ownership, intent schema, and
scenario limitations already exist. Examples include one missing bounded
surface in navigation or App Intent integration, one unsupported SwiftUI
feature shape, or a repeated manual extension point emitted by an existing
recipe.

Broad persistence evolution, concurrency ownership, state lifetime, and product
presentation decisions should remain T3 evidence work unless observations
isolate a smaller independently verifiable subcase.

The pilot should answer:

- Can an agent create a useful observation from an existing review without
  retyping repository facts?
- Which current blocker/manual-extension strings need typed identities?
- Are explicit topics sufficient, or do duplicate suggestions create material
  burden?
- Which observations reveal a recipe-version gap rather than a new recipe?
- Which recurring work is better handled by declarations, policies, components,
  or skills?
- What evidence is repeatedly desired but absent from `ChangeReviewReport` or
  `TransformationProofBundle`?

## Implementation phases

The phase descriptions below preserve sequencing rationale. Every phase is now
implemented; “do not implement” statements describe the boundary that applied
while that earlier phase was being landed, not the current product surface.

### Phase 1 — observation ledger

Implement:

- strict request and observation schemas;
- review, plan, and optional proof resolvers;
- canonical content identity and portable optional artifact locators;
- bounded observer prose and overflow handling for derived indexes;
- canonical hashes and immutable write behaviour;
- `record`, `list`, `show`, and `report`;
- explicit topic grouping;
- product/governance/operational change-scope reporting;
- independent evidence dimensions;
- bounded agent and Markdown reports;
- unit and CLI contract tests.

At this phase boundary assessment mutation, roles, signing, clustering, and
source scaffolding were deliberately deferred.

The implementation should remain a distinct core subsystem rather than being
placed inside `Transformation/Recipes`:

```text
Sources/StrictSwiftCore/Opportunity/
  OpportunityModels.swift
  OpportunityDocuments.swift
  OpportunityEvidenceResolver.swift
  OpportunityLedger.swift
  OpportunityReporter.swift
Sources/StrictSwiftCLI/Commands/
  OpportunitiesCommand.swift
Tests/StrictSwiftTests/OpportunityTests/
  OpportunityEvidenceResolverTests.swift
  OpportunityLedgerTests.swift
  OpportunityCLIContractTests.swift
```

`OpportunityEvidenceResolver` may depend on public review, workspace, and
transformation artifact contracts. Transformation planning and review must not
depend on the opportunity subsystem; that dependency direction prevents a
record from becoming transformation authority.

### Phase 2 — immutable assessments

Implement:

- strict candidate-assessment schema;
- exact topic-observation-set closure and complete per-observation disposition;
- disposition and transformation-class review;
- stable/variable/semantic/refusal/verifier reports;
- exemplar constraints and evidence-disposition reports;
- superseding assessment versions;
- read-only authoring checklists.

### Phase 3 — typed transformation gaps — implemented

Use real ledger data to define a small typed gap vocabulary. Evolve the plan and
scenario schemas deliberately, retain old plan decoding, and add recipe-specific
gap emission only where the engine can classify the condition reliably.

### Phase 4 — admitted source scaffolding — implemented

If the rendered authoring checklists prove repetitive and stable, design and
admit a normal transformation recipe for recipe/scenario scaffolding. It must
use plan/apply and have the same confinement, diff, idempotence, and verification
requirements as other source-writing recipes.

### Phase 5 — external recipe trust and opportunity intelligence — implemented

The custom loader, implementation identity, signing, role policy, registry
distribution, deprecation, revocation, and compatibility model are separate
Transformation and Trust subsystems rather than flags on the opportunity
ledger. The finished phase also includes append-only governed refinement,
signed lifecycle events, exact cluster suggestions, cross-repository compare,
near-fit gap reports, value dimensions, unresolved work, and derived state.

## Phase 1 acceptance criteria

The first production-ready ledger must prove:

1. A caller can record one observation without changing Swift source.
2. The recorder rejects an invalid, stale-contract, or unknown-key review
   artifact.
3. The observation binds the exact review bytes and candidate content/source/
   topology identities.
4. Changed paths, declarations, and metrics are derived from the review rather
   than accepted from observer prose.
5. A named installed recipe resolves to the exact built-in descriptor and
   registry fingerprint.
6. A bound plan uses the engine's canonical plan SHA-256; raw file identity is
   retained separately.
7. A proof cannot attach to a different plan, recipe, intent, or incompatible
   source snapshot.
8. Engine-derived facts and observer-supplied judgements remain distinguishable
   in JSON, agent, and Markdown output.
9. Recording the same ID with different bytes fails; supersession preserves the
   original artifact.
10. Cross-document and supersession references use canonical observation hashes;
    a human-facing ID is never treated as content identity.
11. Durable artifact locators are optional, normalized, repository-relative,
    non-authoritative, and may disappear without changing observation identity.
12. Observer prose, list counts, item sizes, control characters, and total
    request bytes are bounded; source excerpts and execution/environment dumps
    are rejected.
13. A topic is presented only as a grouping label and never as evidence of
    equivalence, recurrence, or candidate status.
14. Topic reports retain every valid observation, including superseded records,
    without inferring assessment disposition.
15. Reports expose independent evidence dimensions and no aggregate quality or
    ROI score.
16. Product and opportunity-governance changes remain separately visible while
    both continue to affect exact repository snapshot identity.
17. A governance-only review cannot create a recipe-gap observation.
18. Recording and reporting do not change the transformation or scenario
    registry fingerprints.
19. Bounded output retains a content-addressed continuation artifact.
20. The SwiftPM/Xcode plugin remains analysis-only and does not record
    opportunities.
21. The schema has no credential-bearing field, conservative checks reject
    obvious private-key or credential-shaped input, and reports do not claim
    that arbitrary prose has been proven secret-free.

## Phase 2 acceptance additions

Assessment support must additionally prove:

1. Every valid observation in the topic set at assessment creation appears
   exactly once in assessment coverage.
2. Supporting, negative-refusal, contradictory, invalid-evidence, and irrelevant
   dispositions remain distinct and require rationale.
3. A schema-invalid observation is reported as a ledger error rather than
   disguised as `invalid-evidence`.
4. Selected exemplars resolve to supporting observations by canonical hash.
5. The stored topic-set hash is reproducible from the covered observation hashes.
6. Later observations preserve the historical assessment and cause current
   reports to label it `outdated-for-current-topic` until superseded.

## Phase 3 acceptance additions

Typed-gap support must additionally prove:

1. Schema-3 plans carry bounded, strictly validated gap packets with stable IDs,
   sources, evidence requirements, related decisions and paths, and recommended
   actions.
2. Schema-1 and schema-2 plans remain decodable, while only a fresh current-schema
   plan may cross the apply boundary.
3. Blocked, protected, review, and decisions-required plans retain zero
   unauthorised operations regardless of their gap metadata.
4. Opportunity recording derives a precise category only when the typed engine
   evidence supports one unambiguous mapping; otherwise it retains the broader
   assessment.

## Phase 4 acceptance additions

Source scaffolding must additionally prove:

1. `opportunities scaffold` remains read-only with respect to source and recipe
   authority.
2. `scaffold-declarative-recipe@1` writes only its four declared package
   skeleton artifacts beneath the managed recipe-package root.
3. The scaffold is explicitly incomplete, cannot be admitted, refuses existing
   paths, requires candidate-assessment approval, verifies exact output, and is
   idempotent through the ordinary transformation runtime.

## Phase 5 acceptance additions

External recipe trust must additionally prove:

1. Candidate approval, admission, and registry publication satisfy their
   distinct configured SSH-identity role thresholds and bind exact canonical
   hashes.
2. Unknown, duplicate, oversized, non-canonical, symlinked, path-escaping, or
   tampered trust artifacts fail closed.
3. Declarative recipes expose only constrained exact templates, typed bounded
   interpolation, fixed engine verification, and non-governance Swift outputs;
   they cannot execute plugins, scripts, shell commands, network hooks, or
   custom verifiers.
4. Admission requires at least one accepted success case, one accepted refusal
   case, exact declared diffs, build/test/analysis/verifier success, and
   idempotence.
5. Registry versions form a signed immutable predecessor chain. Deprecation and
   revocation change the registry fingerprint, remove runtime authority, and
   make previously saved plans stale; revocation is terminal.
6. Observer events cannot establish exemplars, classifications, merges, splits,
   candidate approval, or lifecycle transitions.
7. Reviewer and maintainer events bind exact meaning, both policy hashes, actor,
   role, timestamp, and expiry; changing any field or either policy invalidates
   the decision.
8. Merge and split change only derived grouping, retain every original artifact,
   and require a signed event.
9. Cluster, compare, gap, value, unresolved, and state reports are deterministic,
   bounded, non-mutating, and expose limitations without an opaque score.

## Recommendation

All five phases are implemented. Dogfood the complete chain in SwiftAssist and
then in an explicitly authorised Northstar pilot. Keep opaque model clustering
and arbitrary executable plugins out of scope; exact advisory clustering is
implemented, while authority remains narrow, cryptographically bound, and
exercised through the existing transformation runtime.

The near-term product statement should be precise:

> SwiftAssist records where admitted recipes stopped, binds recurring gaps to
> exact review and transformation evidence, and helps maintainers decide what
> should become deterministic next. Recipe authority changes only through the
> existing reviewed registry and acceptance process.

That is already a meaningful compounding loop. It turns bespoke work into
durable evidence while preserving the codebase's strongest property: no amount
of observation, repetition, or agent confidence can bypass explicit
transformation authority and verification.
