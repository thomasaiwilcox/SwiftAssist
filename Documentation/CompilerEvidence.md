# Compiler evidence manifests, artifacts, and bundles

SwiftAssist does not invoke a project compiler during ordinary syntax analysis.
An explicit evidence command or compiler-aware CI supplies a separate JSON
manifest produced from the project's authoritative Swift or Xcode build. This
keeps local/plugin analysis fast while preventing lexical guesses from becoming
deterministic findings.

## Trust boundary

SwiftAssist accepts compiler evidence only when all of these conditions hold:

- `schema` is `2` or `3` and `format` is `strictswift-compiler-evidence`;
- every invocation has a unique ID, compiler version, module name, SHA-256 of
  its exact argument-vector artifact, SHA-256 of its complete raw diagnostic
  stream, successful exit status `0`, and `diagnosticsComplete: true`;
- every invocation source is a normalized project-relative path with the
  SHA-256 of its exact UTF-8 bytes;
- coverage names registered compiler-provenance rule IDs and completed
  invocation IDs;
- every finding belongs to its rule's declared invocation coverage and has an
  in-range, one-based source location;
- compiler diagnostics include a diagnostic ID; resolved-call facts include a
  compiler declaration USR and the rule-specific supporting facts;
- in schema 3, every invocation claiming resolved-call coverage binds the
  SHA-256 of a complete normalized resolved-call export and attests
  `resolvedCallsComplete: true`;
- no unknown keys are present.

A schema-1 `swiftassist-compiler-evidence-bundle` may embed independently
validated schema-2/schema-3 manifests and direct schema-2/schema-3 resolved-call
artifacts. A bundle contains 2...64 unique, canonically ordered components,
including at least one resolved-call artifact. Components retain their native
validation rules. Bundle loading rejects overlapping authority for the same
rule and source instead of merging contradictory complete evidence.

If any source hash is stale, the entire manifest is rejected. If coverage is
partial, covered rules may report findings but the run-level `compiler`
capability remains unavailable. `--require-capabilities compiler` therefore
fails unless every enabled compiler family and analyzed source is covered.

## Format

```json
{
  "schema": 3,
  "format": "strictswift-compiler-evidence",
  "producer": "your-build-adapter/1.0",
  "invocations": [
    {
      "id": "compile-App",
      "moduleName": "App",
      "compilerVersion": "Swift version 6.3",
      "argumentsSHA256": "0000000000000000000000000000000000000000000000000000000000000000",
      "diagnosticsSHA256": "0000000000000000000000000000000000000000000000000000000000000000",
      "exitStatus": 0,
      "diagnosticsComplete": true,
      "sources": [
        {
          "path": "Sources/App/App.swift",
          "sha256": "0000000000000000000000000000000000000000000000000000000000000000"
        }
      ]
    }
  ],
  "coverage": [
    {
      "ruleId": "deprecated-api",
      "invocationIds": ["compile-App"]
    }
  ],
  "findings": [
    {
      "ruleId": "deprecated-api",
      "invocationId": "compile-App",
      "factKind": "compiler-diagnostic",
      "diagnosticId": "availability_deprecated",
      "message": "'oldAPI()' is deprecated",
      "file": "Sources/App/App.swift",
      "line": 42,
      "column": 9,
      "matchedConstruct": "oldAPI()",
      "supportingContext": {}
    }
  ]
}
```

The all-zero hashes above are placeholders and will not validate against real
sources or captured artifacts.

## First-party SwiftPM diagnostic capture

After a successful SwiftPM build, SwiftAssist can replay the semantic portion
of each selected module command as a read-only whole-module diagnostic pass:

```bash
swiftassist evidence capture-swiftpm-diagnostics Sources \
  --project-root . \
  --semantic-build-path /absolute/path/to/swiftpm-scratch \
  --output .swiftassist/compiler-diagnostics.json
```

The command reads an existing `description.json`; it never runs package
resolution or `swift build`. It preserves the target, SDK, language mode,
defines, imports, plugin paths, and concurrency settings from SwiftPM metadata,
while replacing build outputs and module caches with a bounded diagnostic pass
and an isolated temporary cache. Typechecking is sufficient for the ordinary
diagnostic families. Requesting `exclusive-access` instead performs SIL
emission with generated SIL discarded because Swift diagnoses exclusivity
during lowering. Build warning policy is deliberately not semantic input:
capture removes warning suppression, warnings-as-errors, and color settings,
then forces visible, nonfatal, uncolored warnings so warning-backed facts remain
parseable. Every covered source must occur in the same current build
description. Stale metadata, missing sources, an unusable compiler, non-UTF-8
or oversized output, and any nonzero compiler exit refuse the entire capture
rather than claiming negative coverage.

