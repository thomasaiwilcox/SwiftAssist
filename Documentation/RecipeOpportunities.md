# Recipe opportunity evidence

SwiftAssist records immutable evidence about authorised work that an installed
transformation recipe did not fully cover. The ledger helps maintainers compare
recurring gaps and choose the right institutional destination without changing
recipe or source authority.

The boundary is strict:

```text
observation -> assessment -> signed candidate approval -> admission -> registry publication
```

- An observation binds one occurrence to an exact change review and optional
  transformation plan/proof. Observer prose remains advisory.
- An assessment classifies every valid observation in one explicit topic. It is
  a review judgement, not authentication or approval.
- `opportunities approve` uses configured SSH reviewer identities to approve
  one exact non-T3 recipe assessment hash.
- A built-in recipe still enters through source review and the compiled
  registry. A repository-owned recipe enters only after declarative validation,
  scenario acceptance, signed maintainer admission, and signed registry
  publication.

`swiftassist opportunities scaffold` only renders a read-only authoring
checklist. It never creates Swift source, acceptance fixtures, a transformation
intent, an approval, or a registry entry. The installed
`scaffold-declarative-recipe@1` recipe provides source scaffolding through
`transform plan` and `transform apply`, which remains the sole generic
source-write boundary.

## Record an observation

First persist a complete change review:

```bash
swiftassist review change \
  --base main \
  --output .swiftassist/reviews/archive-selection \
  --format agent
```

Then write the smallest observer request that supplies only facts SwiftAssist
cannot derive:

```yaml
schema: 1
format: swiftassist-recipe-opportunity-request
id: NORTHSTAR-OBS-0042
topic: selection-command-propagation
review: .swiftassist/reviews/archive-selection/review.json
plan: .swiftassist/runs/archive-selection/plan.json
proof: .swiftassist/runs/archive-selection/proof.json
gap:
  category: near-fit-recipe
  attemptedRecipe: add-app-intent@1
  recipesConsidered:
    - add-app-intent@1
  rationale: The domain command was supported, but one exact declared command surface was not.
recurrenceRationale: The same bounded surface occurs in other command integrations.
semanticInputs:
  - user-facing-title
  - destructive-confirmation-policy
candidateIntentFields:
  - command.title
  - surfaces
stableOperations:
  - register-existing-command-surface
verificationIdeas:
  - exact-declared-surface-coverage
refusalIdeas:
  - ambiguous-command-anchor
possibleDestination: recipe-evolution
```

`taskID` and a hash-bound `specification` locator may also be supplied. `plan`
and `proof` are optional; `proof` requires `plan`. Paths may locate
artifacts outside the repository for ingestion, but durable stored locators are
repository-relative when possible and otherwise omitted. Hashes, not paths,
are authoritative.

Record and inspect the immutable result:

```bash
swiftassist opportunities record observation.yml --format agent
swiftassist opportunities list --topic selection-command-propagation --format agent
swiftassist opportunities show NORTHSTAR-OBS-0042 --kind observation --format json
swiftassist opportunities report \
  --topic selection-command-propagation \
  --format markdown \
  --output .swiftassist/opportunities/reports/selection-command.md
```

The recorder derives the exact review identities, changed paths and
declarations, source roles, targets, review metrics, installed recipe and
scenario fingerprints, plan operations/decisions/approvals/blockers, and proof
checks. A matching plan state may make the gap category `engine-derived`;
candidate fields, recurrence, semantic inputs, and destination remain
`observer-supplied`.

Supported gap categories include the proposal vocabulary without collapsing
bounded variants into generic errors:

- `missing-recipe`, `missing-variant`, `near-fit-recipe`, and
  `unsupported-recipe-version`;
- `unsupported-intent-field`, `unsupported-intent-shape`,
  `unsupported-source-shape`, and `unsupported-surface`;
- `missing-capability`, `missing-planning-capability`, `ambiguous-identity`,
  and `missing-repository-declaration`;
- `semantic-judgement-required`, `architecture-mismatch`, and
  `verification-unavailable`;
- `decisions-required`, `protected-source`, `blocked-plan`, and
  `manual-extension`;
- `verification-failure`, `recipe-defect`, and `suspected-recipe-defect`;
- `semantic-judgement`, `one-off`, and `unknown`.

A topic is only a stable lowercase grouping label. It does not assert that its
observations are mechanically equivalent, recurrent, design-ready, or destined
for a recipe.

## Assess a complete topic

An assessment must cover every valid observation currently in the topic exactly
once by canonical SHA-256. Malformed ledger artifacts block assessment rather
than disappearing from the evidence set.

```yaml
schema: 1
format: swiftassist-recipe-opportunity-assessment-request
id: NORTHSTAR-ASSESS-0014
version: 1
topic: selection-command-propagation
observationCoverage:
  - observationSHA256: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
    disposition: supporting
    rationale: This occurrence exhibits the exact bounded command-surface mechanic.
  - observationSHA256: fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210
    disposition: negative-refusal
    rationale: This source shape has no unique command anchor and must be refused.
disposition: recipe-evolution
transformationClass: T1-explicit-policy
ownershipModes: [in-place]
changeContract: additive
intentSchema:
  version: 1
  rejectsUnknownKeys: true
  fields:
    - name: command
      kind: object
      required: true
      allowedStringValues: []
      fields:
        - { name: title, kind: string, required: true, allowedStringValues: [], fields: [] }
architectureBudgets:
  maximumFilesCreated: 4
  maximumTypesIntroduced: 2
  maximumProtocolsIntroduced: 0
  maximumGeneratedLines: 400
  maximumGeneratedBytes: 32000
  maximumPublicAPIGrowth: 2
stableOperations:
  - register-existing-command-surface
variableInputs:
  - command.title
semanticDecisions:
  - destructive-confirmation-policy
refusalConditions:
  - ambiguous-command-anchor
verificationRequirements:
  - exact-declared-surface-coverage
selectedExemplarSHA256:
  - 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
limitations:
  - Human product acceptance is not established by the bound deterministic review.
```

