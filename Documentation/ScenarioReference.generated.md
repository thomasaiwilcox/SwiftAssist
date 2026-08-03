# SwiftAssist Engineering Scenario Catalog

Generated from the executable read-only scenario catalog. Do not edit by hand.

The recipe registry remains the authority for executable transformations. A proposed recipe in this catalog is not installed.

| Reference | Scenario | Availability | Execution | Backing |
| --- | --- | --- | --- | --- |
| `SA-SCENARIO-01` | Propagate a defaulted stored property | `implemented` | `plan-apply` | `add-stored-property@1` |
| `SA-SCENARIO-02` | Add an enum case and expose switch consequences | `implemented` | `plan-apply` | `add-enum-case@1` |
| `SA-SCENARIO-03` | Recompose an admitted source family | `implemented` | `plan-apply` | `recompose-source-family@1` |
| `SA-SCENARIO-04` | Derive a bounded async protocol test double | `implemented` | `plan-apply` | `derive-test-double@1` |
| `SA-SCENARIO-05` | Generate an actor-backed in-memory repository | `implemented` | `plan-apply` | `actor-backed-repository@1` |
| `SA-SCENARIO-06` | Generate a deterministic state machine | `implemented` | `plan-apply` | `state-machine@1` |
| `SA-SCENARIO-07` | Propagate a dependency through declared roots | `implemented` | `plan-apply` | `propagate-dependency@1` |
| `SA-SCENARIO-08` | Derive an explicit representation adapter | `implemented` | `plan-apply` | `derive-representation-adapter@1` |
| `SA-SCENARIO-09` | Migrate a callback API to async and throws | `evidence-milestone` | `plan-only` | `migrate-callback-to-async@1` |
| `SA-SCENARIO-10` | Establish explicit task ownership | `evidence-milestone` | `plan-only` | `establish-task-ownership@1` |
| `SA-SCENARIO-11` | Harden actor reentrancy | `evidence-milestone` | `plan-only` | `harden-actor-reentrancy@1` |
| `SA-SCENARIO-12` | Propagate Sendable and isolation contracts | `evidence-milestone` | `plan-only` | `propagate-concurrency-contract@1` |
| `SA-SCENARIO-13` | Correct SwiftUI state ownership | `evidence-milestone` | `plan-only` | `correct-swiftui-state-ownership@1` |
| `SA-SCENARIO-14` | Scaffold a cohesive SwiftUI feature slice | `implemented` | `plan-apply` | `scaffold-swiftui-feature@1` |
| `SA-SCENARIO-15` | Evolve a persistence schema | `evidence-milestone` | `plan-only` | `evolve-persistence-schema@1` |
| `SA-SCENARIO-16` | Evolve a Codable model compatibly | `implemented` | `plan-apply` | `evolve-codable-model@1` |
| `SA-SCENARIO-17` | Add an App Intent that reuses domain behavior | `implemented` | `plan-apply` | `add-app-intent@1` |
| `SA-SCENARIO-18` | Add a typed destination and deep link | `implemented` | `plan-apply` | `add-navigation-destination@1` |
| `SA-SCENARIO-19` | Optimize a measured hot path | `evidence-milestone` | `plan-only` | `optimize-measured-hot-path@1` |
| `SA-SCENARIO-20` | Coordinate saved plans and suite planning | `implemented` | `platform` | `platform` |
| `SA-SCENARIO-21` | Scaffold an incomplete declarative recipe package | `implemented` | `plan-only` | `scaffold-declarative-recipe@1` |

## `SA-SCENARIO-01` — Propagate a defaulted stored property

Adds one explicit defaulted property to an exact nominal and declared representation family without claiming migration or mapper synthesis.

- Catalog ID: `add-stored-property`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `add-stored-property@1`
- Class: `T1-explicit-policy`
- Change contract: `additive`
- Admission gates: `SA-GATE-STRICT-INTENT`

Variants:

- `incompatible-existing-property`: Reject a same-name property with an incompatible declaration (`plan-status:blocked`)
- `lossless-success`: Apply registry-backed lossless propagation (`proof-status:passed`)
- `missing-default`: Request the existing-value decision (`plan-status:decisions-required`)
- `protected-target`: Refuse a protected representation (`plan-status:protected`)

Proves:

