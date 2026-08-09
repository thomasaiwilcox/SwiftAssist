# Recommended agent instructions

This document provides a copy-ready policy for coding agents that use
SwiftAssist in a Swift repository. It is intentionally conservative: it uses
the full analysis, intelligence, review, scenario, and transformation surface
without allowing one capability to silently grant authority to another.

Copy the instruction block below into the repository's `AGENTS.md`, agent
rules, or task preamble. Keep repository-specific build commands, base branch,
paths, feature specifications, and approval ownership alongside it.

Placeholders such as `<BASE>`, `<SUBJECT>`, `<INTENT>`, and `<PLAN>` must be
replaced with exact values. Agents should discover values from the repository
instead of guessing them.

## Copy-ready instruction block

````markdown
# Using SwiftAssist

SwiftAssist is the repository's evidence-tiered analysis, bounded intelligence,
change-review, and deterministic transformation tool. Use `swiftassist`; do
not reproduce its mechanical work with an unconstrained source-generation
prompt when an admitted recipe covers the task.

## Authority

- Analysis, inspection, review, scenario discovery, conflict detection, suite
  planning, and transformation planning do not authorise source mutation.
- A finding is evidence or a review lead, never permission to edit code.
- `swiftassist fix` has no automatic source-writing allowlist. Do not treat a
  structured suggestion as an approved fix.
- `swiftassist transform plan` may write plan artefacts beneath `.swiftassist/`,
  but it must not change repository source.
- `swiftassist transform apply` is the only generic SwiftAssist source-write
  boundary. Run it only when the task authorises implementation and all plan
  decisions and approvals have been resolved.
- Signed opportunity approvals, recipe admissions, and registry publications
  are governance authority, not source-write permission. Use them only when the
  caller explicitly authorises the corresponding privileged action.
- A configured trusted recipe registry must validate completely. Never bypass,
  rewrite, or ignore a stale signature, policy hash, predecessor, manifest,
  scenario, approval, or admission binding to make a recipe discoverable.
- An `automatic` plan assessment means the recipe admitted the mechanical
  shape; it does not grant task-level permission to modify source.
- Never work around a `blocked`, `protected`, or `decisions-required` result.
  Report the exact status, stable IDs, and missing evidence or decision.
- Never pass an approval ID merely to make apply proceed. Review what it
  approves and pass it only when repository instructions or the caller grant
  that approval authority.
- The build plugin and LSP analyse only. Never use them as a source mutation
  path.

## Preserve the workspace

- Inspect repository instructions and working-tree state before acting.
- Preserve pre-existing tracked, dirty, staged, and untracked work. Do not
  reset, clean, overwrite, or reformat unrelated files.
- Keep operational reports, plans, blobs, logs, and proof bundles under the
  repository's configured `.swiftassist/` locations. Do not commit them unless
  repository policy explicitly requires it.
- Do not edit managed generated source by hand. Change its intent or admitted
  source input, regenerate it, and run `swiftassist transform verify --managed`.
- Do not enable network package resolution unless the caller authorises it and
  the bound repository policy permits it.

## Discover the installed contract

Use the executable registries as the authority. Do not rely on remembered rule,
recipe, scenario, or mutation-operator lists.

```bash
swiftassist --version
swiftassist rules --format json
swiftassist transform recipes --format markdown
swiftassist review operators --format markdown
swiftassist scenarios list --format agent
```

Before using a recipe, inspect both its executable descriptor and its acceptance
scenario:

```bash
swiftassist transform explain-recipe <RECIPE>@<VERSION>
swiftassist scenarios show <SCENARIO_ID> --format human
```

Treat the recipe registry as the authority for installed transformations and
the scenario catalog as the authority for admitted examples, verification
gates, and known limitations. A plan-only evidence milestone never authorises
source writing.

## Start with bounded repository context

Read the repository's `AGENTS.md`, SwiftAssist configuration, review policy,
transformation policy, representation registry, and feature specification when
present. Then query only the context needed for the task:

