# SA-SCENARIO-08 — Derive an explicit representation adapter

Status: implemented bounded v1. Backing recipe: `derive-representation-adapter@1`.

Every field is explicitly classified. V1 generates only direct and renamed
bidirectional mappings; transformed, defaulted, omitted or lossy fields produce
a decision packet rather than executable source.

Strict inventory, ownership confinement, exact regeneration, historical
fixture presence, symmetric source checks, build and tests are executable
acceptance gates.

Normative contract: [SA-SCENARIO-08](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-08--derive-an-explicit-representation-adapter).
