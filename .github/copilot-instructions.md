# GitHub Copilot instructions for StrictSwift v2

StrictSwift is a two-tier Swift analyzer. Use the executable registry and the evidence carried by each finding; do not substitute general style preferences for proof.

## Running analysis

```bash
strictswift check <path> --format agent --context-lines 3
```

For each result, inspect `evidence`, `provenance`, `gateable`, `matchedConstruct`, and `supportingContext`.

- Only deterministic, gateable findings at the configured severity may block work.
- Advisory findings are hypotheses or measurement leads and never block CI.
- `skippedRules` means evidence was unavailable, not that the rule passed.
- Compiler, semantic, index, project-graph, and project-evidence rules must abstain rather than fall back to lexical guesses.

## Making changes

The initial v2 automatic allowlist is empty. Do not invoke or emulate an automatic rewrite. Treat every structured edit as `reviewRequired` unless a future registry explicitly marks an allowlisted behavior-equivalent fix.

In particular, do not introduce weak/unowned captures, restructure tasks, change error flow, delete code, replace cryptography, alter resource lifetime, or redesign value/reference semantics solely from advisory output. Establish the ownership, API resolution, control flow, data flow, or measured performance evidence first.

## Repository contracts

- Use `strictswift` for all commands.
- Use [Documentation/RuleReference.generated.md](../Documentation/RuleReference.generated.md) for current IDs, defaults, options, and capabilities.
- Use [Documentation/RuleMigration-v2.md](../Documentation/RuleMigration-v2.md) only for pre-v2 migration.
- Do not copy rule counts or catalogs into agent instructions.
- Do not analyze `/Users/thomas/Projects/TaskMan`. Northstar acceptance is performed only by the guarded pinned-snapshot harness documented in [Acceptance/Northstar-Adjudication.md](../Acceptance/Northstar-Adjudication.md).