Create the immutable assessment and render its checklist:

```bash
swiftassist opportunities assess assessment.yml --format agent
swiftassist opportunities show NORTHSTAR-ASSESS-0014 --kind assessment --format json
swiftassist opportunities scaffold NORTHSTAR-ASSESS-0014 --format markdown
```

Coverage dispositions retain different meanings:

- `supporting` is positive candidate evidence;
- `negative-refusal` is a valid case an eventual recipe must reject;
- `contradictory` challenges the proposed generalisation;
- `invalid-evidence` is schema-valid but cannot support the conclusion;
- `irrelevant` shares the topic without addressing the assessed mechanic.

Selected exemplars in an unsigned assessment are proposals only. They become a
trusted candidate-design choice only when an authorised reviewer signs the
exact assessment (or appends an exact `mark-exemplar` event). They must be
supporting observations. Later observations leave
the historical assessment untouched and cause reports and checklists to label
it `outdated-for-current-topic`. A new version may use
`supersedesAssessmentSHA256`; the earlier artifact remains present.

Destinations are `recipe-evolution`, `new-recipe`, `new-built-in-recipe`,
`engineering-skill`, `shared-component`, `analysis-rule`, `review-policy`,
`repository-declaration`, `documentation`, `bespoke`,
`insufficient-evidence`, or `rejected`. Only recipe destinations may
claim a transformation class or render a recipe-authoring checklist.

## Approve a recipe candidate

Only assessments with `recipe-evolution` or `new-built-in-recipe` disposition
and a non-T3 transformation class are eligible:

```bash
swiftassist opportunities approve NORTHSTAR-ASSESS-0014 \
  --signer architecture-review=/path/to/reviewer-key
```

The approval binds the assessment SHA-256, repository identity, and current
trust-policy SHA-256. It grants no executable authority by itself. Custom recipe
authoring, validation, admission, publication, deprecation, and revocation are
documented in [TrustedRecipeRegistry.md](TrustedRecipeRegistry.md).

## Storage and integrity

```text
.swiftassist/
  opportunities/
    observations/<observation-id>.json
    assessments/<assessment-id>-v<version>.json
    approvals/<assessment-id>-v<version>.json
    events/<event-id>.json
    reports/<derived-report>.md
  artifacts/
    opportunities/<change-index-sha256>
    reports/<bounded-report-sha256>.json
```

Observation and assessment JSON is strictly decoded, canonically hashed, and
published without overwriting an existing ID/version. Corrections append a new
artifact with an exact supersession hash. Existing symlink paths cannot redirect
ledger or report output outside the repository.

Observer requests are limited to 32 KiB. Advisory text, list counts, item sizes,
identifiers, control characters, obvious credential shapes, embedded source
excerpts, fenced payloads, and environment dumps are conservatively bounded or
rejected. Large derived path/declaration indexes use content-addressed overflow
artifacts instead of expanding observer-controlled documents.

Change reports keep product changes, durable opportunity-governance changes,
and operational artifacts distinct. Reports show independent evidence
dimensions—review outcome, plan/proof presence, exact categories and recipe
versions, path/byte/declaration/public-surface metrics, decisions, blockers,
manual extension points, and assessment dispositions. They do not compute a
quality, confidence, or return-on-investment score.

## Governed refinement and intelligence

`.swiftassist/opportunity-policy.yml` declares observer, reviewer, and
maintainer identities, exact permissions, signature thresholds, and a maximum
signed-decision lifetime. Reviewer and maintainer actions are SSH-signed over
the complete event payload and bind both the opportunity-policy and recipe-
trust-policy hashes. Observer comments and attachments are unsigned evidence;
policy prevents them from establishing classifications, exemplars, merges,
splits, approvals, or lifecycle transitions.

The append-only command surface is:

```text
attach-evidence  comment
merge  split  classify  mark-exemplar  reject
approve  transition
```

Corrections use a `decision-superseded` event. Current opportunity status is
derived from immutable observations, assessments, events, signed approvals,
and recipe lifecycle records. Merge and split events affect derived topic
membership without rewriting any earlier artifact.

Phase 5 reporting is deterministic and advisory:

```text
cluster  compare  gaps  value  unresolved  state
```

`cluster` exposes exact shared gap categories, attempted recipes, source roles,
and intent fields; it never mutates grouping. `compare` accepts additional
repository roots. `gaps` identifies installed near-fit recipes and structured
supported/unsupported surfaces. `value` reports independent occurrence,
review, exemplar, file, declaration, byte, verification, complexity, and
maintenance dimensions and marks unavailable compile-repair/context evidence
as not established. No command emits a confidence or ROI score.

The remaining deliberate restriction is executable code loading: repository-
owned recipes are strict declarative, non-Turing-complete manifests with one
admitted exact-output verifier. Arbitrary plugins and custom verifier code are
outside this trust model.

The implementation rationale and phased roadmap are in
[RecipeOpportunityManagement.md](RecipeOpportunityManagement.md).
