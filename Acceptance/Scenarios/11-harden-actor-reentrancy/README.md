# SA-SCENARIO-11 — Harden actor reentrancy

Status: executable evidence milestone. Backing recipe: `harden-actor-reentrancy@1`.

The registered recipe is read-only and cannot emit operations. Valid strategies include immutable
capture, generation tokens, post-await revalidation, phase splitting, and
non-suspending mutation helpers. SwiftAssist must not choose between them.

Admission requires compiler identity, suspension/state-access evidence,
explicit strategy intent, concurrent invariant tests, and a recipe-specific
verifier beyond the generic refactor approval check.

Normative contract: [SA-SCENARIO-11](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-11--harden-actor-reentrancy).
