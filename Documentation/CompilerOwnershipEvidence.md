# Compiler Ownership Evidence

Compiler ownership evidence is a strict sibling of diagnostic compiler
evidence. Diagnostic evidence records compiler diagnostics and selected
resolved calls; ownership evidence records normalized ownership, lifetime, ARC,
copy, and allocation sites for an exact compiler build.

The producer may inspect SIL or another compiler-family artifact, but raw IR is
not SwiftAssist's public contract. SwiftAssist ingests only a bounded,
versioned normalized artifact and retains the raw artifact's SHA-256 for audit.

## Public format

```text
schema: 1
format: swiftassist-compiler-ownership-evidence
```

Each invocation binds:

- invocation ID, module, compiler version, and toolchain identity;
- target triple, optimization mode, and whole-module mode;
- SHA-256 of the complete argument-vector artifact;
- exact source paths and source hashes;
- imported-module identities where supplied;
- SHA-256 of the normalized ownership artifact;
- producer and normalization versions;
- completed and fact-completeness status.

Coverage names every included compiler function and its available fact kinds.
Facts then bind an invocation, function identity, fact kind, stable SHA-256 site
identity, optional declaration USR, optional source location, inlining or
specialization context, and bounded supporting context.

Supported normalized fact kinds are:

```text
function-ownership-convention
copy-operation
destroy-operation
retain-operation
release-operation
borrow-scope
consume-transfer
heap-object-allocation-site
stack-allocation-site
box-allocation-site
closure-context-allocation-site
existential-box-site
uniqueness-check-site
buffer-materialisation-site
unsafe-memory-operation
```

## Producer inputs

The first-party producer does not run the Swift compiler. It consumes two
explicit artifacts per invocation:

1. the exact compiler argument-vector artifact; and
2. a compiler-family adapter's strict normalized ownership artifact.

A generation spec has this shape:

```json
{
  "schema": 1,
  "format": "swiftassist-compiler-ownership-evidence-spec",
  "producer": "swiftassist-swift-ownership-adapter/0.1",
  "invocations": [
    {
      "id": "compile-Domain-release-arm64",
      "moduleName": "Domain",
      "compilerVersion": "exact compiler version",
      "toolchainIdentity": "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
      "targetTriple": "arm64-apple-macosx15.0",
      "optimisationMode": "O",
      "wholeModule": true,
      "argumentsArtifact": ".swiftassist/exports/domain-arguments.json",
      "ownershipArtifact": ".swiftassist/exports/domain-ownership.json",
      "producerVersion": "0.1",
      "normalisationVersion": "1",
      "completed": true,
      "factsComplete": true,
      "sources": [
        "Sources/Domain/TaskAvailabilityEvaluator.swift"
      ],
      "importedModuleIdentities": {}
    }
  ]
}
```

The normalized artifact contains no source text or raw IR:

```json
{
  "schema": 1,
  "format": "swiftassist-compiler-ownership-normalized-artifact",
  "invocationId": "compile-Domain-release-arm64",
  "functions": [
    {
      "identity": "Domain.TaskAvailabilityEvaluator.evaluate",
      "declarationUSR": "s:example",
      "factKinds": [
        "copy-operation",
        "heap-object-allocation-site"
      ]
    }
  ],
  "facts": [
    {
      "invocationId": "compile-Domain-release-arm64",
      "functionIdentity": "Domain.TaskAvailabilityEvaluator.evaluate",
      "declarationUSR": "s:example",
      "factKind": "heap-object-allocation-site",
      "siteIdentity": "sha256:abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789",
      "file": "Sources/Domain/TaskAvailabilityEvaluator.swift",
      "line": 44,
      "column": 17,
      "supportingContext": {}
    }
  ]
}
```

The hashes above illustrate shape only. A real producer must bind the exact
captured bytes and current source.

## Generate, validate, and merge

```bash
swiftassist evidence generate-compiler-ownership \
  .swiftassist/compiler-ownership-spec.json \
  --project-root . \
  --output .swiftassist/compiler-ownership.json

swiftassist evidence validate .swiftassist/compiler-ownership.json \
  --kind compiler-ownership \
  --project-root .

swiftassist evidence merge \
  .swiftassist/App-ownership.json \
  .swiftassist/Widget-ownership.json \
  --kind compiler-ownership \
  --project-root . \
  --output .swiftassist/compiler-ownership.json
```

Generation and validation reject:

- unknown JSON keys or unsupported schemas;
- duplicate invocation, function, or normalized site identities;
- absolute, escaping, stale, missing, or non-normalized source paths;
- malformed or non-lowercase SHA-256 identities;
- facts outside their invocation source or function coverage;
- mapped facts without positive line and column values;
- declaration USRs that disagree with function coverage;
- an incomplete invocation that claims complete facts;
- oversized manifests, strings, collections, or supporting context.

Merging validates every input first, requires compatible producer contracts,
rejects duplicate invocation IDs, and orders invocations, coverage, and facts
deterministically. Runtime-memory evidence cannot be merged because each
manifest represents one scenario execution contract.

A valid manifest may deliberately declare an incomplete invocation or partial
facts. Its `compiler-ownership` capability is then degraded and the limitation
survives inspection and review; validity is not the same as complete coverage.

## Inspection

```bash
swiftassist inspect memory TaskAvailabilityEvaluator \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json \
  --format agent

swiftassist inspect copies TaskAvailabilityEvaluator \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json

swiftassist inspect allocation TaskAvailabilityEvaluator \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json

swiftassist inspect unsafe-boundaries \
  --compiler-ownership-evidence .swiftassist/compiler-ownership.json
```

`copies` selects copy and destroy facts. `allocation` selects heap, stack, box,
closure-context, existential-box, uniqueness-check, and buffer-materialization
facts. Unsafe-boundary inspection selects compiler-observed unsafe operations
and can compare them with `.swiftassist/memory.yml`.

## Comparison contract

Compiler ownership manifests are comparable only when their invocation scopes
match and every invocation has the same:

- ID and module;
- compiler version and toolchain identity;
- target triple;
- optimization and whole-module mode;
- argument-vector SHA-256;
- producer and normalization version;
- source-path scope;
- imported-module identities.

The source contents and normalized artifact are expected to differ between
baseline and candidate; those are the subject of the comparison. Site deltas
are computed from invocation, function, and stable site identity. A mismatch
returns `unassessable` with either
`compiler-ownership-invocation-scope-mismatch` or
`compiler-ownership-toolchain-or-build-mismatch`.

Counts may be used as a policy gate only for an explicitly protected function
scope and a matched build pair. Compiler sites are exact facts for the recorded
build, not runtime execution counts. A lower site count does not establish
lower peak memory, faster execution, or improved user experience.

## Relationship to diagnostic compiler evidence

Use [CompilerEvidence.md](CompilerEvidence.md) for compiler diagnostics,
resolved-call proof, and the `compiler` analysis capability. Use this schema for
the separate `compiler-ownership` capability. Supplying either manifest never
implies that the other capability is present.
