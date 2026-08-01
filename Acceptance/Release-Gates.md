# StrictSwift v2 beta release gates

> This document records the 63-rule stabilization release. The subsequent
> 70-rule Apple contract expansion and its 870-test verification are recorded
> in [Apple-Expansion-Gates.md](Apple-Expansion-Gates.md).

Local verification date: 2026-07-21  
Recorded machine: Apple M4 Pro, arm64, macOS 26.5.2  
Active Apple toolchain: Xcode 26.6, Apple Swift 6.3.3

## Local gates passed

| Gate | Result |
| --- | --- |
| Unit and integration tests | 855 tests, 0 failures |
| Focused advisory regressions | 63 tests, 0 failures before the final full suite |
| Registry | Schema 2, 63 unique registered rules, duplicate IDs/types rejected by tests |
| Migration inventory | 74 previous IDs mapped as retained/renamed, consolidated, or retired |
| Automatic fixes | Empty automatic allowlist; equivalent-only admission and idempotence contracts tested |
| Generated documentation | Executable Markdown output matches `Documentation/RuleReference.generated.md` byte-for-byte |
| Static repository checks | `git diff --check`, shell syntax, Ruby syntax, YAML parsing, and package-manifest validation passed |
| CLI/report contracts | JSON, agent, SARIF, Xcode, cache, baseline, and capability-abstention schema-v2 tests passed |
| SwiftPM plugin consumer | Cold build executed analysis and produced report/stamp outputs; settled unchanged build completed in 0.11 s without rerunning analysis |
| Xcode plugin consumer | Package-scheme build succeeded with external DerivedData; unchanged rebuild did not execute the sandboxed StrictSwift command |
| Native macOS archive | Extracted smoke test reported `2.0.0-beta.1`, registry schema 2, 63 rules, and zero automatic rules |

## Performance gates

All measurements used the optimized release executable and the recorded Apple Silicon host.

| Workload | Limit | Result | Peak RSS | Decision |
| --- | ---: | ---: | ---: | --- |
| Synthetic 100,000-line cold syntax analysis | 8.0 s / 750 MiB | 1.42 s | 238,649,344 bytes | Pass |
| One-file incremental analysis in a 100,000-line project | 5.0 s | 0.50 s | 190,660,608 bytes | Pass |
| Pinned 311,000-line Northstar deterministic snapshot | 30.0 s | 12.713890075683594 s | Not recorded by this harness | Pass |

## Northstar acceptance

The guarded run used only the disposable archive of commit
`45ae33b505b70fc680b952894182923542aac763` at
`/private/tmp/strictswift-northstar.tIluVG`.

- 515 deterministic findings were reviewed; the canonical manifest hash is
  `8a3c5271d2a3f21297f3644e852709c8a9090934f573d48d6f02e83150729ef8`.
- False gateable findings: 0.
- Advisory reports: 1,357 findings, 1,357 unique IDs, no exact duplicate
  diagnostic groups, and no gateable/error advisory finding.
- Final advisory family counts: concurrency 43, architecture/ownership 15,
  performance 739, security/error handling 215, testing/SwiftUI 345.
- Sampling and false-positive-shape adjudication are recorded in
  [Northstar-Adjudication.md](Northstar-Adjudication.md).

The live `/Users/thomas/Projects/TaskMan` tree was never analyzed, built,
indexed, formatted, resolved, cached into, or used as an output location. The
acceptance harness performs only the pinned read-only Git object/archive access
needed to materialize a new snapshot, polls the process table, runs at reduced
priority, and defers on Northstar compiler/index activity.

## Distribution artifact

Local macOS smoke archive:

`/Users/thomas/Library/Caches/strictswift-v2-dist-final/strictswift-v2-beta-macos-arm64.tar.gz`

SHA-256:

`ee394a12f0fbc254c11012eed6ff3f08b61147e3f09cd4b14df6ecc7071c5f5b`

## CI-only cross-platform gates

The repository CI is the authoritative environment for combinations not
installed on this host. It requires:

- Swift 6.0 builds/tests on macOS and Linux;
- the active Apple Swift 6.3 toolchain build/test lane;
- native Linux and macOS release archives with extracted smoke tests;
- a macOS artifact URL for Homebrew;
- plugin incrementality assertions, documentation regeneration, coverage,
  CLI gating fixtures, and Apple Silicon performance gates.

These workflow definitions have passed local YAML and shell validation. They
must pass in GitHub Actions before a tag is published; local verification does
not impersonate unavailable Linux or Swift 6.0 runners.
