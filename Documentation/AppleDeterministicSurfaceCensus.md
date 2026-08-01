# Apple-platform deterministic surface census

This census defines what SwiftAssist may honestly prove for an Apple-platform
Swift project. It is an admission policy, not a wish list: a rule is gateable
only when its complete evidence source is present and bound to the exact source
and project inputs being analyzed.

## Evidence classes

| Evidence | What it can prove | SwiftAssist behavior |
| --- | --- | --- |
| Swift syntax | Exact written constructs and exact structural metrics | Analyze directly. |
| Swift semantic/index data | The declaration or type a construct resolves to | Analyze only after authoritative resolution; otherwise abstain. |
| Swift compiler diagnostics | Type-system, concurrency, availability, macro, and exclusivity failures from the real build | Consume schema-v2 compiler evidence bound to invocation and source hashes. |
| Apple project evidence | Resolved target membership, build settings, entitlements, Info.plist values, privacy manifests, resource catalogs, and schema-validator results | Consume schema-v2 project evidence bound to target sources and project-input hashes. |
| Runtime/test evidence | Accessibility audits, migration runs, sync behavior, performance, energy, hangs, leaks, and launch behavior | Keep outside static gating until a versioned, reproducible evidence adapter exists. |
| Human/product intent | UI quality, information architecture, conflict policy, data classification, and acceptable performance | Never infer as a deterministic failure. |

`project-evidence` is deliberately separate from the existing
`project-graph` capability. A graph constructed from parsed source imports does
not prove an Xcode target's effective settings, signing capabilities, bundle
metadata, or packaged resources.

## Language and compiler

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Force unwrap, force try, force cast, fatal termination, console output, exact placeholders, unsafe-operation documentation | Deterministic, implemented | Syntax |
| Exact function length, nesting, cyclomatic complexity, optional-chain depth, literal sleep/timeout limits | Deterministic, implemented | Syntax |
| Type errors, exclusivity violations, actor isolation, Sendable diagnostics, data-race diagnostics | Deterministic, implemented through evidence | Compiler |
| Deprecated API use | Deterministic, implemented through evidence | Compiler diagnostic or resolved declaration |
| API unavailable for the effective deployment target | Deterministic expansion | Compiler diagnostic from the target build |
| API unavailable to app extensions | Deterministic expansion | Compiler diagnostic from the extension build |
| Macro-expansion failures for SwiftData, Observation, App Intents, widgets, or other Apple frameworks | Compiler-owned; ingest only normalized diagnostics that add stable value | Compiler |
| Same-spelled user APIs | Must remain clean | Semantic/compiler declaration identity |
| Style, naming, preferred language idioms | Advisory or formatter-owned | Never gate from preference alone |

## Build graph and target configuration

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Configured module/layer/import boundaries and dependency cycles | Deterministic, implemented | Syntax plus project graph and explicit policy |
| Source membership in an intended target | Deterministic expansion | Complete resolved target membership plus explicit policy |
| Swift language version, strict-concurrency mode, deployment target, optimization mode, library evolution, testability, or warning policy | Deterministic only against explicit project policy | Resolved per-target/per-configuration build settings |
| Package product and target dependency consistency | Deterministic expansion | Resolved SwiftPM/Xcode graph |
| Signing identity, provisioning profile, and portal state | Not a source rule | Codesign/provisioning validation evidence from the archive pipeline |
| Build duration, compiler throughput, binary size | Measured gate only | Reproducible benchmark/build artifact; never syntax inference |

## Capabilities, entitlements, and bundle metadata

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Resolved API use requires an absent entitlement or capability | Deterministic expansion | Resolved declaration plus complete target entitlements/capabilities |
| CloudKit/iCloud use without matching iCloud services and container identifiers | Deterministic expansion | Target entitlements and resolved configuration |
| CloudKit sync target lacks the configured remote-notification background mode | Deterministic expansion | Complete Info.plist/background modes and sync configuration |
| App Group use refers to a group absent from the target entitlement | Deterministic expansion | Resolved group identifier and target entitlement |
| Related app/extension targets disagree on an explicitly shared App Group or iCloud container | Deterministic expansion | Complete multi-target evidence and explicit sharing policy |
| URL schemes, document types, background modes, extension attributes, and required Info.plist keys | Deterministic expansion when exact requirement is declared | Complete effective Info.plist plus target/product type |
| Whether the app should request a capability | Product decision | Never inferred from framework import alone |

## Privacy and security metadata

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Protected-resource API use without the exact required purpose key | Deterministic expansion | Resolved API identity, complete effective Info.plist, SDK-versioned mapping |
| Required-reason API use missing from a privacy manifest | Deterministic expansion | Authoritative privacy validation or resolved API identity plus complete manifest and SDK-versioned mapping |
| Malformed or unbundled privacy manifest | Deterministic expansion | Build/resource validation evidence |
| Empty purpose strings | Deterministic project policy when configured | Effective Info.plist and explicit non-empty policy |
| Secret-like literals, sensitive logging, SQL interpolation | Advisory, implemented | Syntax pattern without provable data flow |
| Whether logged data is actually personal or sensitive | Data-flow/product decision | Advisory unless a future taint engine proves it |

