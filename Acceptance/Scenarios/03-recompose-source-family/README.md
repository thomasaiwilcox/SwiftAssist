# SA-SCENARIO-03 — Recompose an admitted source family

Status: implemented. Backing recipe: `recompose-source-family@1`.

The product request is to reduce fragmentation in an explicitly configured
source family. Admission comes from the existing cohesion engine; the recipe is
not a general “merge small files” heuristic. SwiftAssist must preserve the
syntax-derived declaration/public surfaces, normalized verification output,
build, tests, and idempotence.

The fixtures cover automatic and review families plus an ambiguity that cannot
produce automatic operations. They keep production/test roles and protected or
generated sources within the current recomposition contract.

Normative contract: [SA-SCENARIO-03](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-03--recompose-an-admitted-source-family).
