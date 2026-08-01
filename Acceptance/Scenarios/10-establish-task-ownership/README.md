# SA-SCENARIO-10 — Establish explicit task ownership

Status: executable evidence milestone. Backing recipe: `establish-task-ownership@1`.

The registered recipe is read-only and cannot emit operations. The agent must choose the lifecycle owner,
cancellation point, result/error consumer, inheritance behavior, and whether
detached execution is intentional.

Syntax can locate candidates but cannot infer ownership. Admission requires
exact identity, lifecycle and cancellation fixtures, and a verifier that proves
required results are not silently lost.

Normative contract: [SA-SCENARIO-10](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-10--establish-explicit-task-ownership).