## SwiftData, Core Data, CloudKit, and iCloud

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Compiler/macro-rejected SwiftData model | Compiler-owned | Compiler diagnostics |
| SwiftData/Core Data CloudKit schema rejected by an authoritative schema validator | Deterministic expansion | Versioned validator result and schema/input hashes |
| Synced target is missing iCloud containers, services, remote notifications, or shared-container alignment | Deterministic expansion | Complete project evidence |
| A known configuration selects a CloudKit public database for CKSyncEngine | Deterministic only with resolved configuration facts | Semantic call/configuration resolution or producer validation |
| Literal CKSyncEngine batch larger than a documented hard limit | Potential deterministic metric after current SDK verification | Semantic identity and exact literal value |
| Sync-engine state is not durably persisted | Advisory | Whole-program/lifecycle intent is not proven by absence of a call |
| Conflict resolution, account switching, migration ownership, and rollback behavior | Advisory/test-plan requirement | Product and operational behavior |
| SwiftData model objects cross actors unsafely | Compiler-owned where diagnosed; otherwise advisory | Compiler/type data |
| Query/index/fetch performance | Advisory until measured | Instruments/store metrics |
| CloudKit production schema compatibility and promotion | Release-process gate | CloudKit environment/export evidence, not source syntax |

## SwiftUI, UIKit, AppKit, and accessibility

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Main-actor UI isolation violations | Deterministic, implemented through evidence | Compiler |
| Unavailable framework API for target or extension | Deterministic expansion | Compiler |
| SwiftUI body structural complexity | Advisory, implemented | Syntax metric |
| Side effects, expensive work, or unstable identity in `body` | Advisory unless an exact resolved forbidden-call policy is configured | Semantic identity plus explicit policy |
| Missing accessibility label, value, trait, action, focus order, contrast, or touch target | Runtime/UI audit, not deterministic syntax | Accessibility audit on rendered UI |
| Literal custom control with no obvious semantics | Advisory only | Syntax cannot prove inherited or composed semantics are absent |
| Dynamic Type clipping, localization expansion, VoiceOver order, reduced motion, and keyboard navigation | Runtime/test evidence | UI tests, Accessibility Inspector, snapshots, or audits |
| HIG preference, layout quality, navigation choice, and Liquid Glass adoption | Human design review | Never a CI failure from static analysis |

## Localization, resources, and assets

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Invalid string-catalog format, format-argument mismatch, missing compiled resource, asset-catalog failure, or invalid app-icon set | Deterministic expansion | String-catalog/compiler/actool/build diagnostics |
| Required resource absent from an explicitly declared target contract | Deterministic expansion | Complete target resource membership and explicit policy |
| User-visible string should be localized | Advisory | Literal presence does not prove user visibility or intent |
| Translation quality, truncation, plural correctness in context, and RTL layout quality | Runtime/human review | Localization and UI testing |

## Widgets, App Intents, extensions, and system experiences

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Extension-safe API violations | Deterministic expansion | Compiler diagnostic from extension target |
| Missing extension metadata or entitlement required by its declared product type | Deterministic expansion | Product type, effective Info.plist, entitlements |
| Widget/App Intent metadata extraction or macro validation failure | Compiler/build-tool owned | Authoritative diagnostic |
| Cross-target shared-container mismatch | Deterministic expansion | Complete multi-target project evidence |
| Timeline usefulness, relevance, refresh quality, intent discoverability, donation strategy, and system-surface design | Advisory/product review | Not statically provable |

## Tests, diagnostics, and performance

| Surface | Disposition | Evidence required |
| --- | --- | --- |
| Literal sleeps/timeouts over configured limits | Deterministic, implemented | Syntax |
| Assertions, isolation, randomness, timing, network, and nondeterminism risks | Advisory, implemented | Syntax patterns |
| Test pass/fail, crash, sanitizer issue, Thread Performance Checker issue, or runtime warning | External deterministic result when normalized by a future test-evidence schema | Exact test/build artifact |
| Accessibility audit failure | External deterministic result when reproducible | Test device/runtime plus audit metadata |
| CPU, memory, ARC, allocation, copy-on-write, responsiveness, energy, launch, and binary-size regression | Measurement gate only | Recorded baseline and statistically valid measurement |
| Static performance smells | Advisory, implemented | Syntax/semantic review lead |

## Initial implementation tranche

The first Apple expansion adds two authoritative channels without claiming that
syntax can replace Xcode:

1. Compiler-backed `api-availability` and `app-extension-api` rules.
2. Project-evidence-backed contracts for target capabilities, privacy metadata,
   bundled resources, build configuration, and persistence/sync configuration.

All new rules abstain unless their exact sources and project inputs are covered
by a validated schema-v2 evidence manifest. Project evidence is never generated
by invoking or inspecting Northstar. A producer can run alongside an authorized
consumer project's normal build, or tests can use neutral fixtures inside this
repository.

## Producer status and later adapters

SwiftAssist now implements the evidence-normalization half of the first two
producer families:

- exported Xcode/build settings, effective plists, privacy declarations,
  resource membership, and persistence facts to project evidence;
- captured LLVM-style compiler diagnostics with stable diagnostic IDs to
  compiler evidence;
- deterministic validation and merge for independently exported targets or
  invocations.

SwiftAssist intentionally does not acquire these exports by launching Xcode,
SwiftPM, the compiler, signing tools, or an Apple service. Consumer CI owns the
authorized build and feeds its outputs to the producer.

The remaining deterministic surface requires additional authoritative exports
and adapters, not more lexical rules:

- privacy, asset-catalog, string-catalog, App Intent, and widget validation;
- SwiftData/Core Data/CloudKit schema-validation evidence;
- archive signing/provisioning evidence;
- test, sanitizer, accessibility-audit, and measured-performance evidence.

Until those producers attest complete coverage, SwiftAssist reports the
corresponding rules under `skippedRules` and does not gate.
