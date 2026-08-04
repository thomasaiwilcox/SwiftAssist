# Runtime Memory Evidence

Runtime memory evidence records observations from an external benchmark, app
test plan, profiler export, signposted integration scenario, leak
investigation, or application metric producer. SwiftAssist validates, compares,
and binds those observations; it does not silently become a profiler.

## Public format

```text
schema: 1
format: swiftassist-runtime-memory-evidence
```

A manifest represents one scenario contract. Its identity includes scenario
ID and version, fixture, source snapshot, build artifact, configuration, OS,
architecture, device class, launch and cache state, warm-up count, measured
iteration count, producer, and producer version.

Metrics retain every finite non-negative sample, unit, optional signpost
interval, and a producer-computed summary. SwiftAssist recomputes the summary
and rejects disagreement. Supported statistics are `median`, `mean`,
`minimum`, `maximum`, `p90`, `p95`, and `p99`.

## Example manifest

```json
{
  "schema": 1,
  "format": "swiftassist-runtime-memory-evidence",
  "producer": "northstar-memory-scenarios",
  "producerVersion": "0.1",
  "scenario": {
    "id": "availability-20000",
    "version": 1,
    "fixtureSHA256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    "sourceSnapshotSHA256": "123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0",
    "buildArtifactSHA256": "23456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef01",
    "configuration": "Release",
    "operatingSystem": "macOS 15.6",
    "architecture": "arm64",
    "deviceClass": "recorded-device-class",
    "launchState": "warm",
    "cacheState": "pinned",
    "warmupIterations": 2,
    "measuredIterations": 3
  },
  "metrics": [
    {
      "id": "peak-footprint-bytes",
      "unit": "bytes",
      "signpostInterval": "availability-evaluation",
      "samples": [181000000, 184000000, 183000000],
      "summary": {
        "statistic": "median",
        "value": 183000000
      }
    }
  ],
  "retainedRoots": [],
  "outcome": {
    "completed": true,
    "memoryPressureEvents": 0,
    "processTerminated": false,
    "backgroundWorkCompleted": true
  },
  "rawArtifacts": [
    {
      "kind": "profiler-export",
      "sha256": "3456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef012"
    }
  ],
  "privacy": {
    "redacted": true,
    "containsUserData": false,
    "containsRawMemoryAddresses": false,
    "containsEnvironmentDump": false
  }
}
```

The hashes and environment strings above illustrate shape only. A real
manifest must describe the exact recorded execution.

Validate a producer artifact before inspection or review:

```bash
swiftassist evidence validate .swiftassist/runtime-memory.json \
  --kind runtime-memory \
  --project-root .
```

Runtime manifests are intentionally not mergeable. Run separate named
scenarios or let the external producer aggregate repeated samples under one
declared scenario contract.

## Validation contract

Validation requires:

- strict decoding with no unknown keys;
- valid bounded strings and lowercase SHA-256 identities;
- a positive scenario version and measured-iteration count;
- exactly one sample per measured iteration for every metric;
- unique metric and retained-root IDs;
- non-negative finite samples, summaries, retained bytes, and pressure counts;
- a summary value that matches the raw samples and named statistic;
- at least one content-addressed raw artifact identity;
- a redacted privacy declaration with no user data, raw addresses, or
  environment dump.

When `inspect memory` loads the manifest, its source-snapshot SHA-256 must match
the current workspace. A stale scenario is rejected rather than treated as
partial current evidence.

Retained-root observations use a hashed type name, root kind, optional compiler
allocation-site identity, and optional retained byte count. They remain runtime
observations and are not treated as source declaration identities.

## Matched comparison

Baseline and candidate must use the same:

- producer and producer version;
- scenario ID and version;
- fixture identity;
- configuration, OS, architecture, and device class;
- launch and cache state;
- warm-up and measured-iteration policy;
- metric IDs, units, summary statistics, and signpost intervals.

The source snapshot and build artifact are expected to differ: they identify
the baseline and candidate being compared. A mismatch in the workload or
environment returns `runtime-memory-scenario-or-environment-mismatch`; a metric
set or definition mismatch is reported separately. All such outcomes are
`unassessable`, never an inferred pass or regression.

Runtime measurements are distributions, not mathematical proof of universal
behavior. Repository policy therefore supplies the minimum sample count,
statistic, optional maximum variance, and explicit absolute or relative limits.
SwiftAssist invents no default tolerance.

## Policy-backed review

```bash
swiftassist review memory \
  --base main \
  --policy .swiftassist/memory.yml \
  --baseline-runtime-memory-evidence .swiftassist/baseline-runtime.json \
  --runtime-memory-evidence .swiftassist/candidate-runtime.json \
  --output .swiftassist/reviews/memory \
  --format agent
```

An absolute budget evaluates the candidate statistic directly. Absolute and
relative regression budgets additionally require a comparable baseline metric
with sufficient samples. Zero baselines cannot support a relative comparison
and produce an explicit failed policy finding.

Memory and latency should be recorded as separate metrics when a change can
trade one for the other. The review report preserves those dimensions and does
not compute an aggregate score.

## Privacy boundary

Durable manifests reject raw addresses, user payloads, environment dumps, and
unbounded object or stack records. Full Instruments or profiler exports remain
outside the compact manifest as content-addressed artifacts. Producers are
responsible for retaining and protecting those artifacts under repository and
organizational privacy policy.
