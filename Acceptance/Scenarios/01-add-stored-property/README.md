# SA-SCENARIO-01 — Propagate a defaulted stored property

Status: implemented. Backing recipe: `add-stored-property@1`.

The product request is to add one explicitly typed and defaulted property to an
exact nominal and its declared representation family. The agent owns the field
meaning, default, access, and representation membership. SwiftAssist owns only
the bounded insertion, additive checks, build/tests, idempotence, and atomic
publication.

The fixture must not claim initializer, `CodingKeys`, adapter, archive, or
persistence migration support. It includes successful lossless propagation,
missing-default decisions, protected output, and incompatible existing-property
variants. Existing-property satisfaction now requires exact mutability, type,
access and initializer agreement.

Normative contract: [SA-SCENARIO-01](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-01--propagate-a-defaulted-stored-property).