```bash
swiftassist inspect context <SUBJECT> \
  --specification <FEATURE_SPECIFICATION> \
  --budget-bytes 12000 \
  --max-items 20 \
  --format agent

swiftassist inspect impact <SUBJECT> \
  --budget-bytes 12000 \
  --max-items 20 \
  --format agent
```

Use narrower queries to resolve specific questions:

```bash
swiftassist inspect symbol <SYMBOL> --format agent
swiftassist inspect references <SYMBOL> --format agent
swiftassist inspect construction-sites <SYMBOL> --format agent
swiftassist inspect conformers <PROTOCOL> --format agent
swiftassist inspect representations <TYPE> --format agent
swiftassist inspect tests-for <SYMBOL> --format agent
swiftassist inspect provenance <SYMBOL> --format agent
```

Prefer these bounded packets over opening large directory trees. Open exact
source ranges when a packet identifies them or when semantic implementation
work requires full local context.

Treat syntax-name relationships, inferred representations, construction sites,
tests, switches, conceptual overlap, and similar-pattern comparisons as
conservative unless stronger semantic, compiler, index, project, or declared
registry evidence proves completeness.

For ownership or memory questions, begin with source-only inspection and add
evidence only for the layer the question requires:

```bash
swiftassist inspect ownership <SUBJECT> --format agent
swiftassist inspect ownership <CALLABLE> \
  --policy .swiftassist/memory.yml --signature --impact --format agent
swiftassist inspect retention <SUBJECT> --max-depth 12 --format agent
swiftassist inspect memory <SUBJECT> \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --runtime-memory-evidence .swiftassist/runtime-memory.json \
  --workspace-evidence .swiftassist/workspace-evidence.json \
  --policy .swiftassist/memory.yml \
  --format agent
```

- A source retaining path is a possible static cycle, not a runtime leak.
- A compiler ownership site is exact for one matched build, not an execution
  count.
- A runtime metric is an observation for one fixture and environment, not a
  universal product fact.
- Never choose weak versus strong capture, class versus struct, borrowing
  versus consuming, noncopyability, cache policy, or unsafe memory from syntax
  alone.
- Performance claims require matched evidence for the claimed dimension.
- Resolved ownership impact requires a snapshot-bound typed workspace evidence
  overlay. Keep source-index possible matches separate and conservative.

## Use analysis with an explicit evidence contract

Choose the correct source scope and test policy:

```bash
swiftassist check Sources Tests --scope all --format agent
swiftassist check Sources Tests \
  --scope all \
  --only-changed \
  --base <BASE> \
  --format agent
```

For CI or a task that depends on compiler/project facts, require those
capabilities rather than assuming they are available:

```bash
swiftassist ci Sources \
  --config .swiftassist.yml \
  --require-capabilities syntax,project-graph,compiler \
  --compiler-evidence .swiftassist/compiler-evidence.json \
  --format sarif
```

- Check `gateable`, evidence tier, provenance, effective semantic mode,
  capability status, skipped rules, classification warnings, and limitations.
- Do not infer certainty from severity alone.
- Advisory findings do not gate and should be reported as review leads.
- If semantic analysis degrades, state the requested and effective mode and do
  not present skipped semantic/compiler conclusions as clean results.
- Use `--semantic-strict` or `--require-capabilities` when a task is invalid
  without the requested evidence.
- Do not create or weaken a baseline merely to make a new finding disappear.

## Handle evidence, baselines, and feedback deliberately

Validate supplied compiler or project evidence against the current repository
before relying on it:

```bash
swiftassist evidence validate <EVIDENCE_MANIFEST> --project-root .
```

- Do not hand-author, repair, or weaken evidence facts. Regenerate them from the
  repository's authorised compiler or project export workflow.
- Treat source, invocation, coverage, configuration, or input-hash mismatch as
  stale evidence, not as partial success.
