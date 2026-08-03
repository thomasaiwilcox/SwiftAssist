# SA-SCENARIO-04 — Derive a bounded async protocol test double

Status: implemented. Backing recipe: `derive-test-double@1`.

The current recipe accepts direct async, non-generic function requirements and
generates an actor with immutable `@Sendable` handlers and invocation counts.
It does not promise call capture, mutable handler configuration, or a generated
reset facility.

The executable variants cover supported generation, unsupported requirements,
managed drift, exact ownership provenance, output confinement, and rejection
of overloaded requirement names before they can collide in generated handler
storage. The recipe refuses protocol shapes it cannot reproduce exactly and
rechecks the managed bytes against the admitted direct surface after apply.

Normative contract: [SA-SCENARIO-04](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-04--derive-a-bounded-async-protocol-test-double).
