# Northstar acceptance adjudication

Pinned commit: `45ae33b505b70fc680b952894182923542aac763`

The acceptance script exports only that commit to a disposable directory outside both repositories. It must never run StrictSwift, SwiftPM, Xcode, SourceKit indexing, formatting, or cache creation against `/Users/thomas/Projects/TaskMan`.

## Deterministic findings

The final 2026-07-21 guarded run completed its deterministic pass in
`12.713890075683594` seconds. The report contained 515 unique deterministic,
gateable warnings and no errors. Its canonical portable finding manifest
(`id|rule|relative-location|line|column|message`, sorted by ID) has SHA-256:

`8a3c5271d2a3f21297f3644e852709c8a9090934f573d48d6f02e83150729ef8`

| Rule | Findings reviewed | Decision | Evidence review | False positives |
| --- | ---: | --- | --- | ---: |
| `cyclomatic-complexity` | 162 | Confirmed configured-policy findings | Every finding carried an AST callable construct plus integer `complexity > maximum` (`10`). | 0 |
| `function-length` | 327 | Confirmed configured-policy findings | Every finding carried an AST callable construct plus integer physical `lineCount > maximum` (`50`). | 0 |
| `force-unwrap` | 13 | Confirmed explicit-syntax findings | Every location resolved to a `ForceUnwrapExprSyntax`; the exact expression followed by `!` exists in the archived source. | 0 |
| `unsafe-documentation` | 13 | Confirmed explicit-policy findings | The same 13 unsafe constructs had no exact `// SAFETY:` explanation on the immediately preceding physical line. | 0 |

The adjudication check also proved that all 515 IDs were unique, every
location existed below the archived `Sources/` directory, and every reported
line was in range. The force-unwrap and unsafe-documentation overlap is
intentional: one enforces the operation policy and the other enforces the
independently configured documentation policy.

No false deterministic finding was found, so no neutral regression fixture was
required from this run. Multiline findings carry their exact AST construct, and
a contract test covers that provenance field. The deterministic report and all
five advisory-family reports are signed, current-binary artifacts in the
preserved disposable snapshot.

## Capability abstentions

| Rule | Required capability | Provider status | Release decision |
| --- | --- | --- | --- |
| `actor-isolation` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `critical-section-await` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `data-race` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `deprecated-api` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `exclusive-access` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `global-state` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `main-actor-blocking` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `main-thread-ui` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `mutable-static` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |
| `non-sendable-capture` | compiler | Schema-v2 provider implemented; no compiler manifest is generated for the syntax-only archive | Correctly abstained in Northstar snapshot acceptance |

The provider rejects raw/partial logs, stale source hashes, incomplete
invocations, unknown schema keys, and manufactured compiler capabilities. It
routes only covered rules through compiler evidence and bypasses their lexical
implementations. Northstar remains an intentional syntax/project-graph
acceptance run: compiling or indexing the product solely for StrictSwift
acceptance would violate the quarantine. A clean syntax-only report is not
evidence that these rules passed.

## Project policy coverage

The acceptance configuration maps all 33 SwiftPM source-module directories for
deterministic cycle detection. Layer directions, forbidden imports, Foundation
restrictions, and forbidden module edges remain abstained until Northstar's
owners specify those product policies; StrictSwift does not infer them.

## Advisory sampling

Advisory precision below means that the finding identifies the syntax or
project-graph condition claimed by its message. It is not a claim that a
performance, ownership, architectural, security, or testing defect exists.
Advice remains non-gating and requires product-specific review or measurement.

### Concurrency

All 43 current leads were reviewed.

| Rule | Current leads | Reviewed | False leads removed | Pattern precision |
| --- | ---: | ---: | ---: | ---: |
| `actor-reentrancy-issue` | 0 | 0 | 1 guard-exit mutation that could not reach the later suspension | N/A |
| `fire-and-forget-task` | 15 | 15 | 4 tasks assigned to stored properties | 100% |
| `task-detached` | 0 | 0 | 0 | N/A |
| `unowned-async` | 0 | 0 | 0 | N/A |
| `unowned-capture` | 0 | 0 | 0 | N/A |
| `unstructured-task` | 24 | 24 | 0 | 100% |
| `weak-self-capture` | 4 | 4 | 2 synchronous `NSLock.withLock` closures | 100% |

The surviving findings are 15 bare task expressions, 24 unstructured task
creations, and four strong captures in contexts classified as escaping. The
removed shapes have neutral fixtures for stored tasks, guard-exit control flow,
and known synchronous lock closures.

### Architecture and ownership

All 15 current leads were reviewed.

| Rule | Current leads | Reviewed | False leads removed | Pattern precision |
| --- | ---: | ---: | ---: | ---: |
| `combine-retain-cycle` | 0 | 0 | 0 | N/A |
| `coupling-metrics` | 0 | 0 | 0 | N/A |
| `dead-code` | 5 | 5 | 9,110 unsupported candidates | 100% |
| `escaping-reference` | 1 | 1 | 19 value-copy, nested-closure, or non-cyclic capture leads | 100% |
| `god-class` | 9 | 9 | 0 | 100% exact metrics |
| `weak-delegate` | 0 | 0 | 0 | N/A |