- Exact declared nominals receive the defaulted property
- Shadow build, tests, additive preservation, and idempotence pass

Limitations:

- Does not rewrite initializers, CodingKeys, adapters, or persistence migrations

## `SA-SCENARIO-02` — Add an enum case and expose switch consequences

Changes only an exact enum declaration while preserving syntax-derived switch uncertainty as decisions or manual extension points.

- Catalog ID: `add-enum-case`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `add-enum-case@1`
- Class: `T1-explicit-policy`
- Change contract: `additive`
- Admission gates: `SA-GATE-STRICT-INTENT`

Variants:

- `already-present`: Treat an existing case as an idempotent no-op (`plan-status:automatic`)
- `build-consequence`: Prevent publication when an exhaustive switch no longer builds (`proof-status:failed`)
- `explicit-block`: Honor an explicit refusal of unproven switch completeness (`plan-status:blocked`)
- `missing-switch-policy`: Request a decision for unproven switch completeness (`plan-status:decisions-required`)
- `review-success`: Apply the bounded declaration addition (`proof-status:passed`)

Proves:

- The declaration addition is exact
- Uncompilable consequences are not published

Limitations:

- Default-less switch identity is workspace-wide and syntax-derived

## `SA-SCENARIO-03` — Recompose an admitted source family

Routes configured cohesion families through the generic equivalent transformation and publication runtime.

- Catalog ID: `recompose-source-family`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `recompose-source-family@1`
- Class: `T0-equivalent`
- Change contract: `equivalent`
- Admission gates: `SA-GATE-STRICT-INTENT`

Variants:

- `automatic-family`: Apply an admitted cohesive recomposition (`proof-status:passed`)
- `conditional-ambiguity`: Abstain from conditional-compilation ambiguity (`plan-status:blocked`)
- `review-family`: Require an explicit layout approval (`plan-status:review`)

Proves:

- Declared physical operations preserve the syntax-derived declaration and public surfaces

Limitations:

- Does not establish a universal preference for fewer files

## `SA-SCENARIO-04` — Derive a bounded async protocol test double

Generates an actor-isolated managed test double for supported async non-generic function requirements.

- Catalog ID: `derive-test-double`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `derive-test-double@1`
- Class: `T2-constrained-synthesis`
- Change contract: `managed-generation`
- Admission gates: `SA-GATE-OWNERSHIP`, `SA-GATE-STRICT-INTENT`

Variants:

- `drift-regeneration`: Regenerate manually drifted managed output (`plan-status:review`)
- `outside-test-root`: Refuse managed output outside a test source root (`plan-status:blocked`)
- `overload-collision`: Reject handler-name collisions (`plan-status:blocked`)
- `supported-protocol`: Generate and consume the actor test double (`proof-status:passed`)
- `unowned-output`: Refuse an existing output without exact provenance (`plan-status:blocked`)
- `unsupported-requirement`: Block unsupported protocol shapes (`plan-status:blocked`)

Proves:

- Managed bytes derive deterministically from the admitted protocol surface

Limitations:

- Does not generate call capture, mutable handlers, or a reset API

## `SA-SCENARIO-05` — Generate an actor-backed in-memory repository

Creates the current opinionated protocol-plus-actor in-memory repository under explicit ownership and architecture approval.

- Catalog ID: `actor-backed-repository`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `actor-backed-repository@1`
- Class: `T2-constrained-synthesis`
- Change contract: `additive`
- Admission gates: `SA-GATE-OWNERSHIP`, `SA-GATE-STRICT-INTENT`

Variants:

- `budget-block`: Reject a repository exceeding the configured type/protocol budget (`plan-status:blocked`)
- `managed-drift`: Regenerate exact managed repository bytes (`plan-status:review`)
- `managed-success`: Generate and test the in-memory repository (`proof-status:passed`)
- `one-shot`: Generate a developer-owned persistence scaffold (`proof-status:passed`)

Proves:

- The bounded generated actor compiles and passes its concurrency consumer tests

Limitations:

- Does not prove persistence durability or dictionary ordering
- The current recipe always introduces a single-conformer protocol

## `SA-SCENARIO-06` — Generate a deterministic state machine

Generates a managed legal-transition table after validating names, endpoints, pair uniqueness, and reachability.