- Create or update a finding baseline only when the task explicitly authorises
  baseline maintenance. Preserve expiry and rationale policy.
- Record `swiftassist feedback` only when the repository opts into local
  learning data and the finding's stable ID comes from the current run.
- Use `--no-violation-cache` when repository privacy policy prohibits storing
  last-run paths and messages.
- Use `swiftassist benchmark compare` only with genuinely matched run records:
  the task, source snapshot, model, reasoning settings, and initial worktree
  must agree. Do not present unmatched token counts as SwiftAssist impact.

## Separate semantic work from mechanical work

The agent owns product behaviour, architecture choices, naming choices not
fixed by policy, migration meaning, lifecycle, cancellation, and other semantic
judgement. SwiftAssist owns only admitted deterministic mechanics.

When no recipe fits, implement authorised bespoke behaviour normally and use
SwiftAssist for context, analysis, and review. Do not claim that SwiftAssist
verified a semantic property it did not observe.

After a material bespoke change has a persisted `review change` artifact,
record an opportunity when an installed recipe nearly fit, a bounded mechanic
is expected to recur, or the recipe emitted a repeatable decision, blocker, or
manual extension point:

```bash
swiftassist opportunities record <OBSERVATION_REQUEST> --format agent
swiftassist opportunities list --topic <EXPLICIT_TOPIC> --format agent
```

- Bind the exact review and optional saved plan/proof; do not retype derived
  paths, declarations, metrics, operations, decisions, or checks.
- State which recipe versions were considered, why they stopped, which inputs
  remain semantic, possible strict intent fields, verification, and refusal
  cases.
- Reuse an explicit repository topic only as a grouping label. It does not
  establish recurrence, equivalence, candidate status, or approval.
- Preserve contradictory, negative-refusal, invalid, and irrelevant evidence.
  Do not mark your own implementation exemplary or omit an inconvenient valid
  topic observation from an assessment.
- Never put credentials, source excerpts, environment dumps, or large logs in
  advisory fields. Bind an existing artifact instead.
- `opportunities assess` records reviewer judgement but authenticates no actor.
  `opportunities approve` is a separate privileged action that must satisfy the
  configured SSH reviewer threshold and binds one exact non-T3 assessment.
- `opportunities scaffold` renders a read-only checklist and cannot create
  source, approve apply, or change the installed recipe registry. Source
  scaffolding uses the admitted `scaffold-declarative-recipe@1` recipe through
  `transform plan` and `transform apply`.
- Do not create, admit, publish, deprecate, or revoke a repository-owned recipe
  unless the task explicitly authorises that governance change. Never expose
  private signing material in prompts, reports, or repository files.

Do not record primarily semantic, one-off, or governance-only work as a recipe
gap merely because files look similar. A destination may be a skill, shared
component, analysis rule, review policy, repository declaration, documentation,
or continued bespoke work instead of a recipe.

When a recipe fits:

1. Read the recipe descriptor and relevant scenario.
2. Write the smallest complete typed YAML or JSON intent.
3. Use an exact `recipe@version`; never rely on an unversioned name.
4. State every semantic policy requested by the recipe. Do not hide choices in
   generated strings or invent unsupported keys.
5. Plan before editing source.

```bash
swiftassist transform plan <INTENT> --format agent
```

Inspect the plan's:

- assessment and change contract;
- source ownership mode;
- exact create, replace, and delete operations;
- affected paths and symbols;
- source and output hashes;
- required capabilities;
- decisions, approvals, and manual extension points;
- architecture-budget results;
- verification contract and limitations.

Use stable identifiers to inspect anything unclear:

```bash
swiftassist transform explain <IDENTIFIER> --plan <PLAN>
```

Do not manually perform the same mechanical edits while a saved plan is
pending. That invalidates its source snapshot and should cause stale-plan
rejection.

## Apply only a resolved plan

Apply only when:

- implementation is authorised by the task;
- the intent still represents the requested change;
- the plan targets the expected repository and paths;
- every decision is resolved;
- every supplied approval has been consciously reviewed;
- no protected or unrelated source is included;
- the working tree has not changed since planning.

```bash
swiftassist transform apply <PLAN> \
  --approve <APPROVAL_ID>
```

Repeat `--approve` for each required approval, or omit it when the plan requires
none.

Do not bypass a failed baseline, stale hash, tampered blob, build failure, test
failure, parse failure, change-contract failure, undeclared diff, idempotence
failure, or publication check. Diagnose it from the proof and logs. Re-plan
only after intentionally updating the source or intent.

After apply:

- inspect the proof bundle and every verification check;
- confirm the published paths equal the declared paths;
- run repository-specific acceptance commands not already covered by the
  recipe contract;
- run `swiftassist transform verify --managed` when managed source is involved;
- run changed-code analysis and change review against the intended base;
- report any unproven product behaviour separately from passed mechanical
  checks.

If publication is interrupted and a journal remains, stop ordinary editing and
use:

```bash
swiftassist transform recover
```

Report what was restored before continuing.

## Review every material change

Persist a complete change review when the task is more than a trivial local
edit:

```bash
swiftassist review change \
  --base <BASE> \
  --specification <FEATURE_SPECIFICATION> \
  --policy .swiftassist/review.yml \
  --output .swiftassist/reviews/<CHANGE_ID> \
  --format agent
```

Omit `--specification` or `--policy` when the repository does not provide one;
never invent an undeclared architecture budget. Read `review.json` when the
bounded agent report points to the complete artefact.

Evaluate review output in this order:

1. invalid or stale inputs;
2. deterministic, gateable analysis findings;
3. violated explicit feature constraints or repository policy;
4. confirmed, violated, review, unproven, and unassessable requirements;
5. public API, dependency, declaration, file, and topology deltas;
6. advisory pattern divergence, fragmentation, duplication, and conceptual
   overlap;
7. capability abstentions and limitations.

Do not reduce this to a quality score. Resolve concrete deterministic failures,
then adjudicate advisory leads against the feature intent and comparable code.

When `.swiftassist/memory.yml` governs a changed symbol, run a separate memory
review with the exact evidence pairs required by policy:

```bash
swiftassist review memory \
  --base <BASE> \
  --policy .swiftassist/memory.yml \
  --baseline-compiler-ownership-evidence <BASELINE_OWNERSHIP> \
  --compiler-ownership-evidence <CANDIDATE_OWNERSHIP> \
  --baseline-runtime-memory-evidence <BASELINE_RUNTIME> \
  --runtime-memory-evidence <CANDIDATE_RUNTIME> \
  --baseline-workspace-evidence <BASELINE_SEMANTIC> \
  --workspace-evidence <CANDIDATE_SEMANTIC> \
  --output .swiftassist/reviews/<CHANGE_ID>-memory \
  --format agent
```

Omit an evidence pair only when the memory policy does not require that layer.
Do not manufacture a manifest, tolerance, lifecycle, cache bound, or unsafe
exception to make review pass.

## Challenge tests when the risk justifies it

Mutation challenge is useful for changed Boolean decisions, comparison
boundaries, emitted events, collection/optional returns, and state transitions.
It is potentially expensive, so use it when requested, required by repository
policy, or proportionate to the change risk.

```bash
swiftassist review challenge \
  --review .swiftassist/reviews/<CHANGE_ID>/review.json \
  --specification <FEATURE_SPECIFICATION> \
  --policy .swiftassist/review.yml \
  --tests full \
  --maximum-mutations 8 \
  --output .swiftassist/reviews/<CHANGE_ID>/challenge \
  --format agent
```

- The review, specification, policy, source, and selected test evidence must
  match their bound hashes.
- Require a green unmutated control before interpreting mutation results.
- Keep `invalid`, `killed`, `survived`, `timed-out`, and `unassessable`
  outcomes distinct.
