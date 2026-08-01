# SA-SCENARIO-19 — Optimize a measured hot path

Status: executable evidence milestone. Backing recipe: `optimize-measured-hot-path@1`.

The registered recipe is read-only and cannot emit operations. A future admitted transformation requires
a bound workload, accepted-output fixture, baseline measurement, noise/sample
policy, minimum improvement, and post-change measurement. Only independently
equivalent operators may be T0; other work remains T3.

Agent-value benchmarks and SwiftAssist's own performance gates are different
measurements. Admission requires a registered runtime benchmark verifier for
the transformed application code.

Normative contract: [SA-SCENARIO-19](../../../swiftassist-executable-scenario-library-proposal-v0.1.md#sa-scenario-19--optimize-a-measured-hot-path).