- Catalog ID: `state-machine`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `state-machine@1`
- Class: `T2-constrained-synthesis`
- Change contract: `managed-generation`
- Admission gates: `SA-GATE-OWNERSHIP`, `SA-GATE-STRICT-INTENT`

Variants:

- `drift-regeneration`: Regenerate drifted managed source (`plan-status:review`)
- `duplicate-transition`: Reject a duplicate state/event pair (`plan-error:invalid-intent`)
- `reachable-success`: Generate and test all declared transitions (`proof-status:passed`)
- `unreachable-state`: Block an unreachable declared state (`plan-status:blocked`)

Proves:

- Generated transition code corresponds to the explicit validated table

Limitations:

- Does not choose product states, events, transitions, or side effects

## `SA-SCENARIO-07` — Propagate a dependency through declared roots

Propagates an explicitly named dependency through exact composition and forwarding sites without inventing a dependency-injection architecture.

- Catalog ID: `propagate-dependency`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `propagate-dependency@1`
- Class: `T1-explicit-policy`
- Change contract: `refactor`
- Admission gates: `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `abstention`: Refuse an unsupported or incomplete bounded shape (`plan-status:decisions-required`)
- `success`: Plan and verify the admitted bounded shape (`proof-status:passed`)

Proves:

- The admitted bounded recipe plans deterministically and passes its recipe-specific verifier

Limitations:

- Only the explicitly admitted v1 shape is supported

## `SA-SCENARIO-08` — Derive an explicit representation adapter

Generates a field-complete adapter from explicit direct, renamed, transformed, defaulted, omitted, and lossy mapping policy.

- Catalog ID: `derive-representation-adapter`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `derive-representation-adapter@1`
- Class: `T2-constrained-synthesis`
- Change contract: `managed-generation`
- Admission gates: `SA-GATE-HISTORICAL-FIXTURES`, `SA-GATE-OWNERSHIP`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `abstention`: Refuse an unsupported or incomplete bounded shape (`plan-status:decisions-required`)
- `success`: Plan and verify the admitted bounded shape (`proof-status:passed`)

Proves:

- The admitted bounded recipe plans deterministically and passes its recipe-specific verifier

Limitations:

- Only the explicitly admitted v1 shape is supported

## `SA-SCENARIO-09` — Migrate a callback API to async and throws

Records continuation, cancellation, isolation, compatibility, and error-mapping decisions before any callback migration can write source.

- Catalog ID: `migrate-callback-to-async`
- Availability: `evidence-milestone`
- Execution: `plan-only`
- Backing: `migrate-callback-to-async@1`
- Class: `T3-semantic-judgement`
- Change contract: `refactor`
- Admission gates: `SA-GATE-CANCELLATION`, `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `complete-packet`: Block mutation after all decisions until the evidence gate exists (`plan-status:blocked`)
- `decision-packet`: Return the missing typed semantic decisions (`plan-status:decisions-required`)

Proves:

- The typed evidence packet is executable while source mutation remains impossible

Limitations:

- This evidence-milestone recipe never emits source operations

## `SA-SCENARIO-10` — Establish explicit task ownership

Requires an explicit lifecycle owner, cancellation point, and result consumer for unstructured task candidates.

- Catalog ID: `establish-task-ownership`
- Availability: `evidence-milestone`
- Execution: `plan-only`
- Backing: `establish-task-ownership@1`
- Class: `T3-semantic-judgement`
- Change contract: `refactor`
- Admission gates: `SA-GATE-CANCELLATION`, `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `complete-packet`: Block mutation after all decisions until the evidence gate exists (`plan-status:blocked`)
- `decision-packet`: Return the missing typed semantic decisions (`plan-status:decisions-required`)

Proves:

- The typed evidence packet is executable while source mutation remains impossible

Limitations:

- This evidence-milestone recipe never emits source operations

## `SA-SCENARIO-11` — Harden actor reentrancy

Exposes explicit consistency strategies for actor state crossing suspension points without selecting one automatically.

- Catalog ID: `harden-actor-reentrancy`
- Availability: `evidence-milestone`
- Execution: `plan-only`
- Backing: `harden-actor-reentrancy@1`
- Class: `T3-semantic-judgement`
- Change contract: `refactor`
- Admission gates: `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `complete-packet`: Block mutation after all decisions until the evidence gate exists (`plan-status:blocked`)
- `decision-packet`: Return the missing typed semantic decisions (`plan-status:decisions-required`)

