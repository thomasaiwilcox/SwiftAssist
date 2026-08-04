# SA-SCENARIO-10 — Establish explicit task ownership

Status: executable governed transformation. Backing recipe: `establish-task-ownership@2`.

The agent must choose the lifecycle owner, cancellation and clearing points,
replacement policy, result/error consumers, inheritance behavior, detached
intent, and capture strength. The recipe verifies those choices and only adds
the declared cancellation/clearing statements; it never rewrites capture
strength.

The variants prove missing-decision output, capture-mismatch refusal, and a
reviewed lifecycle application with its recipe-specific verifier.

Normative contract: [SA-SCENARIO-10](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-10--establish-explicit-task-ownership).
