# Compiler evidence schema v2

SwiftAssist does not invoke a project compiler during ordinary syntax analysis.
Compiler-aware CI supplies a separate JSON manifest produced alongside the
project's authoritative Swift or Xcode build. This keeps local/plugin analysis
fast while preventing lexical guesses from becoming deterministic findings.

## Trust boundary

SwiftAssist accepts compiler evidence only when all of these conditions hold:

- `schema` is exactly `2` and `format` is `strictswift-compiler-evidence`;
- every invocation has a unique ID, compiler version, module name, SHA-256 of
  its exact argument-vector artifact, SHA-256 of its complete raw diagnostic
  stream, valid exit status, and `diagnosticsComplete: true`;
- every invocation source is a normalized project-relative path with the
  SHA-256 of its exact UTF-8 bytes;
- coverage names registered compiler-provenance rule IDs and completed
  invocation IDs;
- every finding belongs to its rule's declared invocation coverage and has an
  in-range, one-based source location;
- compiler diagnostics include a diagnostic ID; resolved-call facts include a
  compiler declaration USR and the rule-specific supporting facts;
- no unknown keys are present.

If any source hash is stale, the entire manifest is rejected. If coverage is
partial, covered rules may report findings but the run-level `compiler`
capability remains unavailable. `--require-capabilities compiler` therefore
fails unless every enabled compiler family and analyzed source is covered.

## Format

```json
{
  "schema": 2,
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

## Built-in producer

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
  "schema": 2,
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

## Fact kinds

- `compiler-diagnostic` requires `diagnosticId` and rejects
  `declarationUSR`.
- `resolved-call` requires `declarationUSR`, rejects `diagnosticId`, and is
  currently accepted only for `main-actor-blocking` and
  `critical-section-await`.

`main-actor-blocking` resolved calls must also provide
`isMainActorIsolated: "true"` and `knownBlockingAPI: "true"`.
`critical-section-await` resolved calls must provide `lockDeclarationUSR` and
`lockScope`. These facts allow the producer to prove declaration identity and
context without asking SwiftAssist to guess from a method spelling.

`api-availability` and `app-extension-api` accept only
`compiler-diagnostic` facts from the effective target or extension build.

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

Merge rejects duplicate invocation IDs, combines coverage deterministically,
and removes exact duplicate findings.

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
declaration USR, and evidence-manifest SHA-256.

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