Proves:

- The typed evidence packet is executable while source mutation remains impossible

Limitations:

- This evidence-milestone recipe never emits source operations

## `SA-SCENARIO-12` — Propagate Sendable and isolation contracts

Propagates an approved compiler-backed concurrency boundary while requiring separate approval for every unchecked conformance.

- Catalog ID: `propagate-concurrency-contract`
- Availability: `evidence-milestone`
- Execution: `plan-only`
- Backing: `propagate-concurrency-contract@1`
- Class: `T3-semantic-judgement`
- Change contract: `refactor`
- Admission gates: `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `complete-packet`: Block mutation after all decisions until the evidence gate exists (`plan-status:blocked`)
- `decision-packet`: Return the missing typed semantic decisions (`plan-status:decisions-required`)

Proves:

- The typed evidence packet is executable while source mutation remains impossible

Limitations:

- This evidence-milestone recipe never emits source operations

## `SA-SCENARIO-13` — Correct SwiftUI state ownership

Captures source-of-truth, creation-site, lifetime, identity, and mutation-right decisions before changing property wrappers.

- Catalog ID: `correct-swiftui-state-ownership`
- Availability: `evidence-milestone`
- Execution: `plan-only`
- Backing: `correct-swiftui-state-ownership@1`
- Class: `T3-semantic-judgement`
- Change contract: `refactor`
- Admission gates: `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `complete-packet`: Block mutation after all decisions until the evidence gate exists (`plan-status:blocked`)
- `decision-packet`: Return the missing typed semantic decisions (`plan-status:decisions-required`)

Proves:

- The typed evidence packet is executable while source mutation remains impossible

Limitations:

- This evidence-milestone recipe never emits source operations

## `SA-SCENARIO-14` — Scaffold a cohesive SwiftUI feature slice

Creates a budgeted SwiftUI slice around explicit state, actions, existing domain behavior, previews, and focused tests.

- Catalog ID: `scaffold-swiftui-feature`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `scaffold-swiftui-feature@1`
- Class: `T2-constrained-synthesis`
- Change contract: `additive`
- Admission gates: `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-OWNERSHIP`, `SA-GATE-STRICT-INTENT`

Variants:

- `abstention`: Refuse an unsupported or incomplete bounded shape (`plan-status:decisions-required`)
- `success`: Plan and verify the admitted bounded shape (`proof-status:passed`)

Proves:

- The admitted bounded recipe plans deterministically and passes its recipe-specific verifier

Limitations:

- Only the explicitly admitted v1 shape is supported

## `SA-SCENARIO-15` — Evolve a persistence schema

Requires old stores, explicit schema policy, isolated migration, round trips, and CloudKit constraints before publication.

- Catalog ID: `evolve-persistence-schema`
- Availability: `evidence-milestone`
- Execution: `plan-only`
- Backing: `evolve-persistence-schema@1`
- Class: `T3-semantic-judgement`
- Change contract: `migration`
- Admission gates: `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-HISTORICAL-FIXTURES`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `complete-packet`: Block mutation after all decisions until the evidence gate exists (`plan-status:blocked`)
- `decision-packet`: Return the missing typed semantic decisions (`plan-status:decisions-required`)

Proves:

- The typed evidence packet is executable while source mutation remains impossible

Limitations:

- This evidence-milestone recipe never emits source operations

## `SA-SCENARIO-16` — Evolve a Codable model compatibly

Admits only explicitly bounded coding-key, default, unknown-value, old-payload, and round-trip policy.

- Catalog ID: `evolve-codable-model`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `evolve-codable-model@1`
- Class: `T1-explicit-policy`
- Change contract: `migration`
- Admission gates: `SA-GATE-HISTORICAL-FIXTURES`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `abstention`: Refuse an unsupported or incomplete bounded shape (`plan-status:decisions-required`)
- `success`: Plan and verify the admitted bounded shape (`proof-status:passed`)

Proves:

- The admitted bounded recipe plans deterministically and passes its recipe-specific verifier

Limitations:

- Only the explicitly admitted v1 shape is supported

## `SA-SCENARIO-17` — Add an App Intent that reuses domain behavior

Adds a bounded App Intent surface that delegates to an existing domain command and validates target/availability evidence.