`data-race`, `global-state`, `main-thread-ui`, `mutable-static`, and
`non-sendable-capture` additionally require each selected module command to
enable complete concurrency diagnostics. Swift 6 language mode satisfies this precondition. Swift 5
commands must explicitly contain
`-strict-concurrency=complete` or `-warn-concurrency`; default and targeted
checking are rejected rather than being treated as clean evidence.

The first-party mapping deliberately includes only stable diagnostic IDs.
When one ID spans two SwiftAssist families, declaration syntax must divide it
without consulting diagnostic text:

| Compiler diagnostic ID | SwiftAssist rule |
| --- | --- |
| `actor_isolated_non_self_reference` | `actor-isolation` |
| `actor_isolated_non_self_reference` with an `actor_mutable_state` declaration note inside the selected SDK's AppKit or UIKit framework | `main-thread-ui` |
| `availability_decl_only_in` | `api-availability` |
| `availability_deprecated` | `deprecated-api` |
| `concurrent_access_of_local_capture` | `data-race` |
| `exclusivity_access_required` | `exclusive-access` |
| `inout_argument_alias` | `exclusive-access` |
| `shared_mutable_state_decl` at a file-scope variable binding | `global-state` |
| `shared_mutable_state_decl` at a static type-property binding | `mutable-static` |
| `non_sendable_capture` | `non-sendable-capture` |

`data-race` deliberately owns only the compiler-proven mutation of a captured
local variable in concurrently executing code. Non-Sendable closure captures,
actor isolation, and shared file/static state retain their narrower rule IDs.
Direct rule invocation abstains instead of inferring closure sendability or
concurrent execution from API names such as `async`, `Task`, or `Thread`.

`exclusive-access` remains a compiler-provenance rule. Swift 6.3 emits its
stable `inout_argument_alias` and `exclusivity_access_required` diagnostics
during SIL emission rather than typechecking, so requesting this family opts
the selected module replay into `-emit-sil`. A successful replay provides
complete negative coverage. Any positive case fails compilation; SwiftAssist
surfaces that compiler failure and refuses to emit a misleading partial
manifest. Direct rule invocation still abstains instead of substituting closure
names, write counts, or mutable-global syntax for proven overlapping access
duration.

Use `--rules` with a comma-separated subset to narrow coverage. The shared
mutable-state classifier binds the diagnostic location to a SwiftSyntax
variable pattern and distinguishes only file scope from static type scope. An
unrecognized location or declaration shape refuses the module's entire capture
rather than guessing from diagnostic text or declaration spelling. The UI
classifier requires the stable actor-isolation primary ID, the stable mutable
declaration note ID, and a declaration path beneath the exact `-sdk` root from
SwiftPM metadata. Same-named project types and framework-shaped paths outside
that SDK do not qualify.

## External capture normalization

SwiftAssist can normalize an already captured compiler invocation. It still
does not run the compiler: the consumer build owns compilation and writes an
argument-vector JSON file plus the complete UTF-8 diagnostic stream.

The compiler must receive all three options below so diagnostic parsing and
identity are stable:

```text
-debug-diagnostic-names -diagnostic-style llvm -locale en
```

An argument artifact is a JSON string array containing the exact invocation
arguments. The generation spec maps stable compiler diagnostic IDs to
registered compiler-provenance rules explicitly:

```json
{
  "schema": 3,
  "format": "strictswift-compiler-evidence-spec",
  "producer": "your-build/1.0",
  "diagnosticMappings": [
    {
      "diagnosticId": "availability_deprecated",
      "ruleId": "deprecated-api"
    }
  ],
  "invocations": [
    {
      "id": "compile-App",
      "moduleName": "App",
      "compilerVersion": "Swift version 6.3",
      "arguments": ".swiftassist/exports/app-arguments.json",
      "diagnostics": ".swiftassist/exports/app-diagnostics.txt",
      "exitStatus": 0,
      "diagnosticsComplete": true,
      "sources": ["Sources/App/App.swift"],
      "coveredRuleIds": ["deprecated-api"]
    }
  ]
}
```

Generate and validate the manifest:

```bash
swiftassist evidence generate-compiler .swiftassist/compiler-evidence-spec.json \
  --project-root . \
  --output .swiftassist/compiler-evidence.json
```

Generation fails if a primary warning/error lacks a stable diagnostic ID, a
covered rule has no explicit mapping, a mapped location is outside its declared
source, required compiler flags are absent, or any path escapes the project
root. Unmapped diagnostic IDs remain compiler output but do not become
SwiftAssist findings. Diagnostic message text never selects a rule.

### Resolved-call exports

Resolved-call artifact schema 3 closes a separate completeness boundary for
`main-actor-blocking` and `critical-section-await`. SwiftAssist produces it
directly from existing SwiftPM build metadata:

```bash
swiftassist evidence export-resolved-calls Sources \
  --project-root . \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --output .swiftassist/exports/app-resolved-calls.json
```

The exporter requires every selected source to have compiler arguments in the
same hash-bound build description. For `main-actor-blocking`, it resolves each
lexical blocking-call lead to an exact known SDK declaration and queries the
effective isolation of its named enclosing declaration. For
`critical-section-await`, SourceKit's whole-file index selects active
conditional-compilation references, then cursor queries resolve known
Foundation locks, indefinite Dispatch semaphore waits, `os_unfair_lock` calls,
and their exact lock instances. A finding is emitted only when the acquisition,
suspension, and direct or deferred release form one provably linear code block.

Closure isolation is evaluated from the effective named declaration through
each enclosing closure. A directly resolved callable with exactly one closure
parameter supplies the compiler type used to distinguish standard
`@MainActor`, actor-inheriting, and nonisolated `@Sendable` closures. Explicit
closure actor attributes are cursor-resolved instead of trusted by spelling.
Compiler-adapted XCTest teardown isolation is accepted only for the exact
`XCTestCase.addTeardownBlock` USR. Multiple closure parameters, closures without
a directly queryable callable context, multiple explicit closure attributes,
and actor spellings that cannot be bound to the standard `MainActor` declaration
remain incomplete.

Missing index or cursor facts, degraded SourceKit state, ambiguous lock control
flow, unsupported awaited expressions or closure contexts, blocking calls in
default arguments, and uncovered sources abort the export. They never become an
empty “complete” result.

An empty `calls` array is therefore meaningful: the schema-3 artifact attests
that the exporter completed both declared rule scans and found no matching
calls. When a build
adapter embeds it in a schema-3 compiler manifest, that invocation additionally
sets `resolvedCallsComplete: true`. Schema 3 binds exact rule coverage, the
selected source list, and the build-metadata fingerprint:

```json
{
  "schema": 3,
  "format": "strictswift-resolved-call-export",
  "provenance": {
    "engine": "swiftassist-sourcekit-cursorinfo",
    "swiftVersion": "6.3.3",
    "buildMetadataSHA256": "0000000000000000000000000000000000000000000000000000000000000000"
  },
  "sources": [
    {
      "path": "Sources/App/App.swift",
      "sha256": "0000000000000000000000000000000000000000000000000000000000000000"
    }
  ],
  "coveredRuleIds": [
    "critical-section-await",
    "main-actor-blocking"
  ],
  "calls": [
    {
      "ruleId": "main-actor-blocking",
      "declarationUSR": "s:10Foundation6ThreadC5sleep8forTimeIntervalySd_tFZ",
      "message": "blocking call from MainActor-isolated code",
      "file": "Sources/App/App.swift",
      "line": 42,
      "column": 9,
      "matchedConstruct": "Thread.sleep(forTimeInterval: 1)",
      "supportingContext": {
        "isMainActorIsolated": "true",
        "knownBlockingAPI": "true"
      }
    }
  ]
}
```

Schema-2 SourceKit artifacts remain directly readable with their original
`main-actor-blocking`-only coverage. Legacy schema-1 resolved-call exports
remain readable by build adapters, including adapters that provide
`critical-section-await` facts. Schema 1 lacks SourceKit provenance and exact
source binding and cannot be consumed directly.

Schema-2 and schema-3 SourceKit exports can be validated and consumed directly without
inventing a compiler invocation or diagnostic stream:

```bash
swiftassist evidence validate .swiftassist/exports/app-resolved-calls.json \
  --kind compiler \
  --project-root . \
  --semantic-build-path /absolute/path/to/swiftpm-build

swiftassist check Sources \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --compiler-evidence .swiftassist/exports/app-resolved-calls.json
```

Direct consumption revalidates the current Swift version, the exact SwiftPM
build-metadata SHA-256, every source path and hash, every call location, and
the fixed SourceKit engine. Schema 2 supplies partial compiler evidence for
`main-actor-blocking` only. Schema 3 supplies partial compiler evidence for the
exact sorted `coveredRuleIds` list and requires stronger lock identity context
for `critical-section-await`. Neither schema satisfies unrelated compiler rules
or promotes the run-level `compiler` capability. Schema-1 exports are not
accepted directly because they lack those authority bindings.

To consume captured diagnostics and a first-party SourceKit export in one run,
merge them into a self-contained bundle:

```bash
swiftassist evidence merge \
  .swiftassist/compiler-diagnostics.json \
  .swiftassist/exports/app-resolved-calls.json \
  --kind compiler \
  --project-root . \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --output .swiftassist/compiler-evidence-bundle.json

swiftassist check Sources \
  --semantic-build-path /absolute/path/to/swiftpm-build \
  --compiler-evidence .swiftassist/compiler-evidence-bundle.json
```

