# StrictSwift v2 integration

## Local development

Use `check` for interactive feedback. Local plugin execution defaults to syntax-only, non-blocking analysis:

```bash
strictswift check Sources \
  --profile apple-app \
  --semantic off \
  --format xcode \
  --fail-on-error false
```

Advisory findings are shown but never gate. Compiler-backed rules are reported in `skippedRules` when their evidence provider is unavailable.

## Dedicated CI gate

Use `ci` for deterministic gating and state the infrastructure CI promises to provide:

```bash
set -o pipefail
strictswift ci Sources \
  --config .strictswift.yml \
  --profile critical \
  --require-capabilities syntax,project-graph \
  --format sarif | tee strictswift.sarif
```

Only deterministic findings at error severity affect the exit code. Keep `pipefail` enabled so `tee` cannot hide a failure.

The ordinary JSON report uses schema v3. Agent reports use schema v5. Both
retain a flat findings list and add production/test role groups. Agent v5 keeps
the duplication decision packet unchanged and adds the optional recomposition
packet. SARIF remains SARIF 2.1.0 and includes StrictSwift schema/evidence
properties, capabilities, and skipped rules.

For compiler-backed gating, capture the complete diagnostic stream from the
project's real Swift/Xcode build integration, emit the schema-v2 evidence
manifest, and require it explicitly:

```bash
strictswift ci Sources \
  --config .strictswift.yml \
  --compiler-evidence .strictswift/compiler-evidence.json \
  --require-capabilities syntax,project-graph,compiler \
  --format sarif
```

A raw compiler log is insufficient: it cannot prove which source bytes and
invocations were completely covered. StrictSwift accepts only completed
invocation records with SHA-256-bound sources and per-rule coverage. See
[CompilerEvidence.md](CompilerEvidence.md).

For Apple target contracts, export complete target/configuration facts during
an authorized Xcode or SwiftPM build and bind every inspected project input:

```bash
strictswift ci Sources \
  --config .strictswift.yml \
  --project-evidence .strictswift/project-evidence.json \
  --require-capabilities syntax,project-graph,project-evidence \
  --format sarif
```

A source import or `.xcodeproj` text search is insufficient: neither proves the
effective build configuration, target membership, entitlements, Info.plist,
packaged resources, or schema validation. See
[ProjectEvidence.md](ProjectEvidence.md).

## Swift Package Manager plugin

Attach the plugin to source targets:

```swift
.target(
    name: "Feature",
    plugins: [
        .plugin(name: "StrictSwiftPlugin", package: "StrictSwift")
    ]
)
```

The build-tool plugin resolves the `strictswift` executable target, whose
sources live in `Sources/StrictSwiftCLI`. The target and public product share a
name so SwiftPM and Xcode agree on the built tool path. The plugin declares
Swift files and a discovered configuration as inputs, and a report plus
completion stamp as outputs. This gives SwiftPM and Xcode an incremental
command boundary.

The plugin deliberately uses `--semantic off` and `--fail-on-error false`. Run the full CI command separately; an editor build should not unexpectedly invoke expensive semantic/compiler work or become a reliability gate.

SwiftPM passes authoritative target kind and name metadata. Attaching the
plugin to a test target therefore selects `tests` scope; a source target
selects `production`. Xcode recognizes unit-test and UI-testing product
identifiers. An unrecognized Xcode product kind is treated as production and
produces a plugin warning.

`Tests/Fixtures/PluginConsumer` contains both production and test targets and
is the distribution fixture used to prove role-aware consumer-package
execution.

## Xcode

Prefer the package build-tool plugin. If a script phase is required, declare source/config input file lists and report/stamp outputs, and keep the local phase non-blocking. Do not append `|| true` to the dedicated CI command.

## Agent integrations

Use the agent format for compact source locations, evidence, provenance, supporting context, and review-required structured suggestions:

```bash
strictswift check Sources --format agent --context-lines 2
```

Agents must check `gateable` rather than inferring certainty from severity. They must not apply a structured suggestion merely because it is marked preferred; automatic eligibility is controlled by the separate, currently empty allowlist.

For `code-duplication`, `decisionPacket` contains the complete clone group,
source ranges, independent similarity dimensions, semantic-resolution coverage,
differences, extraction and caution signals, limitations, a review disposition,
and validation guidance. `confidence` is prioritization evidence, not proof of
equivalence. StrictSwift intentionally emits no refactoring edit or proposed API.
See [DuplicationAnalysis.md](DuplicationAnalysis.md) for the packet contract and
agent review workflow.

## Generated rule catalog

Integrations should discover rules through:

```bash
strictswift rules --format json
```

Do not hard-code advertised counts or maintain a second ID catalog. CI regenerates the Markdown registry and diffs it against `Documentation/RuleReference.generated.md`.

## Distribution

Release jobs build and smoke-test native macOS and Linux archives. The Homebrew formula must reference the macOS archive, not the Linux artifact.

## Northstar quarantine

Never point local/plugin/CI analysis at `/Users/thomas/Projects/TaskMan`. Northstar acceptance is a separate workflow that exports the pinned commit with read-only `git archive` into a disposable external directory and performs all reports and caches there.