- Catalog ID: `add-app-intent`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `add-app-intent@1`
- Class: `T2-constrained-synthesis`
- Change contract: `additive`
- Admission gates: `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-OWNERSHIP`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `abstention`: Refuse an unsupported or incomplete bounded shape (`plan-status:decisions-required`)
- `success`: Plan and verify the admitted bounded shape (`proof-status:passed`)

Proves:

- The admitted bounded recipe plans deterministically and passes its recipe-specific verifier

Limitations:

- Only the explicitly admitted v1 shape is supported

## `SA-SCENARIO-18` — Add a typed destination and deep link

Propagates an explicit route, payload, URL pattern, parser, router, platform presentation, and restoration policy.

- Catalog ID: `add-navigation-destination`
- Availability: `implemented`
- Execution: `plan-apply`
- Backing: `add-navigation-destination@1`
- Class: `T1-explicit-policy`
- Change contract: `additive`
- Admission gates: `SA-GATE-COMPILER-IDENTITY`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `abstention`: Refuse an unsupported or incomplete bounded shape (`plan-status:decisions-required`)
- `success`: Plan and verify the admitted bounded shape (`proof-status:passed`)

Proves:

- The admitted bounded recipe plans deterministically and passes its recipe-specific verifier

Limitations:

- Only the explicitly admitted v1 shape is supported

## `SA-SCENARIO-19` — Optimize a measured hot path

Requires a bound workload, behavioral equivalence, and runtime improvement gate before any measured optimization claim.

- Catalog ID: `optimize-measured-hot-path`
- Availability: `evidence-milestone`
- Execution: `plan-only`
- Backing: `optimize-measured-hot-path@1`
- Class: `T3-semantic-judgement`
- Change contract: `refactor`
- Admission gates: `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-RUNTIME-MEASUREMENT`, `SA-GATE-STRICT-INTENT`

Variants:

- `complete-packet`: Block mutation after all decisions until the evidence gate exists (`plan-status:blocked`)
- `decision-packet`: Return the missing typed semantic decisions (`plan-status:decisions-required`)

Proves:

- The typed evidence packet is executable while source mutation remains impossible

Limitations:

- This evidence-milestone recipe never emits source operations

## `SA-SCENARIO-20` — Coordinate saved plans and suite planning

Exercises same-repository path/symbol conflict detection, read-only suite planning, stale-plan rejection, dirty-workspace preservation, and single-repository recovery.

- Catalog ID: `coordinate-saved-plans`
- Availability: `implemented`
- Execution: `platform`
- Backing: `platform`

Variants:

- `dirty-baseline`: Preserve dirty and untracked source through shadow verification (`proof-status:passed`)
- `overlapping-path`: Report same-repository path overlap (`plan-status:blocked`)
- `overlapping-symbol`: Report affected-symbol overlap (`plan-status:blocked`)
- `recovery`: Restore a fault-injected single-repository transaction (`recovery-status:recovered`)
- `stale-after-apply`: Reject the second plan after the first changes the workspace (`apply-error:stale-workspace`)
- `suite-plan`: Plan two repositories without applying either (`plan-status:review`)

Proves:

- Each repository retains independent verification and publication
- Saved plans with one project-root identity expose path and symbol overlap

Limitations:

- No locking, scheduling, global symbol identity, or atomic cross-repository apply

## `SA-SCENARIO-21` — Scaffold an incomplete declarative recipe package

Creates a hash-bound, explicitly incomplete custom-recipe and scenario skeleton only through transform plan/apply.

- Catalog ID: `scaffold-declarative-recipe`
- Availability: `implemented`
- Execution: `plan-only`
- Backing: `scaffold-declarative-recipe@1`
- Class: `T1-explicit-policy`
- Change contract: `additive`
- Admission gates: `SA-GATE-OWNERSHIP`, `SA-GATE-RECIPE-VERIFIER`, `SA-GATE-STRICT-INTENT`

Variants:

- `unsigned-candidate`: Refuse scaffolding without an exact signed candidate approval (`plan-status:decisions-required`)

Proves:

- Any later source publication remains inside the generic transformation boundary
- Scaffold planning refuses unsigned candidate meaning

Limitations:

- Does not infer recipe operations, approve a candidate, admit a recipe, or publish registry authority
