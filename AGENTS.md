# AGENTS.md

SwiftAssist is an agent-native deterministic engineering engine for Swift 6+.
It combines evidence-tiered static analysis, bounded repository intelligence,
and explicitly authorised multi-file transformations. `StrictSwift` is the v2
compatibility name; `swiftassist` is the primary v3 executable.

## Authority boundaries

- Analysis is read-only. A finding never authorises a transformation.
- `fix` remains the narrow behaviour-equivalent single-finding path; its
  automatic allowlist is intentionally independent from transformation recipes.
- `inspect` reports syntax-derived leads as conservative unless stronger
  semantic, compiler, index, or project evidence proves completeness.
- `transform plan` is read-only with respect to source. It writes a saved plan,
  canonical intent, and SHA-256-addressed blobs beneath the selected run folder.
- `transform apply` is the only generic write boundary. It requires all bounded
  decisions and review approvals, recreates the plan, verifies in a shadow
  workspace, proves declared diff and idempotence, then publishes atomically.
- `opportunities` records and assesses immutable governance evidence. It may
  write only ledger, report, and content-addressed artifact files beneath
  `.swiftassist`; `opportunities scaffold` renders a read-only checklist and
  must never create Swift source, scenarios, recipes, approvals, or registry
  entries.
- `opportunities approve` signs an exact candidate-assessment hash under the
  repository trust policy. It changes no transformation authority by itself.
- `recipes admit`, `publish`, `deprecate`, and `revoke` may write only signed,
  hash-bound governance artifacts beneath `.swiftassist`. Runtime authority is
  derived from the current valid signed registry; custom recipes remain
  declarative and non-Turing-complete.
- The SwiftPM/Xcode plugin analyses only. It must never mutate consumer source.

## Architecture

- `Sources/StrictSwiftCore/Workspace`: immutable shared discovery, parsing,
  source index, evidence-labelled queries, and impact packets.
- `Sources/StrictSwiftCore/Transformation`: recipe registry, typed intents,
  content-addressed plans, verification, coordination, and atomic recovery.
- `Sources/StrictSwiftCore/Transformation/Recipes`: versioned, declarative,
  non-Turing-complete engineering recipes.
- `Sources/StrictSwiftCore/Trust`: canonical SSH-signed identities, role
  thresholds, exact payload bindings, and trust-policy validation shared by
  candidate approval and recipe admission.
- `Sources/StrictSwiftCore/Cohesion`: the original recomposition campaign and
  the proven shadow-workspace services reused by the generic runtime.
- `Sources/StrictSwiftCore/Rules`: the separate immutable analysis rule registry.
- `Sources/StrictSwiftCore/Opportunity`: strict recipe-gap observations,
  evidence binding, immutable assessments, reports, and read-only authoring
  checklists. Review and transformation may not depend on this subsystem.
- `Sources/StrictSwiftCLI`: the `swiftassist` CLI. SwiftPM also produces the
  `strictswift` compatibility executable from the same target.
- `Sources/StrictSwiftLSP`: the `swiftassist-lsp` product; the old product name
  remains available during migration.

The primary Swift module is `SwiftAssistCore`. The compatibility product/module
`StrictSwiftCore` publicly re-exports it so existing imports remain source
compatible during the v3 migration window.

## Canonical metadata

Do not hand-copy rule or recipe counts. Generate them from the executable:

```bash
swiftassist rules --format markdown
swiftassist transform recipes --format markdown
swiftassist benchmark compare baseline.json assisted.json
```

The checked-in generated references are:

- `Documentation/RuleReference.generated.md`
- `Documentation/TransformationReference.generated.md`

## Validation

- Run tests with `Scripts/run-tests.sh`. Pass normal `swift test` arguments,
  such as `Scripts/run-tests.sh --filter TransformationEngineTests`.
- Override the external scratch directory with
  `STRICTSWIFT_SCRATCH_PATH=/absolute/external/path`. The historical environment
  variable remains supported for CI compatibility.
- Build release before performance gates:
  `swift build -c release --scratch-path /absolute/external/swiftassist-build`.
- Run `Scripts/run-performance-gates.sh` with that release executable. Debug
  SwiftPM binaries are deliberately rejected.
- Validate matched agent-value records with `swiftassist benchmark compare`;
  the schema and default adoption gates are documented in
  `Documentation/AgentBenchmarks.md`.

## Compatibility

Configuration discovery prefers `.swiftassist.yml`, `swiftassist.yml`, or
`.swiftassist/config.yml`, then accepts the equivalent `.strictswift*` paths.
Schema-v2 analysis configuration and legacy evidence/recomposition formats stay
readable. New transformation intents use schema 1, transformation plans use
schema 3 (with schema-1 and schema-2 plan decoding retained), and the
`swiftassist-transformation-intent` format; the legacy transformation format
identifier is accepted when reading.

Suppressions remain `strictswift:` during the compatibility window so existing
source annotations do not require a mass rewrite.
