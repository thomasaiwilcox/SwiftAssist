# SwiftAssist schema-v2 configuration

Every persisted configuration must declare `schema: 2`. Missing and older schemas are rejected; SwiftAssist does not silently translate v1 files.

Analysis configuration does not contain ownership-memory lifecycle or
performance budgets. Those explicit repository contracts use the independent
independent `.swiftassist/memory.yml` format (schema 1 compatibility or
schema 2 ownership contracts) documented in
[MemoryPolicy.md](MemoryPolicy.md). Transformation and review policies are also
separate authority boundaries.

## Minimal configuration

```yaml
schema: 2
profile: standard
```

Profiles are `standard`, `apple-app`, `server`, `library`, and `critical`.
When a configuration file is present, its `profile` is used unless the caller
explicitly passes `--profile`; an explicit CLI value overrides the file's
profile before category defaults are merged.

## Production and test source scopes

SwiftAssist classifies sources before parsing or building project graphs, so
test-only references cannot change production dead-code, dependency, ownership,
or evidence-coverage results.

- `production` analyzes shipping sources and is the default everywhere.
- `tests` analyzes explicitly selected test sources.
- `all` runs isolated production and test passes, then groups both results.

Configure the behavior under `advanced.scopeSettings`, or override it with
`--scope production|tests|all` and
`--test-policy relaxed|strict|test-rules-only`. The relaxed policy runs
test-specific rules plus general memory, concurrency, and safety checks at
non-gating defaults. Strict applies the selected profile unchanged, while
test-rules-only runs only rules declared as test-specific.

Target metadata supplied by SwiftPM and Xcode plugins takes precedence over
configured mappings and conventional `Sources/` or `Tests/` roots. Ambiguous
standalone files are analyzed as production and emit a classification warning.
The deprecated `analyzeTests` key remains readable: `false` maps to production
and `true` maps to all. Supplying `analyzeTests` together with `scope` is an
error. Overlapping role mappings that classify the same discovered file as
both production and test are also rejected.

Target-aware callers can provide `--source-role production|test` and
`--target-name NAME` when every supplied file belongs to one known target.
This authoritative metadata takes precedence over mappings and path
conventions.

## Apple application configuration

```yaml
schema: 2
profile: apple-app

requiredCapabilities:
  - syntax
  - project-graph

include:
  - Sources/**
  - Tests/**

exclude:
  - "**/.build/**"
  - "**/*.generated.swift"
  - "**/Generated/**"

maxJobs: 4

rules:
  safety:
    enabled: true
    severity: error
  concurrency:
    enabled: true
    severity: warning
  architecture:
    enabled: true
    severity: warning
  performance:
    enabled: true
    severity: info
  complexity:
    enabled: true
    severity: warning
  testing:
    enabled: true
    severity: warning

advanced:
  scopeSettings:
    scope: production
    testPolicy: relaxed
    roleMappings:
      - role: test
        paths:
          - "IntegrationTests/**"
  ruleSettings:
    function-length:
      enabled: true
      severity: warning
      parameters:
        maxFunctionLength: 80
    async-test-timeout:
      enabled: true
      severity: warning
      parameters:
        maxSleepSeconds: 2.0
        maxTimeoutSeconds: 15.0
    import-direction:
      enabled: true
      severity: error
      parameters:
        forbiddenImports:
          - InternalServerOnlyModule
    foundation-in-core:
      enabled: true
      severity: error
      parameters:
        restrictedPathComponents:
          - /Domain/
        forbiddenModules:
          - Foundation
    layered-dependencies:
      enabled: true
      severity: error
      parameters:
        sourceLayerMappings:
          - "Sources/AppUI/**=ui"
          - "Sources/AppData/**=data"
        moduleLayerMappings:
          - "AppData=data"
        forbiddenLayerDependencies:
          - "ui->data"
    module-boundary:
      enabled: true
      severity: error
      parameters:
        sourceModuleMappings:
          - "Sources/AppUI/**=AppUI"
        forbiddenModuleDependencies:
          - "AppUI->AppData"
    circular-dependency:
      enabled: true
      severity: error
      parameters:
        sourceModuleMappings:
          - "Sources/AppUI/**=AppUI"
          - "Sources/AppData/**=AppData"
```

