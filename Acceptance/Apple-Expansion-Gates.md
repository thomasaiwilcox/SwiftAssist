# Apple deterministic-surface expansion gates

Local verification date: 2026-07-22  
Recorded machine: Apple M4 Pro, arm64, macOS 26.5.2  
Active Apple toolchain: Xcode 26.6, Apple Swift 6.3.3

This gate records the first implementation tranche from the Apple
deterministic-surface census. It extends, rather than replaces, the pinned
Northstar stabilization acceptance in [Release-Gates.md](Release-Gates.md).

## Implemented contracts

| Contract | Result |
| --- | --- |
| Registry | Schema 2, 70 unique rules: 35 deterministic and 35 advisory |
| Compiler expansion | `api-availability` and `app-extension-api`; both require source-hash-bound compiler evidence |
| Project expansion | Five opt-in deterministic contracts for target capabilities, privacy metadata, resources, build configuration, and persistence/sync configuration |
| Project trust boundary | Source, project-input, and canonical target-facts SHA-256 validation; complete extraction and all-target shared-source coverage required |
| Explicit project policy | Exact build-setting, entitlement, Info.plist, container, App Group, background-mode, privacy, resource, and persistence checks |
| Project evidence producer | Converts exported settings JSON, effective plists, privacy declarations, resource membership, and persistence facts into hash-bound evidence; refuses incomplete fact-family coverage |
| Compiler evidence producer | Normalizes complete LLVM-style diagnostic streams only through explicit stable diagnostic-ID mappings; raw arguments, diagnostics, and every source are SHA-256 bound |
| Evidence composition | Validated per-target/per-invocation manifests merge deterministically; duplicate identities are rejected and exact duplicate findings are removed |
| Path confinement | Generation and loading reject normalized paths that escape the declared project root through symbolic links |
| Capability integrity | `project-evidence` cannot be promoted by callers; incomplete evidence abstains or fails a required-capability gate |
| Automatic fixes | Zero automatic rules; all Apple contracts are report-only |

The [deterministic-surface census](../Documentation/AppleDeterministicSurfaceCensus.md)
assigns each remaining Apple concern to syntax, compiler, project, runtime,
measurement, or human evidence. Runtime behavior and design preferences are not
misrepresented as static deterministic findings.

## Verification passed

| Gate | Result |
| --- | --- |
| Full unit and integration suite | 887 tests, 0 failures |
| Evidence-focused suite | 42 tests, 0 failures across compiler, project, producer, capability, hash, location, shared-target, shadowed-name, option-precedence, incomplete-input, resource-path, and path-confinement cases |
| File-backed end-to-end analysis | Generated compiler and project manifests admitted their capabilities and each emitted exactly one deterministic, gateable neutral-fixture finding |
| Compiler evidence generation and validator | Generated from neutral captured artifacts, then analyzed end to end; manifest SHA-256 `d387782480014fa3365b768bb368383bc99b5ab9ea8b4c315ffecb03b19757f5` |
| Project evidence generation and validator | Generated from neutral exported build settings, then analyzed end to end; manifest SHA-256 `922ae828e17bf6deb9e9718d2945fa876ea34ef49b1ad28d7e7115abfe93d9a8` |
| Registry documentation | 70-rule Markdown regenerated from the executable and matched byte-for-byte on a second generation |
| Static consistency | `git diff --check`, CI YAML parsing, checked-in configuration parsing, generated registry documentation, and documentation-link validation passed |
| Profile path scope | Trailing-slash directory scopes such as `Sources/` now include only that subtree; regression and end-to-end tests pass |
| SourceKit integration | macOS now prefers `sourcekitdInProc`; the cursor-info test and full suite pass without the Xcode 26 client-service abort |

## Performance passed

The optimized executable ran at reduced process priority against disposable
synthetic fixtures only.

| Workload | Limit | Result | Peak RSS | Decision |
| --- | ---: | ---: | ---: | --- |
| Synthetic 100,000-line cold syntax analysis | 8.0 s / 750 MiB | 0.98 s | 376,635,392 bytes | Pass |
| One-file incremental analysis in a 100,000-line project | 5.0 s | 0.76 s | 193,691,648 bytes | Pass |

## Northstar isolation

No StrictSwift command, compiler, package manager, indexer, formatter, evidence
producer, benchmark, or acceptance job was run against
`/Users/thomas/Projects/TaskMan`. Before each resource-intensive StrictSwift
build, suite, and benchmark, a read-only process-table guard confirmed there
was no active Northstar compiler or index workload. The prior pinned snapshot
acceptance remains the applicable Northstar result; this expansion did not
inspect or copy the active working tree.

## Boundary after this gate

StrictSwift now generates, merges, and validates Apple compiler and project
evidence from artifacts supplied by an authorized consumer build. It
deliberately does not invoke Xcode, package resolution, signing, CloudKit, UI
automation, or Instruments to acquire those artifacts. Build-system acquisition
and runtime/measurement adapters remain separate integration work and must
preserve the same hash-bound coverage contract.
