# SA-SCENARIO-16 — Evolve a Codable model compatibly

Status: implemented bounded v1. Backing recipe: `evolve-codable-model@1`.

The bounded T1 form adds only a same-key optional property to a directly
declared Codable/Decodable struct. It requires retained old payloads and an
explicit unknown-enum policy. Non-optional, renamed-key, custom or
version-dependent decoding remains decisions-required.

The recipe-specific verifier binds the declaration and fixtures; post-change
repository tests decode the retained old payload before atomic publication.
`add-stored-property@1` remains intentionally separate.

Normative contract: [SA-SCENARIO-16](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-16--evolve-a-codable-model-compatibly).