Mapping values use `pattern=name`; dependency edges use `source->destination`.
SwiftAssist never infers a layer or Xcode module from type names. Malformed
mappings and edges are rejected while loading the configuration.

Unknown schema keys, rule IDs, option names, and option value types are actionable configuration errors. Misspelled keys never silently fall back to defaults. The options declared by `swiftassist rules --format json` are authoritative.
The legacy `rules.<category>.options` dictionaries are rejected in v2 because they were untyped and unused; typed rule parameters belong under `advanced.ruleSettings`.

Category `enabled` and `severity` values are inherited by every rule in that
category. A rule-level value overrides its category only when the key is
present; adding parameters or file patterns does not silently reset severity.
Conditional overrides follow the same rule. Matching conditionals are applied
from lower to higher `priority`, with declaration order breaking ties, so the
highest-priority explicit value wins. Omitted `priority` defaults to `0`, and
omitted `ruleOverrides` defaults to an empty mapping.

### Global thresholds

`advanced.thresholds` is a compatibility-friendly shorthand for exact typed
rule options. Partial mappings are valid; omitted values retain their defaults.
Each key affects only the owning rule shown below:

| Threshold key | Owning rule option |
| --- | --- |
| `maxCyclomaticComplexity` | `cyclomatic-complexity.maxComplexity` |
| `maxMethodLength` | `function-length.maxFunctionLength` |
| `maxNestingDepth` | `nesting-depth.maxNestingDepth` |
| `maxParameterCount` | `parameter-count.maxParameterCount` |
| `maxPropertyCount` | `god-class.maxProperties` |
| `maxFileLength` | `file-length.maxFileLength` |

The same `maxFileLength` value is also the default maximum output size for the
separate recomposition workflow. A value declared under
`advanced.ruleSettings.<rule>.parameters` overrides its global shorthand for
that rule.

`maxTypeComplexity` remains readable and round-trippable for schema-v2
compatibility, but it has no analysis effect. The former aggregate did not have
a stable definition. Configure the typed `god-class` method, property,
dependency, and responsibility metrics instead.

## Evidence and severity

Severity controls presentation. It does not change evidence strength.

- A deterministic finding is gateable only when its descriptor’s required capabilities were present.
- An advisory finding always has `gateable: false`, including when configured with `severity: error`.
- A rule whose required evidence is unavailable appears in `skippedRules`; SwiftAssist does not run a weaker lexical substitute.
- Learned false-positive feedback may suppress advisory review leads only; it
  cannot suppress a deterministic gateable finding.

Advisory rules are opt-in. Enable the review families a
team wants under `advanced.ruleSettings`; this keeps the default and build-tool
plugin pass bounded to deterministic checks while preventing advice from being
mistaken for a default quality gate.

`code-duplication` and `file-fragmentation` are deliberate exceptions: both are
enabled by default, always advisory, and can never affect process exit status.
Their bounded syntax/project-graph passes work without SourceKit and expose
separate typed decision packets. Deterministic `file-family-drift` findings
exist only for top-level recomposition families configured with
`policy: enforce`.

See [Recomposition.md](Recomposition.md) for the typed top-level
`recomposition` section and the separate verified multi-file workflow.

### Repeated and similar code

```yaml
schema: 2
advanced:
  ruleSettings:
    code-duplication:
      enabled: true
      severity: warning
      parameters:
        minimumTokens: 50
        minimumStatements: 6
        minimumStructuralSimilarity: 0.82
        minimumBehavioralSimilarity: 0.80
        compareAcrossModules: false
        analyzeTests: true
        excludeGenerated: true
        maxCandidatesPerRegion: 64
```