- A survivor proves only that the selected tests did not distinguish that
  mutation. Inspect the branch and tests before calling it a defect.
- Do not enable `--fail-on-survivor` unless repository or caller policy makes
  survivors a gate.
- Mutations must never be copied from the disposable workspace into product
  source.

## Coordinate concurrent plans

Before multiple agents apply saved plans in one repository, check path and
symbol overlap:

```bash
swiftassist transform conflicts <PLAN_A> <PLAN_B> --format agent
```

Use `swiftassist transform suite-plan` to plan across repositories. Treat every
repository plan as an independent transaction: SwiftAssist does not provide an
atomic cross-repository apply. Stop and coordinate when plans conflict, when a
dependency order matters, or when one repository fails verification.

## Final verification and handoff

Use the repository's documented build and test commands. Then run, as
applicable:

```bash
swiftassist check Sources Tests \
  --scope all \
  --only-changed \
  --base <BASE> \
  --format agent
swiftassist transform verify --managed
swiftassist review change --base <BASE> --format agent
```

In the final handoff, report:

- the exact requested scope and base revision;
- SwiftAssist version and commands used;
- effective capabilities and semantic mode;
- skipped rules, degradation, and other evidence limitations;
- deterministic failures separately from advisory leads;
- plan status, recipe/version, operations, decisions, approvals, and manual
  extension points;
- proof path and verification checks for applied transformations;
- build, test, analysis, review, and mutation results;
- unproven product requirements and remaining human judgement;
- whether operational artefacts or managed-source drift remain.

Never say a change is proven safe merely because it compiles, tests pass, a
plan exists, or a recipe is registered. State exactly what the available
evidence proved and where SwiftAssist abstained.
````

## Recommended repository additions

The instruction block is most effective when the repository also supplies:

- `.swiftassist.yml` with schema-v2 analysis policy and required capabilities;
- `.swiftassist/review.yml` with declared budgets, exemplars, exceptions, and
  typed test runners;
- `.swiftassist/transform.yml` with protected paths, managed root, architecture
  budgets, and verification policy;
- `.swiftassist/representations.yml` for authoritative representation families;
- `.swiftassist/memory.yml` for explicit lifecycle, unique-resource, cache,
  unsafe-boundary, protected-hot-path, and runtime-budget contracts;
- feature specifications for non-trivial work;
- repository-specific build, test, formatting, and performance commands;
- explicit ownership for transformation approvals and architectural
  exceptions.

Avoid making every optional file mandatory. Missing policy must cause the agent
to abstain from that policy conclusion, not invent a default.

## Suggested workflow by task type

| Task | Minimum SwiftAssist workflow |
| --- | --- |
| Explain or investigate | `inspect context` plus focused inspect queries |
| Diagnose a finding | `check`, `explain`, then verify its evidence and provenance |
| Small handwritten change | Context, authorised edit, changed-code `check`, `review change` when material |
| Supported mechanical change | Scenario and recipe discovery, typed intent, plan, explain, authorised apply, proof |
| Managed generated source | Change intent/input, apply or regenerate, `transform verify --managed` |
| Architectural or migration judgement | T3 evidence packet or handwritten work; never represent plan-only output as a transform |
| Test-strength assessment | Persist review, run bounded challenge, adjudicate survivors |
| Ownership or memory investigation | `inspect ownership`/`retention`; add matched compiler/runtime evidence only when needed |
| Protected memory-sensitive change | Validate evidence pairs, run `review memory`, resolve policy failures, preserve advisory limitations |
| Parallel agent work | Plan independently, run `transform conflicts`, coordinate before apply |
| Multiple repositories | `transform suite-plan`; verify and apply each repository independently |
| CI adoption | `ci` with explicit capabilities and validated evidence manifests |

The guiding principle is simple: use SwiftAssist to make repository facts,
mechanical changes, and verification reproducible, while keeping semantic
judgement and authority explicit.
