# SA-SCENARIO-05 — Generate an actor-backed in-memory repository

Status: implemented. Backing recipe: `actor-backed-repository@1`.

The current recipe deliberately generates a public protocol and a public actor
with in-memory dictionary storage. The scenario documents that exact
architecture and does not claim that the recipe avoids a single-conformer
protocol, provides durability, or preserves dictionary ordering.

Managed and one-shot variants exercise architecture budgets and ownership.
Managed output is byte-compared with exact regeneration; drift produces a
review plan while unowned existing output remains blocked.

Normative contract: [SA-SCENARIO-05](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-05--generate-an-actor-backed-in-memory-repository).
