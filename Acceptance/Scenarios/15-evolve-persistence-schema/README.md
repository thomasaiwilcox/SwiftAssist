# SA-SCENARIO-15 — Evolve a persistence schema

Status: executable evidence milestone. Backing recipe: `evolve-persistence-schema@1`.

The registered recipe is read-only and cannot emit operations. Old/new schemas, optionality/default or
derivation, relationships, CloudKit assumptions, failure policy, historical
stores, and round-trip expectations must all be explicit.

Admission requires transformation-bound Apple project evidence, isolated old
store migration, post-migration invariants, compatibility round trips, and a
registered persistence verifier. Generic migration review does not prove these.

Normative contract: [SA-SCENARIO-15](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-15--evolve-a-persistence-schema).
