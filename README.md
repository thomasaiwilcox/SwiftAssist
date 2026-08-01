# StrictSwift v2 beta

StrictSwift is an evidence-tiered static analyzer for Swift 6+ codebases. It
combines fast SwiftSyntax analysis, project-wide dependency checks, optional
semantic resolution, compiler diagnostics, and Apple project metadata without
pretending that every source-code pattern is a proven defect.

The executable publishes the exact current totals in the
[generated rule registry](Documentation/RuleReference.generated.md). It is
divided into:

- **deterministic rules**, which may gate CI when their required evidence exists;
- **advisory rules**, which identify review leads and never affect exit status;
- **no automatic fixes** in the initial v2 beta.

StrictSwift works with Apple apps, Swift packages, libraries, command-line
tools, and server Swift. Apple-specific project contracts cover build settings,
entitlements, privacy metadata, resources, and persistence/sync configuration
when supplied with evidence from an authorized build integration.

## Why the evidence model matters

Every rule declares its evidence tier, provenance, and required capabilities in
an immutable registry.

| Finding type | Meaning | CI behavior |
| --- | --- | --- |
| Deterministic | The configured syntax, semantic, compiler, or project fact proves the finding | May fail CI at the configured error severity |
| Advisory | The pattern is a plausible risk that still needs engineering judgment | Reported, but never gates CI |
| Skipped rule | Required evidence was unavailable or incomplete | Reported under `skippedRules`; no lexical fallback is attempted |

This prevents same-spelled user methods, incomplete project information, and
heuristic performance or ownership patterns from being promoted into false
gateable findings.

## What works immediately

Ordinary source analysis does not require a project build. It includes:

- exact syntax policies for force unwraps, force tries, force casts, fatal
  termination, production console output, placeholders, and documented unsafe
  operations;
- exact cyclomatic-complexity, nesting, function-length, optional-chain, and
  literal test timeout/sleep limits;
- configured module boundaries, architecture layers, import direction,
  Foundation restrictions, and dependency cycles;
- opt-in advisory analysis for concurrency, ownership, lifecycle, dead code,
  architecture, performance, security, testing, and SwiftUI complexity;
- deterministic output ordering, duplicate suppression, baselines,
  incremental caching, changed-file analysis, and human, JSON, agent, SARIF,
  and Xcode reports.

Some rules need stronger evidence and abstain without it:

| Capability | Used for | How it is supplied |
| --- | --- | --- |
| `syntax` | AST policies and exact metrics | Always available for parsed Swift files |
| `project-graph` | Cross-file/module policy | Built from the analyzed source set and explicit configuration |
| `semantic` | Resolved declaration identity | SourceKit semantic analysis |
| `index` | Full indexed semantic analysis | Compatible build artifacts and index support |
| `compiler` | Actor isolation, Sendable, availability, deprecation, data-race, exclusivity, and related compiler-proven findings | Schema-v2 compiler evidence from the authoritative build |
| `project-evidence` | Effective Apple target settings and metadata | Schema-v2 project evidence from an authorized project adapter |

## Installation

StrictSwift requires Swift 6.0 or newer. The package supports native macOS and
Linux builds; Apple project integration naturally requires macOS/Xcode.

```bash
git clone https://github.com/thomasaiwilcox/StrictSwift.git
cd StrictSwift
swift build -c release
.build/release/strictswift --version
```

Release automation produces separate native macOS and Linux archives. A
Homebrew formula must use the macOS artifact rather than the Linux archive.

## Quick start

Create `.strictswift.yml` in the project root:

```yaml
schema: 2
profile: apple-app

include:
  - Sources/
  - Tests/
exclude:
  - "**/*.generated.swift"

semanticMode: auto
requiredCapabilities:
  - syntax
  - project-graph

advanced:
  scopeSettings:
    scope: production
    testPolicy: relaxed

  ruleSettings:
    # Advisory families are opt-in and remain non-gating.
    swiftui-view-body-complexity:
      enabled: true
      severity: warning
      parameters:
        maxComplexity: 12
```