The five dead-symbol candidates have no statically resolved reference in the
archived graph: two private focus helpers, two private test helpers, and one
private test property. They remain advisory because reflection, external
entry points, and generated use cannot be disproved by syntax alone. The one
escaping-reference lead is a `Swift.Task` closure that captures actor `self`;
its corrected message claims only possible lifetime extension, not a retain
cycle. Neutral fixtures cover local functions, Swift Testing helpers, projected
properties, private types reached through static members, value-type/key-path
`self`, nested closures, and copied unsafe bytes.

### Performance

A stratified 31-lead sample was reviewed across every non-empty rule. The
reported condition matched all 31 samples; no performance benefit is inferred.

| Rule | Current leads | Sampled | False leads removed | Sample pattern precision |
| --- | ---: | ---: | ---: | ---: |
| `arc-churn` | 3 | 3 | 0 | 100% |
| `container-in-loop` | 117 | 8 | 114 empty-default or one-time iterator constructions | 100% |
| `copy-on-write` | 17 | 5 | 36 types without a concentrated mutable COW surface | 100% |
| `hot-path-validation` | 0 | 0 | 0 | N/A |
| `large-value-type` | 49 | 5 | 381 overestimated layouts below the revised threshold | 100% |
| `protocol-existential` | 446 | 5 | 0 | 100% |
| `regex-compilation-in-loop` | 0 | 0 | 0 | N/A |
| `repeated-allocation` | 107 | 5 | 0 | 100% |
| `string-concatenation-loop` | 0 | 0 | 0 | N/A |

ARC findings now point at the loop keyword and describe measured syntax as
potential traffic rather than proven retains. Collection advice excludes empty
standard-library containers and `for` sequences evaluated only once. COW and
large-value advice explicitly requires measurement before redesign.

### Security and error handling

A stratified 26-lead sample was reviewed across every non-empty rule. The
reported condition matched all 26 samples.

| Rule | Current leads | Sampled | False leads removed | Sample pattern precision |
| --- | ---: | ---: | ---: | ---: |
| `concealed-error` | 7 | 7 | 131 catches with substantive handling or disjoint swallowed-error ownership | 100% |
| `dynamic-cast` | 149 | 8 | 0 | 100% |
| `hardcoded-secrets` | 3 | 3 | 630 uncontextual entropy/base64 and structured UUID strings | 100% |
| `resource-leak` | 0 | 0 | 0 | N/A |
| `sensitive-logging` | 0 | 0 | 0 | N/A |
| `sql-injection-pattern` | 0 | 0 | 19 interpolated product prose or unrelated call names | N/A |
| `swallowed-error` | 0 | 0 | 3 typed or documented catches | N/A |
| `try-optional-usage` | 56 | 8 | 0 | 100% |

The three surviving secret leads are variables literally named `secret` with
hardcoded values in tests. Vendor-token matching now has lexical boundaries,
and SQL advice requires a statement-shaped query rather than the substring
`raw` or ordinary interpolated prose. Concealed and swallowed error rules have
disjoint ownership.

### Testing and SwiftUI

A stratified 22-lead sample was reviewed across every non-empty rule. The
reported condition matched all 22 samples.

| Rule | Current leads | Sampled | False leads removed | Sample pattern precision |
| --- | ---: | ---: | ---: | ---: |
| `assertion-coverage` | 1 | 1 | 0 | 100% |
| `deterministic-code` | 266 | 8 | 9 production files whose names merely contained test-like substrings | 100% |
| `flaky-test-pattern` | 1 | 1 | 507 duplicate random/UUID and user-defined `request` leads | 100% |
| `swiftui-view-body-complexity` | 4 | 4 | 0 | 100% exact metric |
| `test-isolation` | 73 | 8 | 1 production file with a test-like substring | 100% |

The one flaky-test lead is an explicit `Task.yield()`. Random, UUID, and clock
nondeterminism is owned by `deterministic-code`; arbitrary user-defined
`request(...)` builders are not called network I/O. Test-source classification
uses path components and filename suffixes rather than substring matches.

### Structural report checks

Across the five family reports there are 1,357 advisory findings and 1,357
unique stable IDs. Every finding is non-gateable and non-error, every location
is inside the disposable snapshot and in range, and no exact diagnostic group
is duplicated. Two distinct `god-class` metrics intentionally share the
`WorkspaceModel` declaration location.

Every distinct false-positive shape found during adjudication has a minimized
neutral regression fixture. The harness signs each report with the pinned
commit, analyzer binary, family configuration, and verifier hashes. It can
resume from the preserved snapshot, checkpoints architecture per rule, rejects
unsigned or zero-byte reports, runs at reduced priority, and stops within the
one-second guard interval if Northstar work begins.