The bundle embeds typed components rather than file references, so the normal
single `compilerEvidence` path and cache fingerprint bind the complete input.
SwiftAssist does not invent an argument hash, diagnostic stream, module, or
compiler invocation for SourceKit evidence. Each component is revalidated in
its original format when the bundle is validated or consumed.

Build adapters may instead reference the artifact from the exact captured
compiler generation invocation that produced the same source set:

```json
{
  "id": "compile-App",
  "moduleName": "App",
  "compilerVersion": "Swift version 6.3",
  "arguments": ".swiftassist/exports/app-arguments.json",
  "diagnostics": ".swiftassist/exports/app-diagnostics.txt",
  "exitStatus": 0,
  "diagnosticsComplete": true,
  "resolvedCalls": ".swiftassist/exports/app-resolved-calls.json",
  "resolvedCallsComplete": true,
  "sources": ["Sources/App/App.swift"],
  "coveredRuleIds": ["main-actor-blocking"]
}
```

The producer validates exact artifact shape, rule coverage, source membership,
one-based locations, declaration identity, and rule-specific supporting facts.
For schema 2 and schema 3 it additionally requires the exported source paths
and hashes to match the generation invocation exactly. Schema 3 also requires
the invocation's resolved-call coverage to be a subset of the artifact's
declared `coveredRuleIds`.
It copies normalized calls into manifest findings and stores the exact artifact
SHA-256 as `resolvedCallsSHA256`. Supplying a path without completeness, or
claiming either resolved-call rule without a complete export, is rejected.

## Fact kinds

- `compiler-diagnostic` requires `diagnosticId` and rejects
  `declarationUSR`.
- `resolved-call` requires `declarationUSR`, rejects `diagnosticId`, and is
  currently accepted only for `main-actor-blocking` and
  `critical-section-await`.

`main-actor-blocking` resolved calls must also provide
`isMainActorIsolated: "true"` and `knownBlockingAPI: "true"`.
`critical-section-await` resolved calls must provide `lockDeclarationUSR` and
`lockScope`. Direct schema-3 facts additionally require
`knownCriticalSectionAPI: "true"` and `lockInstanceUSR`. These facts prove the
lock API, exact storage identity, and bounded lexical scope without asking
SwiftAssist to guess from method spelling.

`api-availability` and `app-extension-api` accept only
`compiler-diagnostic` facts from the effective target or extension build.

Schema-2 manifests and generation specs remain readable for compatibility and
retain their original exact shape. They do not accept the schema-3 resolved-call
export fields. Manifest-only merge accepts schema 2 or schema 3 but rejects
mixed-version inputs instead of implying that legacy evidence acquired schema-3
bindings. Bundles may preserve mixed native manifest schemas because they do
not merge or upgrade those components.

## CI behavior

Validate an adapter output without running analysis:

```bash
swiftassist evidence validate .swiftassist/compiler-evidence.json \
  --kind compiler \
  --project-root .
```

Independently generated target manifests can be combined after validation:

```bash
swiftassist evidence merge .swiftassist/App.json .swiftassist/Widget.json \
  --kind compiler \
  --project-root . \
  --output .swiftassist/compiler-evidence.json
```

Manifest-only merge rejects duplicate invocation IDs, combines coverage
deterministically, and removes exact duplicate findings. When any compiler
input is a direct resolved-call artifact or an existing bundle, merge flattens
the validated inputs into a self-contained bundle. Bundle creation requires
`--semantic-build-path`, rejects duplicate components, and bundle validation
rejects overlapping rule/source coverage.

Use either the configuration key or the CLI override:

```bash
swiftassist ci Sources \
  --compiler-evidence .swiftassist/compiler-evidence.json \
  --require-capabilities compiler \
  --format sarif
```

Compiler-derived findings use the configured rule severity, deterministic
evidence, compiler provenance, and `gateable: true`. Their supporting context
contains the invocation ID, compiler version, module, diagnostic ID or
declaration USR, and component evidence SHA-256. Bundled findings also contain
the enclosing bundle SHA-256.

## Relationship to ownership evidence

This schema supplies the `compiler` capability for diagnostics and selected
resolved-call facts. It does not claim coverage of lowered ownership
conventions, copies, destroys, retains, releases, boxes, closure contexts,
allocation sites, or unsafe-memory operations.

Those facts use the separate schema-1
`swiftassist-compiler-ownership-evidence` contract documented in
[CompilerOwnershipEvidence.md](CompilerOwnershipEvidence.md). The two manifests
have independent producers, validation, completeness, and comparison rules.
Supplying one never makes the other capability available.
