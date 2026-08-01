# Quality-governance implementation and acceptance map

This document maps the normative
[`swiftassist-change-quality-governance-proposal-v0.1.md`](../swiftassist-change-quality-governance-proposal-v0.1.md)
to implementation and executable evidence. Report artifacts also carry a
`proposalReference`, allowing an agent to return to the relevant proposal sections.

## Roadmap phases

| Proposal phase | Implemented surface | Primary proof |
| --- | --- | --- |
| Phase 0 — shared substrate | Neutral `VerificationWorkspace`/`VerificationProcessRunner`, local detached revision materialization, canonical content snapshots, snapshot-consuming analysis, strict artifacts | `Verification/VerificationWorkspaceSupport.swift`; `Review/ChangeReviewEngine.swift`; `Review/ReviewDocuments.swift`; review path/Git/contract tests |
| Phase 1 — diff-aware review | `review change`, exact content/move/import/conformance inventory, source-accurate declarations, analyzed status, public syntax, changed findings, budgets, bounded outputs, review/health artifacts | `ReviewModels.swift`; `ChangeReviewEngine.swift`; `ReviewCommand.swift`; `ChangeReviewEngineTests` |
| Phase 2 — policy and intent | Strict policy/specification schemas, typed budgets/patterns/exceptions/runners/constraints, requirement outcomes, proposal-bound governed context | `ReviewDocuments.swift`; `ReviewModels.swift`; `InspectCommand.swift`; proposal-shaped document and CLI context tests |
| Phase 3 — architecture and test packets | Attributes, isolation, members, labels, effects, mutability, returns, declared exemplar comparisons, existing changed-test findings, explicit full/selected execution, shared-lineage caveat | `SourceDocumentIndex.swift`; pattern comparison in `ChangeReviewEngine.swift`; challenge evidence tests |
| Phase 4 — bounded challenge | Six versioned SwiftSyntax operators, fresh shadows, separate control/parse/build/test, five outcomes, network policy, hashes, cost/order/cleanup | `TestChallengeEngine.swift`; generated mutation reference; `MutationOperatorTests`; `TestChallengeEngineTests` |
| Phase 5 — longitudinal comparison | Portable per-dimension health, compatibility checks, explicit two-artifact comparison, mutation dimensions, matched benchmark bindings | health/compare code in `ChangeReviewEngine.swift`; health and mutation comparison tests |
| Phase 6 — overlap and provenance | Bucketed conceptual overlap with material differences; validated plan/proof/review lineage through review and inspect | overlap/lineage code; conceptual-overlap and managed-lineage tests; `inspect provenance` |

## Review engine acceptance gates (§18.1)

| Gate | Evidence |
| --- | --- |
| Byte-identical reports and shuffled discovery | `testCanonicalReviewBytesAreIdenticalForIdenticalInputs` recreates identical files in a different discovery order and compares canonical JSON bytes. |
| Exact local base, no fetch | `VerificationWorkspace.create` resolves with local `git rev-parse` and invokes only detached `git worktree add`; the Git test configures an unreachable remote and verifies the resolved commit identity. |
| Dirty/untracked included; checkout unchanged | `testGitBaselineIncludesDirtyAndUntrackedFilesAndCleansDetachedWorktree` verifies both deltas, before/after content hash, and worktree cleanup. |
| Symlink/path escape rejection | Symlink snapshot and feature `../` path fixtures are rejected. |
| Subdirectory project roots and cleanup | `testGitBaselineSupportsProjectRootInRepositorySubdirectory` verifies relative inventory and no retained worktree. |
| Stale inputs/artifacts | Challenge rejects candidate, review-policy, and specification mismatch; managed lineage rejects stale operation content; strict loaders reject broken artifact bindings. |
| Capability abstention | Review stores capability statuses, skipped rules, semantic degradation, and generated limitations; fixture runs exercise semantic degradation without upgrading evidence. |
| Deterministic truncation and complete artifact | `testBoundedReportIsDeterministicAndRetainsCompleteArtifact` verifies stable envelope, byte count, SHA-256, and decodable full report. |
| Advisory does not gate | Pattern and conceptual-overlap tests produce advisory packets while review passes; exit computation considers only gateable findings and deterministic violations. |
| Exceptions remain scoped | `testExceptionsCannotSuppressDeterministicBudgets` proves an exception cannot waive a budget; review code never enters either fix or transformation apply. |
| Strict schema and legacy compatibility | Recursive JSON key validation plus strict YAML fixtures; `.strictswift/review.yml`; both `swiftassist` and `strictswift` expose the same operator registry. |

## Mutation acceptance gates (§18.2)

| Gate | Evidence |
| --- | --- |
| Exact shapes, negative fixtures, no text fallback | `MutationOperatorTests` covers every registered syntax shape and proves comments, strings, empty/nil returns, and nested unsupported calls abstain. Candidate collection operates only on SwiftSyntax nodes. |
| Fresh shadow and green control | Challenge creates a disposable control workspace and a new `VerificationWorkspace` inside each mutation iteration. Engine tests exercise green and non-green controls. |
| Distinct outcomes | Operator/classifier and engine tests separately verify parse/build invalid, test kill, survivor, timeout, and unavailable/non-green outcomes. |
| Network policy | Execution denies network by default; an allow request without the exact bound policy authority is rejected. |
| Candidate unchanged and cleanup | Exact content identity is checked after challenge; killed and timeout fixtures verify unchanged source and no newly retained verification containers. A hostile custom-runner fixture and a process-runner fixture prove active-root writes are denied. |
| Hash-bound evidence | `TestChallengeReport.validateContract` re-hashes argv and complete outputs; engine tests round-trip the strict artifact. |
| Deterministic order and limits | Candidates sort by path, line, byte offset, and operator ID before `prefix(maximumMutations)`; registry order/version tests lock the contract. |
| Manual survivor adjudication | No built-in CI promotion exists. Operational documentation requires manual adjudication before a caller adopts survivor gating. |

## Authority and real-repository acceptance (§18.3)

The implementation contains no review-to-write path. `review change`, `review compare`,
and `inspect` are read-only; challenge writes only to disposable workspaces and never
publishes. Real-repository mutation acceptance is deliberately not run by the normal
test suite or by read-only review. It requires separate authorization, a pinned product
revision, disposable materialization, workload guards, recorded hashes, and retained
human adjudication exactly as required by proposal §18.3.
