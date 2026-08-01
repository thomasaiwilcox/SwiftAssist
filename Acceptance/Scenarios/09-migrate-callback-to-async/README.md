# SA-SCENARIO-09 — Migrate a callback API to async and throws

Status: executable evidence milestone. Backing recipe: `migrate-callback-to-async@1`.

The registered recipe is read-only and cannot emit operations. Its decision packet must name continuation
shape, single-resume assumptions, callback ordering, error identity,
cancellation, isolation, and compatibility lifetime.

Compiler identity, control-flow resume validation, cancellation/double-callback
fixtures, and a recipe-specific continuation verifier are mandatory before any
operation can be planned. Build success alone is insufficient.

Normative contract: [SA-SCENARIO-09](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-09--migrate-a-callback-api-to-asyncthrows).
