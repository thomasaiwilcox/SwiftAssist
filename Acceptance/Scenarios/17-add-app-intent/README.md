# SA-SCENARIO-17 — Add an App Intent that reuses domain behavior

Status: implemented bounded v1. Backing recipe: `add-app-intent@1`.

The recipe names an existing static async domain command, one parameter,
availability and output ownership. Generated `perform()` delegates exactly once
to that command rather than duplicating product behavior.

Architecture budgets, source-role confinement, managed regeneration, a
delegation verifier and affected-package build/tests gate the admitted v1
surface. AppEntity/query, shortcuts and product presentation remain explicit
future extensions.

Normative contract: [SA-SCENARIO-17](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-17--add-an-app-intent-that-reuses-domain-behavior).
