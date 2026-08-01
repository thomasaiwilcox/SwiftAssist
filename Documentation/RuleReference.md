# SwiftAssist v3 rule reference

The authoritative catalog is [RuleReference.generated.md](RuleReference.generated.md). It is rendered directly from the executable `RuleDescriptor` registry and compared byte-for-byte by the repository's local validation workflow. Rule IDs, counts, defaults, capabilities, options, evidence tiers, and fix policies must not be maintained by hand.

## How to read a finding

Every schema-v2 finding includes:

- `evidence`: `deterministic` or `advisory`;
- `provenance`: `syntax`, `semantic`, `compiler`, `index`, or `project-graph`;
- `gateable`: `true` only for deterministic evidence;
- `matchedConstruct` and `supportingContext` for review;
- zero or more review suggestions.

The enabled-by-default `code-duplication` advisory emits one finding per clone
group and carries a typed agent decision packet. It recognizes exact,
identifier/literal-renamed, structural, and behaviorally similar regions. It
remains non-gating in every profile and degrades explicitly when SourceKit or
index evidence is unavailable.

See [DuplicationAnalysis.md](DuplicationAnalysis.md) for detection, confidence,
degradation, agent-consumption, and suppression semantics.

The enabled-by-default `file-fragmentation` advisory reports inferred
source-family cohesion opportunities and carries a separate typed recomposition
packet in agent schema v5. `file-family-drift` is deterministic only for
explicit top-level recomposition families configured with `policy: enforce`.
Neither rule supplies a single-file structured fix; verified multi-file changes
use the separate `recompose` transaction system.

See [Recomposition.md](Recomposition.md) for classification, rendering,
verification, approvals, rollback, and proof-bundle semantics.

Only deterministic findings at the configured gate severity affect the exit status. Advisory findings remain non-gating even if a configuration attempts to assign error severity.

Rules that cannot obtain a required capability abstain. Their IDs and missing capabilities appear in `skippedRules`; SwiftAssist does not replace missing compiler, semantic, index, project-graph, or project-evidence facts with a lexical guess.

## Fix policy

The automatic allowlist is empty. `swiftassist fix` therefore performs no source rewrite. Structured edits retained by individual rules are `reviewRequired` suggestions for humans and agents; they are not authorization to change ownership, concurrency, error flow, lifecycle, dead code, resources, or safety behavior.

`FixSafety.equivalent` is reserved for a future edit that has dedicated equivalence and idempotence proof. Admission also requires the rule ID to be present in the explicit automatic allowlist.

## Configuration and migration

Use [Configuration.md](Configuration.md) for schema-v2 profiles and capability requirements. Old schemas, IDs, options, caches, baselines, and output formats are rejected rather than translated silently.

Use [RuleMigration-v2.md](RuleMigration-v2.md) to map every previous rule ID to its v2 replacement, consolidation, or retirement.

## Regeneration

```bash
swiftassist rules --format markdown --output Documentation/RuleReference.generated.md
```

The generated file should change only when the executable registry changes.
