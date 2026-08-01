# SA-SCENARIO-12 — Propagate Sendable and isolation contracts

Status: executable evidence milestone. Backing recipe: `propagate-concurrency-contract@1`.

The registered recipe is read-only and cannot emit operations. Compiler-backed protocol, conformer,
closure, generic, and managed-test-double changes must be explicit. Every
`@unchecked Sendable` requires an independent approval and invariant; adding
`@MainActor` merely to silence diagnostics is prohibited.

Admission requires hash-bound diagnostics and exact compiler/index identities,
diagnostic closure, affected-target verification, and managed propagation.

Normative contract: [SA-SCENARIO-12](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-12--propagate-sendable-and-isolation-contracts).