Production and test code are compared separately. Source-module mappings from
`module-boundary` are reused when present; otherwise conventional
`Sources/<Target>` and `Tests/<Target>` paths define modules. Cross-module
matching is opt-in because extraction ownership is an architectural decision.

## Capability requirements

Supported capability names are:

- `syntax`
- `semantic`
- `compiler`
- `index`
- `project-graph`
- `project-evidence`

Use configuration or the CLI to make missing infrastructure a hard analysis error:

```bash
swiftassist ci Sources \
  --config .swiftassist.yml \
  --require-capabilities syntax,project-graph
```

Requesting `semantic` selects at least hybrid semantic mode. Requesting `index` selects full mode. Requesting an unavailable capability fails before rule execution.

Full semantic mode reads compiler arguments from an existing SwiftPM build
description; it never starts a build. By default SwiftAssist searches `.build`
beneath the analysis root. Projects that use `swift build --scratch-path` can
set the scratch directory in configuration:

```yaml
schema: 2
semanticMode: full
semanticStrict: true
semanticBuildPath: ../swiftassist-build
```

Relative paths resolve from the analysis project root. `check`, `ci`, and
`baseline` accept `--semantic-build-path` as a command-line override. The
directory must contain SwiftPM's `description.json` for the selected sources;
directory existence alone is not treated as semantic evidence.

The deterministic `insecure-crypto` rule additionally requires an
authoritative SourceKit declaration USR. Module-level prohibited APIs must
match the resolved module and declaration spelling; nested APIs must also
match SourceKit's qualified containing declaration. Unresolved or same-named
user declarations produce no finding.

### Compiler evidence

Compiler-backed rules require a schema-2/schema-3 compiler evidence manifest,
a direct SourceKit resolved-call export, or a schema-1 self-contained compiler
evidence bundle. Schema 2 directly covers `main-actor-blocking`; schema 3
declares exact coverage for both `main-actor-blocking` and
`critical-section-await`:

```bash
swiftassist evidence capture-swiftpm-diagnostics Sources \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --output .swiftassist/compiler-diagnostics.json
```

This explicit command replays current SwiftPM module metadata as successful,
read-only typechecks and covers only SwiftAssist's built-in stable diagnostic
classifications. It normalizes warning controls so suppressions and
warnings-as-errors cannot hide warning-backed facts. `global-state`,
`main-thread-ui`, `mutable-static`, and `non-sendable-capture` coverage requires
Swift 6 mode, `-strict-concurrency=complete`, or `-warn-concurrency` in every
selected module command. `main-thread-ui` also requires an absolute, usable
SDK root in SwiftPM metadata. Ordinary `check`, `ci`, and plugin analysis never
invoke the compiler.

```yaml
schema: 2
profile: critical
compilerEvidence: .swiftassist/compiler-evidence.json
requiredCapabilities:
  - syntax
  - project-graph
  - compiler
```

The CLI may override the path with `--compiler-evidence`. Relative paths are
resolved from the analysis project root. A direct resolved-call export or a
bundle containing one also requires the same
`semanticBuildPath`/`--semantic-build-path` used to produce it. SwiftAssist
rejects stale source or build-metadata hashes, overlapping bundle coverage,
mismatched Swift
versions, incomplete invocations, unknown compiler rule IDs, undeclared
invocations, invalid locations, unsupported schemas, and unknown keys.

Coverage is evaluated per rule and source. A partial manifest, direct export,
or bundle may produce findings for the exact rules it covers, but it cannot satisfy the run-level
`compiler` capability. Direct programmatic attempts to add that capability
without validated full coverage are ignored. See
[CompilerEvidence.md](CompilerEvidence.md) for the exchange format.

### Apple project evidence

Apple target contracts use a separate schema-v2 project evidence manifest:

```yaml
schema: 2
profile: apple-app
projectEvidence: .swiftassist/project-evidence.json
requiredCapabilities:
  - project-evidence

advanced:
  ruleSettings:
    apple-target-capability:
      enabled: true
      severity: error
    apple-privacy-metadata:
      enabled: true
      severity: error
    apple-bundle-resource:
      enabled: true
      severity: error
    apple-build-configuration:
      enabled: true
      severity: error
    apple-persistence-configuration:
      enabled: true
      severity: error
```

The CLI may override the path with `--project-evidence`. Relative paths resolve
from the analysis project root. SwiftAssist rejects old schemas, unknown keys,
incomplete target extraction, stale sources or project inputs, unknown targets,
incorrect fact families, partial shared-source coverage, and invalid
locations. Direct programmatic attempts to add `project-evidence` without a
validated store are ignored. See [ProjectEvidence.md](ProjectEvidence.md).

## Rule-specific settings

Rule IDs use lowercase kebab-case. Rule settings belong under `advanced.ruleSettings`:

```yaml
schema: 2
advanced:
  ruleSettings:
    cyclomatic-complexity:
      enabled: true
      severity: error
      parameters:
        maxComplexity: 12
        checkInitializers: true
        checkAccessors: false
    nesting-depth:
      enabled: true
      severity: warning
      parameters:
        maxNestingDepth: 5
        countSwitchCases: true
        countClosureNesting: false
    unsafe-documentation:
      enabled: true
      severity: warning
      parameters:
        operations:
          - force-unwrap
          - force-try
          - force-cast
          - unchecked-sendable
          - unsafely-unwrapped
          - unsafe-bit-cast
          - unsafe-pointer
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

`filePatterns` scopes only that rule and is applied after the project-wide
include and exclude filters. `include` and `exclude` use the same anchored,
directory-aware glob semantics as the top-level path filters. Partial objects
are valid: omitted arrays default to empty, while `excludeTestFiles` and
`excludeGeneratedFiles` default to `true`. Conditional rule overrides may also
provide file patterns; every override is validated against the same registry
ID and typed option contract.

The deterministic metrics have deliberately narrow definitions:

- `cyclomatic-complexity` starts at one per declared callable and counts syntax-level control-flow paths; nested declared callables are measured separately and closure bodies are excluded from the enclosing metric.
- `nesting-depth` measures configured control-flow nesting per callable; `guard` and same-level `else if` clauses do not increase depth.
- `function-length` is the inclusive physical line span from a callable declaration through its closing brace.
- `optional-chaining-depth` counts only optional-chain nodes in one postfix expression, never `?.` text inside strings or independent argument expressions.

`unsafe-documentation` accepts only the operation names listed above. Expression operations are documented only by a non-empty `// SAFETY:` explanation on the immediately preceding physical line. An `@unchecked Sendable` conformance accepts a non-empty `SAFETY:` explanation in declaration documentation or immediately inside the type; private state names cited by that explanation must still name members of the declaration.

## Baselines and caches

Baselines use schema v2 and analysis caches use format v3; both include canonical rule IDs. Older files are rejected.

Cache invalidation includes configuration schema, the complete registry fingerprint, the running analyzer executable's SHA-256, rule options, resolved capabilities/build inputs, baseline schema, analyzer compatibility version, source content hashes, and the compiler-evidence manifest SHA-256. The executable digest binds private rule behavior as well as public descriptors, so a rebuilt analyzer cannot reuse findings produced by different implementation bytes. Compiler findings are re-evaluated from external evidence on every incremental run rather than persisted as file-local syntax results.

## Automatic fixes

There is no configuration that promotes review-required suggestions into automatic fixes. The SwiftAssist v3 automatic allowlist is empty and `swiftassist fix` does not rewrite source.

## Migration

Use [RuleMigration-v2.md](RuleMigration-v2.md) to replace old IDs. Retired rules have no compatibility alias in configuration files.
