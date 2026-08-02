# Recipe opportunity system implementation contract

Status: complete in SwiftAssist. External Northstar execution is the only
deferred validation activity.

This document maps the original proposal to executable repository surfaces. It
is an acceptance inventory, not a second design proposal.

| Proposal capability | Implemented contract |
| --- | --- |
| Opportunity lifecycle | `RecipeOpportunityState` derives every proposed status from immutable observations, assessments, events, approvals, admissions, and registry history. |
| Institutional classification | Recipe evolution, new repository recipe, new built-in recipe, skill, component, rule, policy, declaration, documentation, bespoke, insufficient, and rejected destinations are typed. |
| Immutable observation | Strict schema, human ID plus canonical content hash, repository/task/specification/review/plan/proof/registry/scenario bindings, product/governance path separation, and immutable supersession. |
| Structured recipe gap | Schema-3 plans carry typed category, source, summary, supported and unsupported surfaces, semantic inputs, missing evidence, related decisions/paths, existing opportunity, addressability, and recommended action. |
| Evidence grades | Raw, build, test, analysis, review, exemplary, rejected, and superseded labels remain visible alongside independent evidence facts; no scalar quality score is calculated. |
| Recording | Request-file and direct `--review --reason --existing-recipe` modes derive all safe review, change, registry, plan, and proof facts. |
| Aggregation | Explicit topics remain labels. Signed merge/split events alter only derived membership. Exact advisory clustering never mutates state. |
| Assessment | Complete topic closure, distinct supporting/negative/contradictory/invalid/irrelevant dispositions, T0–T3 class, stable/variable/semantic/refusal/verifier fields, and immutable versions. |
| Correct reuse mechanism | Assessments and signed classification events select recipe, skill, component, rule, policy, declaration, documentation, or bespoke work. |
| Roles and policy | `.swiftassist/opportunity-policy.yml` declares observer/reviewer/maintainer identities, permissions, thresholds, and maximum decision lifetime. |
| Identity and signatures | SSH and hardware-backed SSH identities, validity/revocation dates, distinct role thresholds, optional signed-Git-commit enforcement, exact canonical payload hashes, timestamps, and expiries. |
| Append-only audit | Every proposed event kind is typed; comments, attachments, merge, split, exemplar, classification, rejection, approval, scaffold/review/admission/deprecation/revocation, and supersession are immutable event documents. |
| Candidate approval | Reviewer SSH signatures bind exact assessment, repository, trust policy, approval time, and expiry. Changed candidate or policy fails closed. |
| Scaffolding | Opportunity scaffold is read-only. The installed transformation recipe requires the exact live signed candidate approval, then creates only an incomplete declarative package through plan/apply. |
| Admission | Strict declarative schema, accepted success/refusal cases, parse/build/test/analysis/verifier/idempotence, confinement, protected paths, exact diff, reviewer approval, and maintainer signatures. |
| Registry | Signed immutable versions, predecessor history, implementation/scenario/admission/approval hashes, publication time, runtime discovery, deprecation, and terminal revocation. |
| Repository recipes | Repository-owned recipes are deterministic non-Turing-complete manifests; arbitrary executable plugins and verifier code are rejected. |
| Git controls | Policy can require `git verify-commit`; registry and recipe paths remain suitable for CODEOWNERS, protected branches, and signed release review. |
| Capability routing | Permissioned identities allow routine observers, reviewer agents/humans, and maintainers without giving observer evidence executable authority. |
| Prioritisation | Value reports expose occurrences, review/exemplar/rejection counts, median files/declarations/source bytes, review failures, transformation class, verification feasibility, authoring complexity, maintenance factors, and explicitly unavailable context/repair facts. |
| Command family | Record/list/show/attach/comment/assess/compare/cluster/merge/split/classify/mark-exemplar/reject/approve/scaffold/gaps/value/unresolved/state/transition plus recipe validate/admit/publish/deprecate/revoke/registry. |
| Storage and tamper resistance | Canonical JSON, strict unknown-key rejection, bounded input, conservative secret rejection, safe relative locators, content hashes, symlink/path confinement, immutable publish, policy freshness, and chained history. |
| Abuse controls | Untrusted observations cannot promote; prose/count/size bounds limit flooding; contradictory evidence remains; exact clustering is advisory; T3 remains non-writing; credentials are excluded. |
| Northstar pilot | A repository-ready policy, AGENTS instructions, identity declaration guidance, review criteria, and one-month operating procedure are checked in under `Documentation/Pilot/Northstar`. |

The authority invariant is unchanged:

```text
evidence may propose -> signed review may approve meaning
                     -> signed admission and registry may grant recipe authority
                     -> transform apply alone may publish source
```

No opportunity artifact is an implicit transformation input, and the
transformation and review subsystems do not depend on the opportunity module.
