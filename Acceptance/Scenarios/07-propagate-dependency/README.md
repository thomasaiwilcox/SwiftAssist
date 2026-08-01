# SA-SCENARIO-07 — Propagate a dependency through declared roots

Status: implemented bounded v1. Backing recipe: `propagate-dependency@1`.

The T1 planner receives the exact dependency, live/test/preview providers and
uniquely anchored owner/forwarding sites. It preserves the repository's
existing injection architecture and cannot invent a container, singleton,
factory or service locator.

The recipe-specific verifier checks every bound insertion after shadow
application; build/tests and idempotence gate publication. V1 intentionally
requires explicit sites instead of claiming construction-site inference is
complete.

Normative contract: [SA-SCENARIO-07](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-07--propagate-a-dependency-through-declared-roots).
