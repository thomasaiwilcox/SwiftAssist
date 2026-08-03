# SA-SCENARIO-16 — Evolve a Codable model compatibly

Status: implemented bounded v1. Backing recipe: `evolve-codable-model@1`.

The bounded T1 form adds only a same-key optional property to a directly
declared synthesized-Codable struct. It requires retained old and new JSON
payloads, an explicit nil missing-key default, synthesized omit-nil encoding,
named compatibility tests, and a not-applicable unknown-enum policy. Explicit
`CodingKeys`, custom Codable methods, non-optional fields, renamed keys, enum
unknown-value policy, and version-dependent decoding remain decisions-required.

The recipe-specific verifier binds the exact declaration, payload shapes, and
test sources; post-change repository tests exercise old decode, nil encoding,
new-payload encoding, and supported-value round trips before atomic publication.
`add-stored-property@1` remains intentionally separate.

Normative contract: [SA-SCENARIO-16](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-16--evolve-a-codable-model-compatibly).