Run an interactive check:

```bash
strictswift check Sources Tests --config .strictswift.yml
strictswift check Sources Tests --scope all --test-policy relaxed
```

Production is the default scope for `check`, `ci`, the LSP, and build
integrations. Tests participate only when `tests` or `all` is explicitly
selected. Machine-readable output retains its flat finding list and adds
production/test groups with source-role metadata.

Run deterministic CI output:

```bash
strictswift ci Sources \
  --config .strictswift.yml \
  --require-capabilities syntax,project-graph \
  --format sarif
```

Only deterministic findings with `gateable: true` at error severity affect the
exit status. Giving an advisory rule `error` display severity does not make it
gateable.

## Profiles and configuration

Schema v2 is an intentional clean break. StrictSwift rejects v1 configuration,
baselines, caches, rule IDs, and report schemas rather than silently translating
them. Unknown profiles, rule IDs, option names, and invalid option types are
actionable configuration errors.

Available profiles are:

- `standard` — balanced deterministic source analysis;
- `apple-app` — thresholds and severities suited to Apple applications;
- `server` — backend-oriented reliability defaults;
- `library` — public-library-oriented defaults;
- `critical` — the strictest deterministic profile.

Rule-specific settings belong under `advanced.ruleSettings`:

```yaml
schema: 2
profile: critical

advanced:
  ruleSettings:
    cyclomatic-complexity:
      enabled: true
      severity: error
      parameters:
        maxComplexity: 10

    dead-code:
      enabled: true
      severity: warning
      parameters:
        minimumConfidence: high

    print-in-production:
      enabled: true
      severity: warning
      filePatterns:
        include:
          - "Sources/**"
        exclude:
          - "Sources/MyCLI/**"
        excludeTestFiles: true
        excludeGeneratedFiles: true
```

`filePatterns` is evaluated for that rule after the project-wide include and
exclude filters. Partial overrides are valid; omitted fields keep their v2
defaults.

The complete schema and examples are in
[Documentation/Configuration.md](Documentation/Configuration.md). The
executable registry is the source of truth for rule IDs and typed options:

```bash
strictswift rules --format markdown
strictswift rules --format json
strictswift explain force-unwrap
```

The checked-in
[generated rule reference](Documentation/RuleReference.generated.md) is rebuilt
and compared byte-for-byte in CI. The
[v2 migration table](Documentation/RuleMigration-v2.md) maps every previous
rule ID to its retained, renamed, consolidated, or retired result.

Physical over-decomposition is handled by the separate, verified
[`recompose` workflow](Documentation/Recomposition.md). It moves intact
top-level declarations between files under content hashes, shadow builds/tests,
API comparison, idempotence, and rollback; it does not broaden the empty
single-file automatic-fix allowlist.

## Apple project contracts

Swift source alone cannot prove an Xcode target's effective build settings,
entitlements, Info.plist, privacy manifest, packaged resources, product type,
or persistence configuration. StrictSwift therefore uses a separate
`project-evidence` capability for five opt-in deterministic contracts:

| Rule | Contract |
| --- | --- |
| `apple-build-configuration` | Resolved Swift, concurrency, deployment, optimization, and other explicit build-setting requirements |
| `apple-target-capability` | Entitlements, Info.plist values, iCloud containers, App Groups, and background modes |
| `apple-privacy-metadata` | Non-empty purpose keys and required privacy accessed-API declarations |
| `apple-bundle-resource` | Required resource membership and authoritative resource-validation findings |
| `apple-persistence-configuration` | Explicit SwiftData, Core Data, CloudKit, iCloud, and schema-validation facts |

Example configuration:

```yaml
schema: 2
profile: apple-app
projectEvidence: .strictswift/project-evidence.json
requiredCapabilities:
  - syntax
  - project-graph
  - project-evidence

advanced:
  ruleSettings:
    apple-build-configuration:
      enabled: true
      severity: error
      parameters:
        requiredBuildSettings:
          - SWIFT_VERSION=6

    apple-target-capability:
      enabled: true
      severity: error
      parameters:
        requiredICloudContainers:
          - iCloud.example.App
        requiredBackgroundModes:
          - remote-notification

    apple-privacy-metadata:
      enabled: true
      severity: error
      parameters:
        requiredNonEmptyInfoPlistKeys:
          - NSCameraUsageDescription
```

Project evidence is bound to the exact source files, inspected project inputs,
target membership, and canonical target facts with SHA-256. Incomplete or stale
evidence cannot promote the capability.

See [Documentation/ProjectEvidence.md](Documentation/ProjectEvidence.md) for
the schema and [Documentation/AppleDeterministicSurfaceCensus.md](Documentation/AppleDeterministicSurfaceCensus.md)
for the boundary between static, compiler, project, runtime, measurement, and
human evidence.

## Compiler-backed analysis

Compiler-proven rules cover actor isolation, Sendable captures, data races,
exclusive access, main-thread UI isolation, shared mutable state, known
MainActor blocking calls, suspension while holding recognized locks,
deprecations, deployment-target availability, and app-extension availability.

They consume a schema-v2 compiler manifest whose invocations, arguments, and
sources are hash-bound to the authoritative build. Partial evidence can support
only its covered rule/source pairs and cannot promote the run-wide `compiler`
capability.

```yaml
schema: 2
profile: apple-app
compilerEvidence: .strictswift/compiler-evidence.json
requiredCapabilities:
  - compiler
```

Validate either evidence format before analysis:

```bash
strictswift evidence validate .strictswift/compiler-evidence.json \
  --kind compiler \
  --project-root .

strictswift evidence validate .strictswift/project-evidence.json \
  --kind project \
  --project-root .
```

StrictSwift can also generate those manifests from build-owned exported files;
it never launches Xcode, SwiftPM, or the compiler to acquire them:

```bash
strictswift evidence generate-compiler .strictswift/compiler-evidence-spec.json \
  --project-root . \
  --output .strictswift/compiler-evidence.json

strictswift evidence generate-project .strictswift/project-evidence-spec.json \
  --project-root . \
  --output .strictswift/project-evidence.json
```

See [Documentation/CompilerEvidence.md](Documentation/CompilerEvidence.md) for
the compiler schema and producer responsibilities.

## Reports and integrations

Supported interactive formats are `human`, `json`, `agent`, `sarif`, and
`xcode`. The `ci` command supports compact JSON, detailed JSON, SARIF, and Xcode
output.

Schema-v2 structured findings include:

- `evidence`, `provenance`, and `gateable`;
- a stable finding ID and source location;
- the exact matched construct when available;
- supporting context and evidence hashes;
- run-level `capabilities` and `skippedRules`.

Output is deterministically ordered and exact duplicate diagnostics are
collapsed. Optional learned feedback applies only to advisory review leads and
cannot suppress deterministic findings.

Common commands:

| Command | Purpose |
| --- | --- |
| `strictswift check` | Interactive/local analysis with caching and optional changed-file filtering |
| `strictswift ci` | Deterministic machine-readable CI analysis |
| `strictswift rules` | Render the canonical registry as JSON or Markdown |
| `strictswift explain RULE_ID` | Explain a registered rule and its evidence contract |
| `strictswift evidence generate-project` | Hash and normalize exported build settings, plists, resources, and persistence facts |
| `strictswift evidence generate-compiler` | Normalize a captured diagnostic stream using explicit stable diagnostic-ID mappings |
| `strictswift evidence merge` | Validate and combine per-target or per-invocation manifests |
| `strictswift evidence validate` | Validate compiler or project evidence shape, hashes, coverage, and locations |
| `strictswift baseline` | Create or update a schema-v2 baseline |
| `strictswift feedback` | Record usefulness feedback for advisory analysis |
| `strictswift fix` | Report automatic-fix availability; currently performs no rewrite |
| `strictswift recompose plan` | Read-only discovery and content-addressed multi-file plan |
| `strictswift recompose explain` | Explain one automatic, review, protected, or blocked family |
| `strictswift recompose apply` | Verify in a shadow workspace and publish an atomic approved campaign |
| `strictswift recompose recover` | Restore exact original bytes after an interrupted publication |

