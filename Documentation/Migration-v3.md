# StrictSwift v2 to SwiftAssist v3

SwiftAssist v3 broadens the product from analysis into repository intelligence
and explicitly authorised deterministic engineering.

## Renamed public products

| v2 | v3 primary | Compatibility |
| --- | --- | --- |
| Package `StrictSwift` | Package `SwiftAssist` | Dependency identity follows repository URL |
| `strictswift` | `swiftassist` | `strictswift` remains a built executable product |
| `strictswift-lsp` | `swiftassist-lsp` | Legacy product remains |
| `StrictSwiftPlugin` | `SwiftAssistPlugin` | Legacy plugin product remains |
| `StrictSwiftCore` product/module | `SwiftAssistCore` product/module | Legacy module publicly re-exports SwiftAssistCore |

## Configuration

New projects should use `.swiftassist.yml` and `.swiftassist/`. Discovery checks
the new namespace first and then all v2 `.strictswift*` paths. Analysis files
remain schema 2. Transformation policy and intents have independent schema 1
contracts. New transformation plans use schema 3 and continue to decode
schema-1 plans created before verification contracts were embedded and
schema-2 plans created before typed gaps were added.

Ownership and memory policy is a separate contract. Schema 1 remains readable;
schema 2 adds ownership contracts and zones. It is discovered at
`.swiftassist/memory.yml` or `.swiftassist/memory.yaml`, then at the equivalent
`.strictswift/` compatibility paths. It is not embedded in schema-v2 analysis
configuration because lifecycle, unsafe-boundary, hot-path, and runtime-budget
authority is independent from ordinary rule configuration.

The `agent-context` packet is schema 3 when emitted by this release. Schema 3
adds an optional ownership section; consumers that ignore absent or unknown
additive sections retain the existing declaration, impact, excerpt, and recipe
candidate fields.

Existing suppression comments remain `strictswift:`. Existing compiler evidence,
project evidence, baseline, recomposition plan/proof and machine-report format
identifiers remain readable.

New baseline and last-run cache files default to `.swiftassist-baseline.json`
and `.swiftassist-last-run.json`. The feedback cache still reads the legacy
`.strictswift-last-run.json` when the v3 file is absent.

## Command migration

All v2 commands are present under `swiftassist`. New command families are:

- `inspect` for bounded repository intelligence;
- `transform recipes` and `transform explain-recipe` for registry discovery;
- `transform plan`, `explain`, `apply`, `verify`, and `recover` for campaigns;
- `transform conflicts` and `suite-plan` for agent/repository coordination.
- `benchmark compare` for matched, source-bound agent adoption gates.
- `inspect ownership`, `retention`, `memory`, `copies`, `allocation`, and
  `unsafe-boundaries` for ownership-memory intelligence;
- `evidence generate-compiler-ownership` plus `compiler-ownership` and
  `runtime-memory` validation for the new evidence layers;
- `review memory` for policy-backed ownership, compiler-site, runtime-scenario,
  strict-memory-safety, and unsafe-boundary review;
- `rules`, `transform recipes`, and `scenarios list` with
  `--domain ownership-memory` for capability discovery.

Build plugins remain read-only. No migration enables automatic source mutation
during a build or editor diagnostic pass.

The v3 memory capability does not reinterpret legacy lexical ownership output
as leak or lifetime proof. Source-only retention paths remain advisory. See
[OwnershipMemory.md](OwnershipMemory.md) for the evidence and authority model.