See [Documentation/Integration.md](Documentation/Integration.md) for CI and
consumer-package examples.

## SwiftPM and Xcode build-tool plugin

Attach `StrictSwiftPlugin` to a Swift source target:

```swift
.target(
    name: "MyTarget",
    plugins: [
        .plugin(name: "StrictSwiftPlugin", package: "StrictSwift")
    ]
)
```

The plugin declares source/configuration inputs and report/stamp outputs for
incremental SwiftPM and Xcode execution. Plugin analysis intentionally runs
non-blocking syntax checks with semantic mode disabled. Full deterministic
compiler and project gating belongs in a dedicated CI step supplied with
authoritative evidence.

## Automatic fixes

The initial v2 automatic allowlist is empty. `strictswift fix` never opens or
rewrites source files.

Some findings retain structured `reviewRequired` suggestions for humans and
agents. Only idempotent, behavior-equivalent edits may eventually enter the
automatic allowlist; ownership, concurrency, error-flow, lifecycle, dead-code,
resource, and safety changes remain review-only.

## Current limitations

- StrictSwift validates compiler and Apple project evidence but does not yet
  invoke Xcode or generate those manifests itself. Evidence should be produced
  alongside an authorized build.
- Accessibility quality, UI behavior, localization quality, sync conflict
  policy, migrations, performance, responsiveness, energy, and binary size
  require runtime tests, measurement, or human review. Static patterns in
  those areas remain advisory.
- StrictSwift is not a formatter, build system, compiler replacement, signing
  validator, or general Swift refactoring engine.

These limits are deliberate: missing evidence causes abstention, not a more
confident guess.

## Verified status

The current Apple expansion has passed:

- **870 unit and integration tests** with zero failures;
- deterministic registry/documentation regeneration;
- compiler- and project-evidence CLI fixtures;
- SwiftPM and Xcode plugin consumer fixtures;
- a 100,000-line cold syntax run in **1.43 seconds** with **374,800,384 bytes**
  peak RSS on the recorded Apple M4 Pro;
- a one-file incremental run in **0.74 seconds**;
- isolated acceptance against a pinned 311,000-line productivity-app snapshot,
  with zero false gateable findings in the stabilization rule set.

See [Acceptance/Release-Gates.md](Acceptance/Release-Gates.md),
[Acceptance/Apple-Expansion-Gates.md](Acceptance/Apple-Expansion-Gates.md), and
[Acceptance/Northstar-Adjudication.md](Acceptance/Northstar-Adjudication.md)
for the recorded environments, hashes, findings, and scope boundaries.

## Development

Keep SwiftPM scratch data outside the checkout when validating changes:

```bash
Scripts/run-tests.sh
Scripts/run-tests.sh --filter CodeDuplicationRuleTests
```

The runner selects a stable, toolchain-specific scratch directory outside the
checkout. This avoids macOS test-bundle loader failures caused by inherited
filesystem metadata and lets AI agents reuse build products safely. Set
`STRICTSWIFT_SCRATCH_PATH` to choose another external directory, or
`STRICTSWIFT_USE_PREBUILTS=1` to allow SwiftPM's experimental dependency
prebuilts.

Run the registry and consistency gates before release:

```bash
strictswift rules --format markdown --output Documentation/RuleReference.generated.md
swift build -c release --scratch-path /absolute/external/strictswift-build
Scripts/run-performance-gates.sh /absolute/path/to/release/strictswift
```

The performance harness rejects executables resolved from a SwiftPM `debug`
directory so debug overhead cannot be mistaken for an analyzer regression.

## License

StrictSwift is available under the [MIT License](LICENSE).
